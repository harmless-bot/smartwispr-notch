import Foundation

/// Speech recognition backend.
public enum SpeechEngine: String, CaseIterable, Codable, Sendable {
    case apple
    case parakeetV3
    case parakeetUltra
    case parakeetRedux
    case phonon2
    case phonon25
    case bark3Clean
    case bark3

    /// True for all locally downloadable CoreML models managed by `ParakeetService`.
    public var isParakeet: Bool {
        self != .apple
    }

    public var isEnglishOnly: Bool {
        switch self {
        case .phonon2, .bark3Clean, .bark3: true
        default: false
        }
    }

    public var requiresMacOS15: Bool {
        switch self {
        case .parakeetRedux, .phonon2, .phonon25, .bark3Clean, .bark3: true
        default: false
        }
    }

    public var title: String {
        switch self {
        case .apple: "Apple On-Device"
        case .parakeetV3: "NVIDIA Parakeet v3"
        case .parakeetUltra: "NVIDIA Parakeet Ultra"
        case .parakeetRedux: "Parakeet Redux (Tiny)"
        case .phonon2: "Phonon-2 (Fastest · EN)"
        case .phonon25: "Phonon-2.5 (Multilingual)"
        case .bark3Clean: "Bark 3.0 Clean (EN)"
        case .bark3: "Bark 3.0 Verbatim (EN)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .apple: "Apple"
        case .parakeetV3: "Parakeet v3"
        case .parakeetUltra: "Parakeet Ultra"
        case .parakeetRedux: "Redux"
        case .phonon2: "Phonon-2"
        case .phonon25: "Phonon-2.5"
        case .bark3Clean: "Bark 3 Clean"
        case .bark3: "Bark 3"
        }
    }

    public var sizeLabel: String {
        switch self {
        case .apple: "0 MB"
        case .parakeetV3: "~460 MB"
        case .parakeetUltra: "~630 MB"
        case .parakeetRedux: "~220 MB"
        case .phonon2: "~360 MB"
        case .phonon25: "~360 MB"
        case .bark3Clean: "~440 MB"
        case .bark3: "~430 MB"
        }
    }

    public var summary: String {
        switch self {
        case .apple:
            "Built into macOS with zero download. Supports Hindi, Japanese, and broad system locales."
        case .parakeetV3:
            "Fast 6-bit Neural Engine model for English + 25 European languages (macOS 14+)."
        case .parakeetUltra:
            "Highest-accuracy INT8 model in the family — beats v3 across all 24 tested languages (macOS 14+)."
        case .parakeetRedux:
            "Smallest 2-bit download (~220 MB) for English + 25 European languages (macOS 15+)."
        case .phonon2:
            "Fastest Neural Engine encoder ladder (~6 ms short clips). English only (macOS 15+; ~3 min one-time compile)."
        case .phonon25:
            "Compact multilingual 5-value encoder for English + 25 European languages (macOS 15+; ~1 min one-time compile)."
        case .bark3Clean:
            "English dictation model that drops fillers, false starts, and repeats inside the model itself (macOS 15+)."
        case .bark3:
            "English verbatim model that preserves fillers and pauses faithfully (macOS 15+)."
        }
    }

    public var detail: String {
        "\(sizeLabel) · \(summary)"
    }
}

/// User preferences, stored in UserDefaults under `SettingsKey`.
public struct SmartWisprSettings: Equatable, Sendable {
    public var engine: SpeechEngine
    public var autoPaste: Bool
    public var cleanup: CleanupMode
    public var voiceCommands: Bool
    public var language: String
    public var showWaveform: Bool
    public var keepHistory: Bool
    /// Keep a small idle notch on screen between dictations.
    public var keepNotchVisible: Bool
    public var soundCues: Bool
    /// Hands-free dictation stops after this many seconds of silence. 0 turns it off.
    public var silenceTimeout: Int
    public var perAppStyle: Bool
    public var learnCorrections: Bool
    public var replacements: [Replacement]
    /// The microphone's Core Audio UID, or empty for the system default input.
    public var inputDeviceUID: String
    /// Put back whatever was on the clipboard after SmartWispr pastes.
    public var restoreClipboard: Bool
    /// Turn other audio down while dictating, then back up.
    public var duckAudio: Bool

    public static let defaults = SmartWisprSettings(
        engine: .apple, autoPaste: true, cleanup: .light, voiceCommands: true, language: "en-US", showWaveform: true, keepHistory: true,
        keepNotchVisible: true, soundCues: true, silenceTimeout: 4, perAppStyle: true, learnCorrections: true, replacements: [],
        inputDeviceUID: "", restoreClipboard: true, duckAudio: true
    )

    public static let silenceTimeouts = [0, 2, 4, 8]

    /// Languages offered in Settings. Recognition runs on device where macOS supports it.
    public static let languages: [(id: String, name: String)] = [
        ("en-US", "English (US)"), ("en-IN", "English (India)"), ("en-GB", "English (UK)"),
        ("hi-IN", "Hindi"), ("es-ES", "Spanish"), ("fr-FR", "French"), ("de-DE", "German"), ("ja-JP", "Japanese"),
    ]

