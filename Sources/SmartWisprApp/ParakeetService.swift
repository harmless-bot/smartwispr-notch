import FluidAudio
import Foundation
import SmartWisprCore

/// Manages downloading, pre-warming, deleting, and running all locally supported
/// v3-family Neural Engine models via FluidAudio. Only one model stays loaded in RAM.
@MainActor
final class ParakeetService: ObservableObject {
    enum Status: Equatable {
        case notDownloaded
        case downloading(fraction: Double, label: String)
        case loading
        case ready(SpeechEngine)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .downloading, .loading: true
            default: false
            }
        }
    }

    @Published private(set) var status: Status = .notDownloaded
    @Published private(set) var lastLatencyMs: Int?
    @Published private(set) var activeEngine: SpeechEngine?
    @Published private(set) var installedSizes: [SpeechEngine: Int64] = [:]

    private var asrManager: AsrManager?
    private var loadedVersion: AsrModelVersion?
    private var loadTask: Task<Void, Never>?
    private var loadingEngine: SpeechEngine?
    private var lastVocabFingerprint: String = ""

    var installedEngines: [SpeechEngine] {
        SpeechEngine.allCases.filter { $0.isParakeet && installedSizes[$0] != nil }
    }

    var totalDiskBytes: Int64 {
        installedSizes.values.reduce(0, +)
    }

    func isReady(for engine: SpeechEngine) -> Bool {
        guard case .ready(let loaded) = status else { return false }
        return loaded == engine && asrManager != nil
    }

    static func isSupportedOnCurrentOS(_ engine: SpeechEngine) -> Bool {
        if engine.requiresMacOS15 {
            if #available(macOS 15.0, *) { return true }
            return false
        }
        return true
    }

    nonisolated static func modelVersion(for engine: SpeechEngine) -> AsrModelVersion? {
        switch engine {
        case .apple: nil
        case .parakeetV3: .v3
        case .parakeetUltra: .ultra
        case .parakeetRedux: .redux
        case .phonon2: .phonon2
        case .phonon25: .phonon25
        case .bark3Clean: .bark3Clean
        case .bark3: .bark3
        }
    }

    /// Checks whether the model supports the chosen locale without blocking dictation.
    nonisolated static func supports(engine: SpeechEngine, locale: String) -> Bool {
        guard engine.isParakeet else { return false }
        let code = locale.split(separator: "-").first.map(String.init)?.lowercased() ?? locale.lowercased()
        if engine.isEnglishOnly {
            return code == "en"
        }
        switch code {
        case "hi", "ja", "zh", "ko", "ar", "ta", "te":
            return false
        default:
            return true
        }
    }

    nonisolated static func languageHint(for locale: String) -> Language? {
        let code = locale.split(separator: "-").first.map(String.init)?.lowercased() ?? ""
        switch code {
        case "en": return .english
        case "es": return .spanish
        case "fr": return .french
        case "de": return .german
        default: return nil
        }
    }

    static func cacheDirectory(for engine: SpeechEngine) -> URL? {
        guard let version = modelVersion(for: engine) else { return nil }
        return AsrModels.defaultCacheDirectory(for: version)
    }

    static func isModelOnDisk(for engine: SpeechEngine) -> Bool {
        guard let version = modelVersion(for: engine), let dir = cacheDirectory(for: engine) else { return false }
        return AsrModels.modelsExist(at: dir, version: version, encoderPrecision: .int8)
    }

    func refreshDiskInventory() {
        var sizes: [SpeechEngine: Int64] = [:]
        for engine in SpeechEngine.allCases where engine.isParakeet {
            guard let dir = Self.cacheDirectory(for: engine),
                  FileManager.default.fileExists(atPath: dir.path) else { continue }
            let bytes = Self.directorySize(at: dir)
            if bytes > 0 {
                sizes[engine] = bytes
            }
        }
        installedSizes = sizes
    }

    func refreshStatus(for engine: SpeechEngine) {
        refreshDiskInventory()
        if isReady(for: engine) { return }
        if status.isBusy && loadingEngine == engine { return }
        if !status.isBusy {
            status = .notDownloaded
        }
    }

    /// Non-blocking launch/switch warm-up when the selected engine is already cached on disk.
    func prepareIfCached(for engine: SpeechEngine) {
        refreshDiskInventory()
        guard engine.isParakeet, Self.isSupportedOnCurrentOS(engine) else {
            unload()
            return
        }
        if isReady(for: engine) { return }
        if status.isBusy && loadingEngine == engine { return }
        if Self.isModelOnDisk(for: engine) {
            unload()
            startDownloadOrLoad(engine: engine, allowDownload: false)
        } else if activeEngine != engine && !status.isBusy {
            unload()
        }
    }

    /// Downloads (if missing), loads onto the Neural Engine, and runs a silent warm-up pass.
    func downloadAndPrepare(for engine: SpeechEngine) {
        guard engine.isParakeet else { return }
        guard Self.isSupportedOnCurrentOS(engine) else {
            status = .failed("\(engine.shortTitle) requires macOS 15 or newer.")
            return
        }
        if isReady(for: engine) { return }
        if status.isBusy && loadingEngine == engine { return }
        unload()
        startDownloadOrLoad(engine: engine, allowDownload: true)
    }

    func cancelLoadOrDownload() {
        unload()
        refreshDiskInventory()
    }

    func unload() {
        loadTask?.cancel()
        loadTask = nil
        loadingEngine = nil
        asrManager = nil
        loadedVersion = nil
        activeEngine = nil
        lastLatencyMs = nil
        lastVocabFingerprint = ""
        status = .notDownloaded
    }

    /// Feeds custom words & learned corrections directly into the v3-family TDT joint logits
    /// at decode time (0 ms extra overhead; zero-cost no-op when unchanged).
    func syncVocabulary(from replacements: [Replacement]) async {
        guard let manager = asrManager else { return }
        var seen = Set<String>()
        var terms: [CustomVocabularyTerm] = []
        for item in replacements {
            let written = item.written.trimmingCharacters(in: .whitespacesAndNewlines)
            guard written.count >= 3, seen.insert(written.lowercased()).inserted else { continue }
            let spoken = item.spoken.trimmingCharacters(in: .whitespacesAndNewlines)
            let aliases = (!spoken.isEmpty && spoken.lowercased() != written.lowercased()) ? [spoken] : nil
            terms.append(CustomVocabularyTerm(text: written, weight: nil, aliases: aliases))
        }
        let fingerprint = terms.map { "\($0.text)|\($0.aliases?.joined(separator: ",") ?? "")" }.joined(separator: ";")
        guard fingerprint != lastVocabFingerprint else { return }
        lastVocabFingerprint = fingerprint
        await manager.setCustomVocabulary(terms)
    }

    func deleteModel(for engine: SpeechEngine) {
        if activeEngine == engine || loadingEngine == engine {
            unload()
        }
        if let dir = Self.cacheDirectory(for: engine) {
            try? FileManager.default.removeItem(at: dir)
        }
        refreshDiskInventory()
        if !isReady(for: engine) && !status.isBusy {
            status = .notDownloaded
        }
    }

    func deleteAllModels() {
        unload()
        for engine in SpeechEngine.allCases where engine.isParakeet {
            if let dir = Self.cacheDirectory(for: engine) {
                try? FileManager.default.removeItem(at: dir)
            }
        }
        refreshDiskInventory()
    }

    private func startDownloadOrLoad(engine: SpeechEngine, allowDownload: Bool) {
        guard let version = Self.modelVersion(for: engine), let dir = Self.cacheDirectory(for: engine) else { return }
        let alreadyOnDisk = Self.isModelOnDisk(for: engine)
        if !alreadyOnDisk && !allowDownload { return }

        loadingEngine = engine
        status = alreadyOnDisk ? .loading : .downloading(fraction: 0, label: "Preparing download…")

        loadTask = Task { [weak self] in
            do {
                let models: AsrModels
                if alreadyOnDisk {
                    models = try await AsrModels.load(
                        from: dir,
                        version: version,
                        encoderPrecision: .int8
                    )
                } else {
                    // A constant, so the progress callback doesn't capture the task's mutable weak `self`.
                    let service = self
                    models = try await AsrModels.downloadAndLoad(
                        to: dir,
                        version: version,
                        encoderPrecision: .int8,
                        progressHandler: { progress in
                            let label: String
                            switch progress.phase {
                            case .listing:
                                label = "Fetching model list…"
                            case .downloading(let done, let total):
                                label = "Downloading (\(done)/\(total))…"
                            case .compiling(let name):
                                label = "Optimizing \(name) for Neural Engine…"
                            }
                            Task { @MainActor in
                                guard let service, service.loadingEngine == engine else { return }
                                if case .compiling = progress.phase {
                                    service.status = .loading
                                } else {
                                    service.status = .downloading(fraction: progress.fractionCompleted, label: label)
                                }
                            }
                        }
                    )
                }

                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self?.loadingEngine == engine else { return }
                    self?.status = .loading
                }

                let manager = AsrManager(config: .default)
                try await manager.loadModels(models)

                // Silent 0.6 s warm-up so ANE/CoreML allocates buffers before the first hotkey press.
                let warmup = [Float](repeating: 0, count: 9_600)
                var warmupState = try TdtDecoderState(decoderLayers: 2)
                _ = try? await manager.transcribe(warmup, decoderState: &warmupState, language: .english)

                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.loadingEngine == engine else { return }
                    self.asrManager = manager
                    self.loadedVersion = version
                    self.activeEngine = engine
                    self.lastLatencyMs = nil
                    self.lastVocabFingerprint = ""
                    self.status = .ready(engine)
                    self.loadTask = nil
                    self.loadingEngine = nil
                    self.refreshDiskInventory()
                    NSLog("SmartWispr: \(engine.title) ready and warmed on Neural Engine")
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.loadingEngine == engine else { return }
                    self.asrManager = nil
                    self.loadedVersion = nil
                    self.activeEngine = nil
                    self.status = .failed(error.localizedDescription)
                    self.loadTask = nil
                    self.loadingEngine = nil
                    self.refreshDiskInventory()
                    NSLog("SmartWispr: \(engine.title) load failed: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Runs a single fast decode on 16 kHz mono Float32 samples and returns text + wall-clock latency (ms).
    func transcribe(samples: [Float], locale: String) async throws -> (text: String, latencyMs: Int) {
        guard let manager = asrManager else {
            throw NSError(domain: "SmartWispr.Parakeet", code: 1, userInfo: [NSLocalizedDescriptionKey: "Speech model is not loaded yet."])
        }
        guard samples.count >= 4_800 else { return ("", 0) }
        let hint = Self.languageHint(for: locale)
        let started = CFAbsoluteTimeGetCurrent()
        var state = try TdtDecoderState(decoderLayers: 2)
        let result = try await manager.transcribe(samples, decoderState: &state, language: hint)
        let latencyMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded()))
        lastLatencyMs = latencyMs
        return (result.text.trimmingCharacters(in: .whitespacesAndNewlines), latencyMs)
    }

    /// Lightweight non-mutating preview decode (does not update `lastLatencyMs`).
    func transcribePreview(samples: [Float], locale: String) async -> String? {
        guard let manager = asrManager, samples.count >= 6_400 else { return nil }
        let hint = Self.languageHint(for: locale)
        do {
            var state = try TdtDecoderState(decoderLayers: 2)
            let result = try await manager.transcribe(samples, decoderState: &state, language: hint)
            return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private static func directorySize(at url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }
}
