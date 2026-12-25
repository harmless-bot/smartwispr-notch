import Foundation

/// Per-app formatting style inferred from the frontmost app's bundle identifier.
public enum AppStyleProfile: String, Codable, Sendable {
    case standard
    case casual
    case code

    private static let casualBundles: Set<String> = [
        "com.tinyspeck.slackmacgap",
        "com.hnc.Discord",
        "net.whatsapp.WhatsApp",
        "ru.keepcoder.Telegram",
        "com.apple.MobileSMS",
        "com.facebook.archon",
    ]

    private static let codeBundles: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "com.apple.dt.Xcode",
        "com.microsoft.VSCode",
        "com.vscodium.codium",
        "dev.zed.Zed",
    ]

    public static func detect(bundleID: String?) -> AppStyleProfile {
        guard let bundleID, !bundleID.isEmpty else { return .standard }
        if codeBundles.contains(bundleID) || bundleID.hasPrefix("com.jetbrains.") {
            return .code
        }
        if casualBundles.contains(bundleID) {
            return .casual
        }
        return .standard
    }

    /// Adjusts the user's chosen cleanup mode to fit the target app naturally.
    public func effectiveCleanup(from preferred: CleanupMode) -> CleanupMode {
        switch self {
        case .standard:
            preferred
        case .casual:
            // Casual chat reads more naturally without auto-appended periods.
            preferred == .smart ? .light : preferred
        case .code:
            // Preserve exact casing and avoid injecting prose punctuation in shells/IDEs.
            .off
        }
    }
}

/// A word or short phrase correction learned automatically from post-paste edits.
public struct LearnedCorrection: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(spoken.lowercased())->\(written)" }
    public var spoken: String
    public var written: String
    public var hits: Int
    public var lastSeen: Date

    public var isPromoted: Bool { hits >= AdaptiveMemory.promotionThreshold }

    public init(spoken: String, written: String, hits: Int = 1, lastSeen: Date = Date()) {
        self.spoken = spoken
        self.written = written
        self.hits = hits
        self.lastSeen = lastSeen
    }
}

/// Lightweight local word-diff extractor for post-paste self-learning.
public enum AdaptiveMemory {
    /// Promote a learned correction into active hotword boosting & replacements after 2 consistent fixes.
    public static let promotionThreshold = 2

    /// Compares a pasted transcript against the edited field text and returns a concise
    /// `(spoken, written)` pair when the user made a single targeted 1–3 word fix.
    public static func extractCorrection(pasted: String, edited: String) -> (spoken: String, written: String)? {
        let oldTokens = pasted.split(whereSeparator: \.isWhitespace).map(String.init)
        let newTokens = edited.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !oldTokens.isEmpty, !newTokens.isEmpty, oldTokens != newTokens else { return nil }

        // Trim shared prefix
        var prefix = 0
        while prefix < oldTokens.count && prefix < newTokens.count && oldTokens[prefix] == newTokens[prefix] {
            prefix += 1
        }
        // Trim shared suffix without crossing prefix
        var oldEnd = oldTokens.count
        var newEnd = newTokens.count
        while oldEnd > prefix && newEnd > prefix && oldTokens[oldEnd - 1] == newTokens[newEnd - 1] {
            oldEnd -= 1
            newEnd -= 1
        }

        let oldSpan = oldTokens[prefix..<oldEnd]
        let newSpan = newTokens[prefix..<newEnd]
        guard !oldSpan.isEmpty, !newSpan.isEmpty, oldSpan.count <= 3, newSpan.count <= 3 else { return nil }

        // Strip edge punctuation so "Parakeet," -> "Parakeet"
        let trimChars = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)
        let spoken = oldSpan.joined(separator: " ").trimmingCharacters(in: trimChars)
        let written = newSpan.joined(separator: " ").trimmingCharacters(in: trimChars)

        guard spoken.count >= 2, written.count >= 2, spoken != written else { return nil }
        // Ignore edits that only swapped case on a common word unless written looks like a proper term / camelCase
        if spoken.lowercased() == written.lowercased() && written == written.lowercased() {
            return nil
        }
        // Guard against rewriting huge unrelated spans inside a small paste
        if abs(oldTokens.count - newTokens.count) > 2 {
            return nil
        }
        return (spoken, written)
    }
}

/// Persists locally learned corrections (`~/Library/Application Support/SmartWispr/memory.json`).
public final class AdaptiveMemoryStore {
    public static let limit = 200

    public private(set) var items: [LearnedCorrection]
    private let fileURL: URL

    public static var defaultURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("SmartWispr", isDirectory: true).appendingPathComponent("memory.json")
    }

    public init(fileURL: URL = AdaptiveMemoryStore.defaultURL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? Self.decoder.decode([LearnedCorrection].self, from: data) {
            items = decoded
        } else {
            items = []
        }
    }

    /// Records a correction observation. Returns the updated entry and whether it just crossed promotion.
    @discardableResult
    public func record(spoken: String, written: String, now: Date = Date()) -> (entry: LearnedCorrection, newlyPromoted: Bool) {
        let key = spoken.lowercased()
        if let index = items.firstIndex(where: { $0.spoken.lowercased() == key && $0.written == written }) {
            let wasPromoted = items[index].isPromoted
            items[index].hits += 1
            items[index].lastSeen = now
            let updated = items.remove(at: index)
            items.insert(updated, at: 0)
            save()
            return (updated, !wasPromoted && updated.isPromoted)
        }
        let fresh = LearnedCorrection(spoken: spoken, written: written, hits: 1, lastSeen: now)
        items.insert(fresh, at: 0)
        if items.count > Self.limit {
            items.removeLast(items.count - Self.limit)
        }
        save()
        return (fresh, false)
    }

    /// Active replacement rules from promoted learned corrections.
    public var promotedReplacements: [Replacement] {
        items.filter(\.isPromoted).map { Replacement(spoken: $0.spoken, written: $0.written) }
    }

    public func remove(id: String) {
        items.removeAll { $0.id == id }
        save()
    }

    public func clear() {
        items.removeAll()
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(items).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("SmartWispr: could not save adaptive memory: \(error.localizedDescription)")
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