    public init(engine: SpeechEngine = .apple, autoPaste: Bool, cleanup: CleanupMode, voiceCommands: Bool, language: String, showWaveform: Bool, keepHistory: Bool,
                keepNotchVisible: Bool, soundCues: Bool, silenceTimeout: Int, perAppStyle: Bool = true, learnCorrections: Bool = true, replacements: [Replacement],
                inputDeviceUID: String = "", restoreClipboard: Bool = true, duckAudio: Bool = true) {
        self.engine = engine
        self.autoPaste = autoPaste
        self.cleanup = cleanup
        self.voiceCommands = voiceCommands
        self.language = language
        self.showWaveform = showWaveform
        self.keepHistory = keepHistory
        self.keepNotchVisible = keepNotchVisible
        self.soundCues = soundCues
        self.silenceTimeout = silenceTimeout
        self.perAppStyle = perAppStyle
        self.learnCorrections = learnCorrections
        self.replacements = replacements
        self.inputDeviceUID = inputDeviceUID
        self.restoreClipboard = restoreClipboard
        self.duckAudio = duckAudio
    }

    public static func load(from defaults: UserDefaults = .standard) -> SmartWisprSettings {
        let fallback = Self.defaults
        return SmartWisprSettings(
            engine: defaults.string(forKey: SettingsKey.engine).flatMap(SpeechEngine.init(rawValue:)) ?? fallback.engine,
            autoPaste: defaults.object(forKey: SettingsKey.autoPaste) as? Bool ?? fallback.autoPaste,
            cleanup: (defaults.string(forKey: SettingsKey.cleanup)).flatMap(CleanupMode.init(rawValue:)) ?? fallback.cleanup,
            voiceCommands: defaults.object(forKey: SettingsKey.voiceCommands) as? Bool ?? fallback.voiceCommands,
            language: defaults.string(forKey: SettingsKey.language) ?? fallback.language,
            showWaveform: defaults.object(forKey: SettingsKey.showWaveform) as? Bool ?? fallback.showWaveform,
            keepHistory: defaults.object(forKey: SettingsKey.keepHistory) as? Bool ?? fallback.keepHistory,
            keepNotchVisible: defaults.object(forKey: SettingsKey.keepNotchVisible) as? Bool ?? fallback.keepNotchVisible,
            soundCues: defaults.object(forKey: SettingsKey.soundCues) as? Bool ?? fallback.soundCues,
            silenceTimeout: defaults.object(forKey: SettingsKey.silenceTimeout) as? Int ?? fallback.silenceTimeout,
            perAppStyle: defaults.object(forKey: SettingsKey.perAppStyle) as? Bool ?? fallback.perAppStyle,
            learnCorrections: defaults.object(forKey: SettingsKey.learnCorrections) as? Bool ?? fallback.learnCorrections,
            replacements: Replacement.decodeList(defaults.string(forKey: SettingsKey.replacements)) ?? fallback.replacements,
            inputDeviceUID: defaults.string(forKey: SettingsKey.inputDeviceUID) ?? fallback.inputDeviceUID,
            restoreClipboard: defaults.object(forKey: SettingsKey.restoreClipboard) as? Bool ?? fallback.restoreClipboard,
            duckAudio: defaults.object(forKey: SettingsKey.duckAudio) as? Bool ?? fallback.duckAudio
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(engine.rawValue, forKey: SettingsKey.engine)
        defaults.set(autoPaste, forKey: SettingsKey.autoPaste)
        defaults.set(cleanup.rawValue, forKey: SettingsKey.cleanup)
        defaults.set(voiceCommands, forKey: SettingsKey.voiceCommands)
        defaults.set(language, forKey: SettingsKey.language)
        defaults.set(showWaveform, forKey: SettingsKey.showWaveform)
        defaults.set(keepHistory, forKey: SettingsKey.keepHistory)
        defaults.set(keepNotchVisible, forKey: SettingsKey.keepNotchVisible)
        defaults.set(soundCues, forKey: SettingsKey.soundCues)
        defaults.set(silenceTimeout, forKey: SettingsKey.silenceTimeout)
        defaults.set(perAppStyle, forKey: SettingsKey.perAppStyle)
        defaults.set(learnCorrections, forKey: SettingsKey.learnCorrections)
        defaults.set(Replacement.encodeList(replacements), forKey: SettingsKey.replacements)
        defaults.set(inputDeviceUID, forKey: SettingsKey.inputDeviceUID)
        defaults.set(restoreClipboard, forKey: SettingsKey.restoreClipboard)
        defaults.set(duckAudio, forKey: SettingsKey.duckAudio)
    }
}

public enum SettingsKey {
    public static let engine = "speechEngine"
    public static let autoPaste = "autoPaste"
    public static let cleanup = "cleanupMode"
    public static let voiceCommands = "voiceCommands"
    public static let language = "language"
    public static let showWaveform = "showWaveform"
    public static let keepHistory = "keepHistory"
    public static let keepNotchVisible = "keepNotchVisible"
    public static let soundCues = "soundCues"
    public static let silenceTimeout = "silenceTimeout"
    public static let perAppStyle = "perAppStyle"
    public static let learnCorrections = "learnCorrections"
    public static let replacements = "replacements"
    public static let inputDeviceUID = "inputDeviceUID"
    public static let restoreClipboard = "restoreClipboard"
    public static let duckAudio = "duckAudio"
}
