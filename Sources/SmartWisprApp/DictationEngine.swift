import Accelerate
import AppKit
import AVFoundation
import Carbon.HIToolbox
import SmartWisprCore
import Speech

/// Thread-safe 16 kHz mono Float32 sample accumulator with reusable AVAudioConverter.
private final class PCM16kCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private let converter: AVAudioConverter?
    private let targetFormat: AVAudioFormat

    init(inputFormat: AVAudioFormat) {
        self.targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        self.converter = AVAudioConverter(from: inputFormat, to: self.targetFormat)
        self.samples.reserveCapacity(16_000 * 15)
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = 16_000.0 / max(1.0, buffer.format.sampleRate)
        let capacity = max(1, AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64)
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard error == nil, output.frameLength > 0, let ptr = output.floatChannelData?[0] else { return }
        let count = Int(output.frameLength)
        lock.lock()
        samples.append(contentsOf: UnsafeBufferPointer(start: ptr, count: count))
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return samples.count
    }

    func snapshot(maxTrailingSamples: Int? = nil) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        if let maxTrailingSamples, samples.count > maxTrailingSamples {
            return Array(samples.suffix(maxTrailingSamples))
        }
        return samples
    }

    func drain() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        let out = samples
        samples.removeAll(keepingCapacity: false)
        return out
    }
}

/// Live on-device speech recognition supporting both NVIDIA Parakeet v3 (Neural Engine,
/// lowest latency) and Apple On-Device (`SFSpeechRecognizer`). Never blocks dictation:
/// if Parakeet isn't loaded yet or the chosen locale isn't supported, it falls back
/// immediately to Apple On-Device.
/// Its state is only touched on `queue`, which is why it can be shared across threads.
final class DictationEngine: @unchecked Sendable {
    private enum ActiveBackend {
        case none, apple, parakeet
    }

    private var activeBackend: ActiveBackend = .none
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    private var pcmCollector: PCM16kCollector?
    private var previewTask: Task<Void, Never>?
    private var finalDecodeTask: Task<Void, Never>?

    private var isListening = false
    private var isStopping = false
    private var isHandsFree = false
    private var startTime: Date?
    private var lastLevelUpdate: TimeInterval = 0
    private var latestRawText = ""
    private var smoothedBands = [Float](repeating: 0.08, count: 16)
    private var settings = SmartWisprSettings.defaults
    /// Uptime of the last moment the microphone heard speech, for auto-stop on silence.
    private var lastVoiceTime: TimeInterval = 0

    private let queue = DispatchQueue(label: "app.smartwispr.engine")
    private let overlay: LiveNotchOverlayController
    private let parakeet: ParakeetService
    private let memoryStore: AdaptiveMemoryStore
    private let correctionWatcher = CorrectionWatcher()

    /// Called on the main queue after each finished dictation that produced text.
    var onFinished: ((DictationRecord) -> Void)?
    /// Called on the main queue when listening starts or stops.
    var onActiveChange: ((Bool) -> Void)?

    init(overlay: LiveNotchOverlayController, parakeet: ParakeetService, memoryStore: AdaptiveMemoryStore) {
        self.overlay = overlay
        self.parakeet = parakeet
        self.memoryStore = memoryStore
        self.correctionWatcher.onCorrection = { [weak self] spoken, written in
            guard let self else { return }
            let result = self.memoryStore.record(spoken: spoken, written: written)
            NSLog("SmartWispr: adaptive memory updated (hits=\(result.entry.hits), promoted=\(result.entry.isPromoted))")
            if result.newlyPromoted {
                let merged = self.mergedReplacements(for: SmartWisprSettings.load())
                Task { @MainActor in
                    await self.parakeet.syncVocabulary(from: merged)
                }
            }
        }
    }

    private func mergedReplacements(for settings: SmartWisprSettings) -> [Replacement] {
        var combined = settings.replacements
        var existing = Set(combined.map { $0.spoken.lowercased() })
        for item in memoryStore.promotedReplacements where existing.insert(item.spoken.lowercased()).inserted {
            combined.append(item)
        }
        return combined
    }

