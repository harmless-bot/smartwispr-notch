import Foundation

/// How much SmartWispr tidies a transcript before pasting it.
public enum CleanupMode: String, CaseIterable, Codable, Sendable {
    /// Paste exactly what was recognized.
    case off
    /// Remove filler words, fix spacing before punctuation, capitalize the first letter.
    case light
    /// Light cleanup, plus a closing period on sentences of four words or more.
    case smart

    public var title: String {
        switch self {
        case .off: "Off"
        case .light: "Light"
        case .smart: "Smart"
        }
    }
}

public struct ProcessedTranscript: Equatable, Sendable {
    public let text: String
    /// The transcript ended with "send it": press Return after pasting.
    public let sendReturn: Bool

    public init(text: String, sendReturn: Bool) {
        self.text = text
        self.sendReturn = sendReturn
    }

    public var wordCount: Int { text.split(whereSeparator: \.isWhitespace).count }
}

/// Turns raw speech-recognizer output into the text that gets pasted.
public enum TranscriptProcessor {
    private static let punctuationCommands: [(pattern: String, replacement: String)] = [
        (#"\s*\bnew paragraph\b\s*"#, "\n\n"),
        (#"\s*\bnew line\b\s*"#, "\n"),
        (#"\s*\bquestion mark\b"#, "?"),
        (#"\s*\bexclamation (?:mark|point)\b"#, "!"),
        (#"\s*\b(?:period|full stop)\b(?=\s|$)"#, "."),
        (#"\s*\bcomma\b(?=\s|$)"#, ","),
        (#"\s*\bsemicolon\b(?=\s|$)"#, ";"),
        (#"\s*\bcolon\b(?=\s|$)"#, ":"),
    ]

    private static let fillers = [
        #"(?i)\b(?:um+|uh+|uhm+|erm+|hmm+)\b[,\s]*"#,
        #"(?i)\byou know,\s*"#,
    ]

    public static func process(_ raw: String, cleanup: CleanupMode, voiceCommands: Bool, replacements: [Replacement] = []) -> ProcessedTranscript {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var sendReturn = false

        if voiceCommands, !text.isEmpty {
            if let range = text.range(of: #"(?:[,\s]+|^)(?:send it|hit enter|press enter|enter)[.!?]*$"#, options: [.regularExpression, .caseInsensitive]) {
                sendReturn = true
                text.removeSubrange(range)
            }
            // "scratch that" drops everything said since the last sentence break.
            text = replace(#"([.!?\n][ \t]*|^)[^.!?\n]*?\bscratch that\b[,.]?[ \t]*"#, in: text, with: "$1", caseInsensitive: true)
            for command in punctuationCommands {
                text = replace(command.pattern, in: text, with: command.replacement, caseInsensitive: true)
            }
        }

        if cleanup != .off {
            for pattern in fillers {
                text = replace(pattern, in: text, with: " ")
            }
            text = replace(#"[ \t]{2,}"#, in: text, with: " ")
            text = replace(#"[ \t]+([,.;:!?])"#, in: text, with: "$1")
            text = replace(#"[ \t]*\n[ \t]*"#, in: text, with: "\n")
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            text = capitalizingSentences(text)
            if cleanup == .smart, let last = text.last, !".!?:;\n".contains(last),
               text.split(whereSeparator: \.isWhitespace).count >= 4 {
                text += "."
            }
        }

        // Custom words go last, so their written form is kept exactly as the user typed it.
        if !replacements.isEmpty {
            text = Replacement.apply(replacements, to: text)
        }

        return ProcessedTranscript(text: text.trimmingCharacters(in: .whitespacesAndNewlines), sendReturn: sendReturn)
    }

    /// Splits a live partial transcript into words the recognizer is unlikely to revise and the last two, which it often does.
    public static func splitPartial(_ transcript: String, isFinal: Bool) -> (confirmed: String, provisional: String) {
        if isFinal { return (transcript, "") }
        let words = transcript.split(separator: " ")
        guard words.count > 2 else { return ("", transcript) }
        return (words.dropLast(2).joined(separator: " "), words.suffix(2).joined(separator: " "))
    }

    /// Capitalizes the first letter of the text and of each sentence after ". ", "! ", "? " or a line break.
    private static func capitalizingSentences(_ text: String) -> String {
        var result = ""
        var capitalizeNext = true
        for character in text {
            if capitalizeNext, character.isLetter {
                result += character.uppercased()
                capitalizeNext = false
            } else {
                result.append(character)
                if ".!?\n".contains(character) {
                    capitalizeNext = true
                } else if !character.isWhitespace {
                    capitalizeNext = false
                }
            }
        }
        return result
    }

    private static func replace(_ pattern: String, in text: String, with template: String, caseInsensitive: Bool = false) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}
