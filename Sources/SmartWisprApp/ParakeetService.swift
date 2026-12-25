import FluidAudio
import Foundation
import SmartWisprCore

/// Manages downloading, pre-warming, and running NVIDIA Parakeet v3 (TDT 0.6B INT8)
/// on the Apple Neural Engine for minimal end-to-end dictation latency.
@MainActor
final class ParakeetService: ObservableObject {
    enum Status: Equatable {
        case notDownloaded
        case downloading(fraction: Double, label: String)
        case loading
        case ready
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

    private var asrManager: AsrManager?
    private var loadTask: Task<Void, Never>?

    var isReady: Bool {
        status == .ready && asrManager != nil
    }

    /// Parakeet v3 covers English and 25 European languages; Hindi and Japanese fall back cleanly.
    nonisolated static func supports(locale: String) -> Bool {
        let code = locale.split(separator: "-").first.map(String.init)?.lowercased() ?? locale.lowercased()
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

    static var cacheDirectory: URL {
        AsrModels.defaultCacheDirectory(for: .v3)
    }

    static var isModelOnDisk: Bool {
        AsrModels.modelsExist(at: cacheDirectory, version: .v3, encoderPrecision: .int8)
    }

    init() {
        refreshStatus()
    }

    func refreshStatus() {
        if asrManager != nil {
            status = .ready
            return
        }
        if status.isBusy { return }
        status = .notDownloaded
    }

    /// Non-blocking launch warm-up when the model is already cached on disk.
    func prepareIfCached() {
        guard Self.isModelOnDisk, asrManager == nil, loadTask == nil else { return }
        startDownloadOrLoad(allowDownload: false)
    }

    /// Downloads (if missing), loads onto the Neural Engine, and runs a silent warm-up pass
    /// so the very first dictation runs in ~100–200 ms instead of cold-compiling CoreML.
    func downloadAndPrepare() {
        guard loadTask == nil, asrManager == nil else { return }
        startDownloadOrLoad(allowDownload: true)
    }

    func unload() {
        loadTask?.cancel()
        loadTask = nil
        asrManager = nil
        status = .notDownloaded
    }

    func deleteModel() {
        unload()
        try? FileManager.default.removeItem(at: Self.cacheDirectory)
        status = .notDownloaded
    }

    private func startDownloadOrLoad(allowDownload: Bool) {
        let alreadyOnDisk = Self.isModelOnDisk
        if !alreadyOnDisk && !allowDownload { return }

        status = alreadyOnDisk ? .loading : .downloading(fraction: 0, label: "Preparing download…")

        loadTask = Task { [weak self] in
            do {
                let models: AsrModels
                if alreadyOnDisk {
                    models = try await AsrModels.load(
                        from: Self.cacheDirectory,
                        version: .v3,
                        encoderPrecision: .int8
                    )
                } else {
                    models = try await AsrModels.downloadAndLoad(
                        to: Self.cacheDirectory,
                        version: .v3,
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
                            Task { @MainActor [weak self] in
                                guard let self else { return }
                                if case .compiling = progress.phase {
                                    self.status = .loading
                                } else {
                                    self.status = .downloading(fraction: progress.fractionCompleted, label: label)
                                }
                            }
                        }
                    )
                }

                await MainActor.run {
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
                    self?.asrManager = manager
                    self?.status = .ready
                    self?.loadTask = nil
                    NSLog("SmartWispr: Parakeet v3 ready and warmed on Neural Engine")
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.asrManager = nil
                    self?.status = .failed(error.localizedDescription)
                    self?.loadTask = nil
                    NSLog("SmartWispr: Parakeet v3 load failed: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Runs a single fast decode on 16 kHz mono Float32 samples and returns text + wall-clock latency (ms).
    func transcribe(samples: [Float], locale: String) async throws -> (text: String, latencyMs: Int) {
        guard let manager = asrManager else {
            throw NSError(domain: "SmartWispr.Parakeet", code: 1, userInfo: [NSLocalizedDescriptionKey: "Parakeet v3 is not loaded yet."])
        }
        // Minimum ~0.3s at 16 kHz prevents short empty noise taps from tripping minimumRequiredSamples.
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
}