    var active: Bool { queue.sync { isListening || isStopping } }
    /// True only while the microphone is open (not while finishing up).
    var isCapturing: Bool { queue.sync { isListening && !isStopping } }

    func start(handsFree: Bool = false) {
        queue.async { [weak self] in
            guard let self, !self.isListening, !self.isStopping else { return }
            self.isHandsFree = handsFree
            self.settings = SmartWisprSettings.load()

            // Decide backend WITHOUT blocking: Neural Engine model only when ready AND locale supported.
            let selectedEngine = self.settings.engine
            let locale = self.settings.language
            let wantsParakeet = ParakeetService.supports(engine: selectedEngine, locale: locale)
            if wantsParakeet {
                let vocab = self.mergedReplacements(for: self.settings)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let ready = self.parakeet.isReady(for: selectedEngine)
                    if ready {
                        await self.parakeet.syncVocabulary(from: vocab)
                    } else {
                        self.parakeet.prepareIfCached(for: selectedEngine)
                    }
                    self.queue.async {
                        if ready {
                            self.requestMicrophone(backend: .parakeet)
                        } else {
                            self.checkSpeechThenMicrophone()
                        }
                    }
                }
            } else {
                self.checkSpeechThenMicrophone()
            }
        }
    }

    private func checkSpeechThenMicrophone() {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            requestMicrophone(backend: .apple)
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                guard let self else { return }
                if status == .authorized {
                    self.queue.async { self.requestMicrophone(backend: .apple) }
                } else {
                    self.fail("Turn on Speech Recognition for SmartWispr in System Settings.")
                }
            }
        default:
            fail("Turn on Speech Recognition for SmartWispr in System Settings.")
        }
    }

    private func requestMicrophone(backend: ActiveBackend) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            if backend == .parakeet {
                beginParakeetCapture()
            } else {
                beginAppleCapture()
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.queue.async {
                        if backend == .parakeet {
                            self.beginParakeetCapture()
                        } else {
                            self.beginAppleCapture()
                        }
                    }
                } else {
                    self.fail("Turn on Microphone access for SmartWispr in System Settings.")
                }
            }
        default:
            fail("Turn on Microphone access for SmartWispr in System Settings.")
        }
    }

    // MARK: - Parakeet v3 Fast Path (Neural Engine)

    private func beginParakeetCapture() {
        cleanupSession()

        let engine = AVAudioEngine()
        audioEngine = engine
        AudioSystem.selectInput(uid: settings.inputDeviceUID, for: engine)
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            cleanupSession()
            fail("No microphone found.")
            return
        }

        let collector = PCM16kCollector(inputFormat: format)
        pcmCollector = collector
        latestRawText = ""
        smoothedBands = [Float](repeating: 0.08, count: 16)
        startTime = Date()
        lastVoiceTime = ProcessInfo.processInfo.systemUptime
        isListening = true
        isStopping = false
        activeBackend = .parakeet

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            collector.append(buffer)
            self.processAudioLevels(buffer)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            cleanupSession()
            fail("Microphone error: \(error.localizedDescription)")
            return
        }

        let app = Paste.frontmostAppName()
        let handsFree = isHandsFree
        let showWaveform = settings.showWaveform
        let sounds = settings.soundCues
        let locale = settings.language
        let duck = settings.duckAudio
        DispatchQueue.main.async {
            if sounds { Sound.play(.start) }
            // Let the start cue play at full volume before other audio goes quiet.
            if duck {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.18) { [weak self] in
                    if self?.isCapturing == true { AudioSystem.duck() }
                }
            }
            self.overlay.showListening(handsFree: handsFree, app: app, showWaveform: showWaveform)
            self.onActiveChange?(true)
        }

        // Rolling live preview loop: decodes every ~420 ms only when new speech arrived.
        previewTask = Task { [weak self] in
            var lastCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled, let self else { return }
                let count = collector.count
                guard count >= 6_400, count - lastCount >= 5_600 else { continue }
                lastCount = count
                // Keep preview window lean (8 s) so in-flight preview never stalls final decode on release.
                let snapshot = collector.snapshot(maxTrailingSamples: 16_000 * 8)
                guard let text = await self.parakeet.transcribePreview(samples: snapshot, locale: locale),
                      !Task.isCancelled, !text.isEmpty else { continue }
                self.queue.async { [weak self] in
                    guard let self, self.isListening, !self.isStopping else { return }
                    self.latestRawText = text
                    let parts = TranscriptProcessor.splitPartial(text, isFinal: false)
                    let words = text.split(separator: " ").count
                    let elapsed = (Date().timeIntervalSince(self.startTime ?? Date()) * 10).rounded() / 10
                    DispatchQueue.main.async {
                        self.overlay.updatePartial(confirmed: parts.confirmed, provisional: parts.provisional, words: words, duration: elapsed)
                    }
                }
            }
        }
    }

    // MARK: - Apple On-Device Fallback Path

    private func beginAppleCapture() {
        cleanupSession()

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: settings.language)), recognizer.isAvailable else {
            fail("Speech recognition isn't available for \(settings.language).")
            return
        }

        guard recognizer.supportsOnDeviceRecognition else {
            fail("Download the on-device speech model for \(settings.language) in System Settings > Keyboard > Dictation.")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        recognitionRequest = request

        let engine = AVAudioEngine()
        audioEngine = engine
        AudioSystem.selectInput(uid: settings.inputDeviceUID, for: engine)
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            cleanupSession()
            fail("No microphone found.")
            return
        }

        latestRawText = ""
        smoothedBands = [Float](repeating: 0.08, count: 16)
        startTime = Date()
        lastVoiceTime = ProcessInfo.processInfo.systemUptime
        isListening = true
        isStopping = false
        activeBackend = .apple

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.recognitionRequest?.append(buffer)
            self.processAudioLevels(buffer)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            cleanupSession()
            fail("Microphone error: \(error.localizedDescription)")
            return
        }

        let app = Paste.frontmostAppName()
        let handsFree = isHandsFree
        let showWaveform = settings.showWaveform
        let sounds = settings.soundCues
        let duck = settings.duckAudio
        DispatchQueue.main.async {
            if sounds { Sound.play(.start) }
            // Let the start cue play at full volume before other audio goes quiet.
            if duck {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.18) { [weak self] in
                    if self?.isCapturing == true { AudioSystem.duck() }
                }
            }
            self.overlay.showListening(handsFree: handsFree, app: app, showWaveform: showWaveform)
            self.onActiveChange?(true)
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            self.queue.async { self.handle(result: result, error: error) }
        }
    }

    private func handle(result: SFSpeechRecognitionResult?, error: Error?) {
        if let result {
            let transcript = result.bestTranscription.formattedString
            latestRawText = transcript
            let parts = TranscriptProcessor.splitPartial(transcript, isFinal: result.isFinal)
            let words = transcript.split(separator: " ").count
            let elapsed = (Date().timeIntervalSince(startTime ?? Date()) * 10).rounded() / 10
            DispatchQueue.main.async {
                self.overlay.updatePartial(confirmed: parts.confirmed, provisional: parts.provisional, words: words, duration: elapsed)
            }
            if result.isFinal {
                finalizeSession(cancelled: false)
                return
            }
        }

        guard let error else { return }
        if isStopping {
            finalizeSession(cancelled: false)
        } else if isListening {
            let code = (error as NSError).code
            // 216: request cancelled, 1110: no speech detected. Both end the session normally.
            if code == 216 || code == 1110 {
                finalizeSession(cancelled: false)
            } else {
                cleanupSession()
                fail(error.localizedDescription)
            }
        }
    }

    // MARK: - Levels & Silence Detection

    private func processAudioLevels(_ buffer: AVAudioPCMBuffer) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLevelUpdate >= 0.04 else { return }
        lastLevelUpdate = now

        guard let channel = buffer.floatChannelData?[0] else { return }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }

        var rms: Float = 0
        vDSP_rmsqv(channel, 1, &rms, vDSP_Length(frameCount))
        let overall = min(1, max(0, rms * 14))

        let bandCount = 16
        let chunk = max(1, frameCount / bandCount)
        var bands = [Double]()
        bands.reserveCapacity(bandCount)
        for index in 0..<bandCount {
            let offset = index * chunk
            let length = min(chunk, frameCount - offset)
            var sliceRMS: Float = 0
            if length > 0 {
                vDSP_rmsqv(channel.advanced(by: offset), 1, &sliceRMS, vDSP_Length(length))
            }
            let weight = 1 - abs(Float(index) - 7.5) / 7.5 * 0.38
            let target = min(1, max(0.08, sliceRMS * 16 * weight + overall * 0.28 * weight))
            let previous = smoothedBands[index]
            let smooth = target > previous ? previous * 0.3 + target * 0.7 : previous * 0.65 + target * 0.35
            smoothedBands[index] = smooth
            bands.append(Double(smooth))
        }

        let elapsed = (Date().timeIntervalSince(startTime ?? Date()) * 10).rounded() / 10
        let level = Double(overall)
        DispatchQueue.main.async { [weak self] in
            self?.overlay.updateLevels(bands: bands, level: level, duration: elapsed)
        }
        queue.async { [weak self] in self?.checkSilence(level: level, now: now) }
    }

    private func checkSilence(level: Double, now: TimeInterval) {
        guard isListening, !isStopping else { return }
        if level > 0.09 { lastVoiceTime = now }
        guard isHandsFree, settings.silenceTimeout > 0 else { return }
        let quiet = now - lastVoiceTime
        let limit = Double(settings.silenceTimeout) + (latestRawText.isEmpty ? 6 : 0)
        if quiet >= limit { stop() }
    }

    // MARK: - Stop / Cancel / Finalize

    func stop() {
        queue.async { [weak self] in
            guard let self, self.isListening, !self.isStopping else { return }
            self.isStopping = true
            AudioSystem.restoreVolume()
            DispatchQueue.main.async { self.overlay.showTranscribing() }

            if self.activeBackend == .parakeet {
                self.previewTask?.cancel()
                self.previewTask = nil
                self.audioEngine?.stop()
                self.audioEngine?.inputNode.removeTap(onBus: 0)
                let samples = self.pcmCollector?.drain() ?? []
                let locale = self.settings.language
                self.finalDecodeTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    let decodedText: String
                    if samples.count >= 4_800 {
                        do {
                            let result = try await self.parakeet.transcribe(samples: samples, locale: locale)
                            decodedText = result.text
                            let label = self.parakeet.activeEngine?.shortTitle ?? "Parakeet"
                            NSLog("SmartWispr: \(label) transcribed \(samples.count / 16000)s in \(result.latencyMs) ms")
                        } catch {
                            decodedText = ""
                        }
                    } else {
                        decodedText = ""
                    }
                    guard !Task.isCancelled else { return }
                    self.queue.async {
                        if !decodedText.isEmpty {
                            self.latestRawText = decodedText
                        }
                        self.finalizeSession(cancelled: false)
                    }
                }
            } else {
                self.audioEngine?.stop()
                self.audioEngine?.inputNode.removeTap(onBus: 0)
                self.recognitionRequest?.endAudio()
                // The recognizer usually delivers a final result first; don't wait on it forever.
                self.queue.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                    guard let self, self.isStopping else { return }
                    self.finalizeSession(cancelled: false)
                }
            }
        }
    }

    func toggleHandsFree() {
        if active { stop() } else { start(handsFree: true) }
    }

    func cancel() {
        queue.async { [weak self] in
            self?.finalizeSession(cancelled: true)
        }
    }

    private func finalizeSession(cancelled: Bool) {
        let wasActive = isListening || isStopping
        let raw = latestRawText
        let elapsed = max(0.1, Date().timeIntervalSince(startTime ?? Date()))
        cleanupSession()
        guard wasActive else { return }
        DispatchQueue.main.async { self.onActiveChange?(false) }

        guard !cancelled else {
            DispatchQueue.main.async { self.overlay.hideNow() }
            return
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let effectiveCleanup = settings.perAppStyle
            ? AppStyleProfile.detect(bundleID: frontApp?.bundleIdentifier).effectiveCleanup(from: settings.cleanup)
            : settings.cleanup
        let processed = TranscriptProcessor.process(raw, cleanup: effectiveCleanup, voiceCommands: settings.voiceCommands,
                                                    replacements: mergedReplacements(for: settings))
        let app = frontApp?.localizedName ?? Paste.frontmostAppName()
        let sounds = settings.soundCues

        if processed.action == .cancel {
            DispatchQueue.main.async { self.overlay.hideNow() }
            return
        }

        if processed.text.isEmpty {
            if settings.autoPaste && executeStandaloneAction(processed.action) {
                DispatchQueue.main.async {
                    if sounds { Sound.play(.done) }
                    self.overlay.showPasted(text: "", words: 0, app: app, sendReturn: processed.action == .pressReturn)
                }
            } else {
                DispatchQueue.main.async { self.overlay.hideNow() }
            }
            return
        }

        let pasted: Bool
        let clipboard = settings.restoreClipboard && settings.autoPaste ? ClipboardSnapshot.take() : nil
        if settings.autoPaste {
            pasted = Paste.paste(processed.text, pressReturn: processed.sendReturn, pressTab: processed.action == .pressTab)
            if pasted && settings.learnCorrections && !processed.sendReturn && processed.action != .pressTab, let pid = frontApp?.processIdentifier {
                correctionWatcher.watch(pastedText: processed.text, targetPID: pid)
            }
        } else {
            Paste.copy(processed.text)
            pasted = false
        }
        if pasted, let clipboard {
            // Wait for the app to read the pasted text (and any Return), then put your clipboard back.
            let changeCount = NSPasteboard.general.changeCount
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { clipboard.restore(ifUnchangedSince: changeCount) }
        }

        let record = DictationRecord(text: processed.text, rawText: raw, duration: (elapsed * 10).rounded() / 10, app: app)
        let words = processed.wordCount
        DispatchQueue.main.async {
            if sounds { Sound.play(.done) }
            if pasted {
                self.overlay.showPasted(text: processed.text, words: words, app: app, sendReturn: processed.sendReturn)
            } else {
                self.overlay.showCopied(text: processed.text, words: words)
            }
            self.onFinished?(record)
        }
    }

    private func executeStandaloneAction(_ action: VoiceAction) -> Bool {
        switch action {
        case .pressReturn: Paste.pressReturn()
        case .pressTab: Paste.perform(key: CGKeyCode(kVK_Tab))
        case .undo: Paste.perform(key: CGKeyCode(kVK_ANSI_Z), flags: .maskCommand)
        case .selectAll: Paste.perform(key: CGKeyCode(kVK_ANSI_A), flags: .maskCommand)
        case .copySelection: Paste.perform(key: CGKeyCode(kVK_ANSI_C), flags: .maskCommand)
        case .pasteClipboard: Paste.perform(key: CGKeyCode(kVK_ANSI_V), flags: .maskCommand)
        case .deleteLine: Paste.perform(key: CGKeyCode(kVK_Delete), flags: .maskCommand)
        case .none, .cancel: false
        }
    }

    private func fail(_ message: String) {
        let sounds = settings.soundCues
        DispatchQueue.main.async {
            if sounds { Sound.play(.error) }
            self.overlay.showError(message)
            self.onActiveChange?(false)
        }
    }

    private func cleanupSession() {
        AudioSystem.restoreVolume()
        isListening = false
        isStopping = false
        activeBackend = .none
        previewTask?.cancel()
        previewTask = nil
        finalDecodeTask?.cancel()
        finalDecodeTask = nil
        pcmCollector = nil
        if let engine = audioEngine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
    }
}

/// Short system sounds for start, finish and errors.
enum Sound {
    case start, done, error

    @MainActor static func play(_ sound: Sound) {
        let (name, volume): (String, Float) = switch sound {
        case .start: ("Tink", 0.35)
        case .done: ("Pop", 0.3)
        case .error: ("Basso", 0.3)
        }
        guard let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return }
        sound.volume = volume
        sound.play()
    }
}
