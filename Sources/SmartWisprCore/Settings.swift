import Foundation

/// Speech recognition backend.
public enum SpeechEngine: String, CaseIterable, Codable, Sendable {
    case apple
    case parakeetV3

    public var title: String {
        switch self {
        case .apple: "Apple On-Device"
        case .parakeetV3: "NVIDIA Parakeet v3"
        }
    }

    public var detail: String {
        switch self {
        case .apple: "Built into macOS · 0 MB"
        case .parakeetV3: "Neural Engine · ~460 MB · lowest latency"
        }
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
    public var replacements: [Replacement]

    public static let defaults = SmartWisprSettings(
        engine: .apple, autoPaste: true, cleanup: .light, voiceCommands: true, language: "en-US", showWaveform: true, keepHistory: true,
        keepNotchVisible: true, soundCues: true, silenceTimeout: 4, replacements: []
    )

    public static let silenceTimeouts = [0, 2, 4, 8]

    /// Languages offered in Settings. Recognition runs on device where macOS supports it.
    public static let languages: [(id: String, name: String)] = [
        ("en-US", "English (US)"), ("en-IN", "English (India)"), ("en-GB", "English (UK)"),
        ("hi-IN", "Hindi"), ("es-ES", "Spanish"), ("fr-FR", "French"), ("de-DE", "German"), ("ja-JP", "Japanese"),
    ]

    public init(engine: SpeechEngine = .apple, autoPaste: Bool, cleanup: CleanupMode, voiceCommands: Bool, language: String, showWaveform: Bool, keepHistory: Bool,
                keepNotchVisible: Bool, soundCues: Bool, silenceTimeout: Int, replacements: [Replacement]) {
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
        self.replacements = replacements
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
            replacements: Replacement.decodeList(defaults.string(forKey: SettingsKey.replacements)) ?? fallback.replacements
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
        defaults.set(Replacement.encodeList(replacements), forKey: SettingsKey.replacements)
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
    public static let replacements = "replacements"
}
