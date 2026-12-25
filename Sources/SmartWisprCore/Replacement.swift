import Foundation

/// A custom word: when SmartWispr hears `spoken`, it writes `written` instead.
/// Use it for names the recognizer misspells, or shortcuts such as "my email" → your address.
public struct Replacement: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var spoken: String
    public var written: String

    public init(id: UUID = UUID(), spoken: String, written: String) {
        self.id = id
        self.spoken = spoken
        self.written = written
    }

    /// Applies every replacement as a whole-word, case-insensitive match. Longer phrases go first,
    /// so "my work email" wins over "my email".
    public static func apply(_ replacements: [Replacement], to text: String) -> String {
        let usable = replacements
            .map { (spoken: $0.spoken.trimmingCharacters(in: .whitespacesAndNewlines), written: $0.written) }
            .filter { !$0.spoken.isEmpty }
            .sorted { $0.spoken.count > $1.spoken.count }
        var result = text
        for item in usable {
            let words = item.spoken.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
            let pattern = #"(?<![\p{L}\p{N}])"# + words.joined(separator: #"\s+"#) + #"(?![\p{L}\p{N}])"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            result = regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                    withTemplate: NSRegularExpression.escapedTemplate(for: item.written))
        }
        return result
    }

    public static func encodeList(_ list: [Replacement]) -> String {
        guard let data = try? JSONEncoder().encode(list) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decodeList(_ string: String?) -> [Replacement]? {
        guard let string, let data = string.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([Replacement].self, from: data)
    }
}
