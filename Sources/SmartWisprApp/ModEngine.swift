import AppKit
import Combine
import SmartWisprCore

/// `SmartWispr --notchmod-engine` runs SmartWispr headless for the SmartNotch mod.
///
/// It reads one command per line on stdin and writes one JSON event per line on stdout. Dictation itself is the
/// same engine as the app: the same speech models, voice commands, adaptive memory, microphone choice, audio
/// ducking, clipboard restore and notch animations. Settings and history are shared with the SmartWispr app.
@MainActor
final class ModEngine {
    static let suite = "com.smartwispr.app"

    private let overlay = LiveNotchOverlayController()
    private let parakeet = ParakeetService()
    private let memoryStore = AdaptiveMemoryStore()
    private let history = HistoryStore()
    private let hotkeys = GlobalHotkeyMonitor()
    private let shared = UserDefaults(suiteName: ModEngine.suite) ?? .standard
    private var engine: DictationEngine!
    private var watchers = Set<AnyCancellable>()
    private var startTime = Date()
    private var hotkeysEnabled = true

    func run() {
        // Read the app's settings, so custom words, model choice and microphone carry over.
        UserDefaults.standard.addSuite(named: Self.suite)

        engine = DictationEngine(overlay: overlay, parakeet: parakeet, memoryStore: memoryStore)
        overlay.setKeepVisible(false)
        overlay.state.onStop = { [weak self] in self?.engine.stop() }
        overlay.state.onCancel = { [weak self] in self?.engine.cancel() }
        overlay.state.onRecall = { [weak self] text in self?.paste(text, pressReturn: false) }

        engine.onFinished = { [weak self] record in self?.finished(record) }
        overlay.onLevels = { bands, level, duration in
            emit(["type": "levels", "rms": level, "bands": bands, "duration": duration])
        }
        watchState()

        hotkeys.isDictating = { [weak self] in self?.engine.active ?? false }
        hotkeys.onHoldStart = { [weak self] in self?.engine.start(handsFree: false) }
        hotkeys.onHoldEnd = { [weak self] in self?.engine.stop() }
        hotkeys.onHandsFreeToggle = { [weak self] in self?.engine.toggleHandsFree() }
        hotkeys.onCancel = { [weak self] in self?.engine.cancel() }
        hotkeys.onPasteLast = { [weak self] in
            guard let self, let last = self.history.records.first else { return }
            self.paste(last.text, pressReturn: false)
        }
        startHotkeys()

        parakeet.prepareIfCached(for: SmartWisprSettings.load().engine)
        parakeet.$status.dropFirst().sink { [weak self] _ in self?.emitModels() }.store(in: &watchers)

        emit([
            "type": "ready",
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.0",
            "accessibility": AXIsProcessTrusted(),
            "speechAuth": speechAuthorization(),
        ])
        emitHistory()
        emitDevices()
        emitModels()

        Thread.detachNewThread { [weak self] in
            while let line = readLine() {
                let command = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !command.isEmpty else { continue }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(command) } }
            }
            DispatchQueue.main.async { AudioSystem.restoreVolume(); exit(0) }
        }
    }

    // MARK: Commands

    private func handle(_ command: String) {
        let (name, value) = split(command)
        switch name {
        case "start": engine.start(handsFree: true)
        case "stop": engine.stop()
        case "toggle": engine.active ? engine.stop() : engine.start(handsFree: true)
        case "cancel": engine.cancel()
        case "quit":
            engine.cancel()
            AudioSystem.restoreVolume()
            exit(0)
        case "paste", "paste_enter":
            if let text = decode(value) { paste(text, pressReturn: name == "paste_enter") }
        case "copy":
            if let text = decode(value) { Paste.copy(text) }
        case "delete":
            if let id = UUID(uuidString: value) { history.delete(id: id); emitHistory() }
        case "clear_history":
            history.clear(); emitHistory()
        case "history": emitHistory()
        case "devices": emitDevices()
        case "models": emitModels()
        case "download":
            if let choice = SpeechEngine(rawValue: value), choice != .apple { parakeet.downloadAndPrepare(for: choice) }
        case "hotkeys":
            hotkeysEnabled = value == "1"
            startHotkeys()
        case "lang": shared.set(value, forKey: SettingsKey.language)
        case "cleanup": shared.set(value, forKey: SettingsKey.cleanup)
        case "commands": shared.set(value == "1", forKey: SettingsKey.voiceCommands)
        case "autopaste": shared.set(value == "1", forKey: SettingsKey.autoPaste)
        case "mic": shared.set(value, forKey: SettingsKey.inputDeviceUID)
        case "duck": shared.set(value == "1", forKey: SettingsKey.duckAudio)
        case "restoreclip": shared.set(value == "1", forKey: SettingsKey.restoreClipboard)
        case "perapp": shared.set(value == "1", forKey: SettingsKey.perAppStyle)
        case "learn": shared.set(value == "1", forKey: SettingsKey.learnCorrections)
        case "sounds": shared.set(value == "1", forKey: SettingsKey.soundCues)
        case "waveform": shared.set(value == "1", forKey: SettingsKey.showWaveform)
        case "silence": shared.set(Int(value) ?? 4, forKey: SettingsKey.silenceTimeout)
        case "engine":
            guard let choice = SpeechEngine(rawValue: value) else { return }
            shared.set(choice.rawValue, forKey: SettingsKey.engine)
            if choice == .apple { parakeet.unload() } else { parakeet.prepareIfCached(for: choice) }
            emitModels()
        default: break
        }
    }

    private func split(_ command: String) -> (String, String) {
        guard let colon = command.firstIndex(of: ":") else { return (command, "") }
        return (String(command[..<colon]), String(command[command.index(after: colon)...]))
    }

    private func decode(_ base64: String) -> String? {
        Data(base64Encoded: base64).flatMap { String(data: $0, encoding: .utf8) }
    }

    private func startHotkeys() {
        guard hotkeysEnabled else { hotkeys.stop(); return }
        if hotkeys.start() {
            emit(["type": "hotkey", "enabled": true, "shortcut": "⌥ Space"])
        } else {
            emit(["type": "hotkey", "enabled": false, "reason": "Turn on Accessibility for SmartNotch to use ⌥ Space."])
        }
    }

    // MARK: Events

    private func watchState() {
        let state = overlay.state
        state.$phase.removeDuplicates().sink { [weak self] phase in
            guard let self else { return }
            switch phase {
            case .listening:
                self.startTime = Date()
                emit(["type": "status", "state": "listening", "app": state.targetApp, "handsFree": state.isHandsFree])
            case .transcribing:
                emit(["type": "status", "state": "transcribing"])
            case .error(let message):
                emit(["type": "status", "state": "error", "message": message])
            case .hidden, .idle:
                emit(["type": "status", "state": "idle"])
            case .pasted, .copied:
                break
            }
        }.store(in: &watchers)

        Publishers.CombineLatest(state.$confirmed, state.$provisional)
            .throttle(for: .milliseconds(80), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] confirmed, provisional in
                guard let self, state.phase == .listening else { return }
                let duration = state.duration
                emit([
                    "type": "partial",
                    "confirmed": confirmed,
                    "provisional": provisional,
                    "raw": confirmed + provisional,
                    "words": state.words,
                    "wpm": duration > 3 ? Int(Double(state.words) / duration * 60) : 0,
                    "duration": (duration * 10).rounded() / 10,
                    "elapsed": Date().timeIntervalSince(self.startTime),
                ])
            }.store(in: &watchers)
    }

    private func finished(_ record: DictationRecord) {
        if SmartWisprSettings.load().keepHistory { history.add(record) }
        let words = record.text.split(whereSeparator: \.isWhitespace).count
        var pasted = false
        var sendReturn = false
        if case .pasted(_, _, let sent) = overlay.state.phase { pasted = true; sendReturn = sent }
        let settings = SmartWisprSettings.load()
        emit([
            "type": "final",
            "id": record.id.uuidString,
            "text": record.text,
            "rawText": record.rawText,
            "duration": record.duration,
            "words": words,
            "wpm": record.duration > 0 ? Int(Double(words) / record.duration * 60) : 0,
            "pasted": pasted,
            "sendReturn": sendReturn,
            "app": record.app,
            "model": ParakeetService.supports(engine: settings.engine, locale: settings.language)
                && parakeet.isReady(for: settings.engine) ? settings.engine.shortTitle : "Apple on-device",
        ])
        emitHistory()
    }

    private func paste(_ text: String, pressReturn: Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            let clipboard = SmartWisprSettings.load().restoreClipboard ? ClipboardSnapshot.take() : nil
            let ok = Paste.paste(text, pressReturn: pressReturn)
            if ok, let clipboard {
                let changeCount = NSPasteboard.general.changeCount
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { clipboard.restore(ifUnchangedSince: changeCount) }
            }
            if ok { self.overlay.flashPasted(text: text) } else { Paste.copy(text) }
            emit(["type": "pasted", "ok": ok, "sendReturn": pressReturn, "app": Paste.frontmostAppName()])
        }
    }

    private func emitHistory() {
        let formatter = ISO8601DateFormatter()
        let today = Calendar.current.startOfDay(for: Date())
        let items: [[String: Any]] = history.records.prefix(100).map { record in
            [
                "id": record.id.uuidString,
                "text": record.text,
                "rawText": record.rawText,
                "duration": record.duration,
                "app": record.app,
                "words": record.text.split(whereSeparator: \.isWhitespace).count,
                "ts": record.date.timeIntervalSince1970,
                "date": formatter.string(from: record.date),
            ]
        }
        let wordsToday = history.records.filter { $0.date >= today }
            .reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
        emit(["type": "history", "items": items, "total": history.records.count, "wordsToday": wordsToday,
              "markdown": HistoryStore.markdown(Array(history.records.prefix(100)))])
    }

    private func emitDevices() {
        let current = SmartWisprSettings.load().inputDeviceUID
        let devices = AudioSystem.inputDevices().map { ["uid": $0.uid, "name": $0.name] }
        emit(["type": "devices", "devices": devices, "selected": current])
    }

    private func emitModels() {
        let selected = SmartWisprSettings.load().engine
        var status = "idle"
        var progress = 0.0
        switch parakeet.status {
        case .downloading(let fraction, _): status = "downloading"; progress = fraction
        case .loading: status = "loading"
        case .ready: status = "ready"
        case .failed(let message): status = "failed: \(message)"
        case .notDownloaded: status = "idle"
        }
        let models: [[String: Any]] = SpeechEngine.allCases.map { engine in
            [
                "id": engine.rawValue,
                "title": engine.title,
                "short": engine.shortTitle,
                "size": engine.sizeLabel,
                "supported": ParakeetService.isSupportedOnCurrentOS(engine),
                "installed": engine == .apple || ParakeetService.isModelOnDisk(for: engine),
                "ready": engine == .apple || parakeet.isReady(for: engine),
            ]
        }
        emit(["type": "models", "models": models, "selected": selected.rawValue, "status": status, "progress": progress])
    }

    private func speechAuthorization() -> String {
        switch SFSpeechRecognizerAuthorization.current {
        case .authorized: "authorized"
        case .denied: "denied"
        case .restricted: "restricted"
        default: "notDetermined"
        }
    }
}

import Speech

private enum SFSpeechRecognizerAuthorization {
    static var current: SFSpeechRecognizerAuthorizationStatus { SFSpeechRecognizer.authorizationStatus() }
}

private let emitLock = NSLock()

/// Writes one JSON event as a line on stdout for the mod's server.
func emit(_ event: [String: Any]) {
    emitLock.lock()
    defer { emitLock.unlock() }
    guard let data = try? JSONSerialization.data(withJSONObject: event), let line = String(data: data, encoding: .utf8) else { return }
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}
