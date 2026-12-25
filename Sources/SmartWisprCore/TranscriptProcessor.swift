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

/// System/editor action triggered by a spoken voice command.
public enum VoiceAction: String, Equatable, Sendable {
    case none
    case pressReturn
    case pressTab
    case undo
    case selectAll
    case copySelection
    case pasteClipboard
    case deleteLine
    case cancel

    public var badgeLabel: String {
        switch self {
        case .none: ""
        case .pressReturn: "Sent"
        case .pressTab: "Tab"
        case .undo: "Undo"
        case .selectAll: "Selected"
        case .copySelection: "Copied"
        case .pasteClipboard: "Pasted"
        case .deleteLine: "Deleted"
        case .cancel: "Cancelled"
        }
    }
}

public enum CommandCategory: String, Equatable, Sendable {
    /// Keys & actions: enter, send it, tab, undo, select all, copy/paste that, delete line.
    case action
    /// Editing & clearing: scratch that, scratch all, clear all, cancel, never mind.
    case edit
    /// Formatting & punctuation: new line, paragraph, bullet, comma, period, all caps, quote.
    case format
}

/// Tokenized span for rendering detected voice commands distinctly inside the live notch.
public struct DisplaySegment: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case text
        case command(symbol: String, category: CommandCategory)
    }

    public let text: String
    public let kind: Kind

    public init(text: String, kind: Kind) {
        self.text = text
        self.kind = kind
    }

    public var isCommand: Bool {
        if case .command = kind { return true }
        return false
    }
}

public struct ProcessedTranscript: Equatable, Sendable {
    public let text: String
    /// The transcript ended with "send it" / "enter": press Return after pasting.
    public let sendReturn: Bool
    /// Full key/system action requested by voice command.
    public let action: VoiceAction

    public init(text: String, sendReturn: Bool, action: VoiceAction = .none) {
        self.text = text
        self.sendReturn = sendReturn || action == .pressReturn
        self.action = action != .none ? action : (sendReturn ? .pressReturn : .none)
    }

    public var wordCount: Int { text.split(whereSeparator: \.isWhitespace).count }
}

/// Turns raw speech-recognizer output into cleaned text, actions, and command-highlighted spans.
public enum TranscriptProcessor {
    private struct CommandTokenSpec {
        let phrase: String
        let symbol: String
        let category: CommandCategory
    }

    /// Ordered longest-first so multi-word phrases win over single-word substrings.
    private static let displayCommands: [CommandTokenSpec] = [
        .init(phrase: "exclamation point", symbol: "!", category: .format),
        .init(phrase: "exclamation mark", symbol: "!", category: .format),
        .init(phrase: "open parenthesis", symbol: "(", category: .format),
        .init(phrase: "close parenthesis", symbol: ")", category: .format),
        .init(phrase: "cancel dictation", symbol: "✕", category: .edit),
        .init(phrase: "forward slash", symbol: "/", category: .format),
        .init(phrase: "question mark", symbol: "?", category: .format),
        .init(phrase: "new paragraph", symbol: "¶", category: .format),
        .init(phrase: "bullet point", symbol: "•", category: .format),
        .init(phrase: "open bracket", symbol: "[", category: .format),
        .init(phrase: "close bracket", symbol: "]", category: .format),
        .init(phrase: "dot dot dot", symbol: "…", category: .format),
        .init(phrase: "next bullet", symbol: "•", category: .format),
        .init(phrase: "delete that", symbol: "⌫", category: .edit),
        .init(phrase: "scratch that", symbol: "⌫", category: .edit),
        .init(phrase: "scratch all", symbol: "⌫", category: .edit),
        .init(phrase: "delete line", symbol: "⌫", category: .action),
        .init(phrase: "clear line", symbol: "⌫", category: .action),
        .init(phrase: "clear all", symbol: "⌫", category: .edit),
        .init(phrase: "never mind", symbol: "✕", category: .edit),
        .init(phrase: "press enter", symbol: "⏎", category: .action),
        .init(phrase: "hit enter", symbol: "⏎", category: .action),
        .init(phrase: "press tab", symbol: "⇥", category: .action),
        .init(phrase: "next field", symbol: "⇥", category: .action),
        .init(phrase: "select all", symbol: "⌘A", category: .action),
        .init(phrase: "paste that", symbol: "⌘V", category: .action),
        .init(phrase: "copy that", symbol: "⌘C", category: .action),
        .init(phrase: "undo that", symbol: "⌘Z", category: .action),
        .init(phrase: "open paren", symbol: "(", category: .format),
        .init(phrase: "close paren", symbol: ")", category: .format),
        .init(phrase: "open quote", symbol: "“", category: .format),
        .init(phrase: "close quote", symbol: "”", category: .format),
        .init(phrase: "uppercase", symbol: "AA", category: .format),
        .init(phrase: "capitalize", symbol: "Aa", category: .format),
        .init(phrase: "all caps", symbol: "AA", category: .format),
        .init(phrase: "next line", symbol: "↵", category: .format),
        .init(phrase: "new line", symbol: "↵", category: .format),
        .init(phrase: "full stop", symbol: ".", category: .format),
        .init(phrase: "semicolon", symbol: ";", category: .format),
        .init(phrase: "ellipsis", symbol: "…", category: .format),
        .init(phrase: "at sign", symbol: "@", category: .format),
        .init(phrase: "hashtag", symbol: "#", category: .format),
        .init(phrase: "send it", symbol: "⏎", category: .action),
        .init(phrase: "unquote", symbol: "”", category: .format),
        .init(phrase: "period", symbol: ".", category: .format),
        .init(phrase: "bullet", symbol: "•", category: .format),
        .init(phrase: "hyphen", symbol: "-", category: .format),
        .init(phrase: "escape", symbol: "✕", category: .edit),
        .init(phrase: "cancel", symbol: "✕", category: .edit),
        .init(phrase: "enter", symbol: "⏎", category: .action),
        .init(phrase: "comma", symbol: ",", category: .format),
        .init(phrase: "colon", symbol: ":", category: .format),
        .init(phrase: "slash", symbol: "/", category: .format),
        .init(phrase: "quote", symbol: "“", category: .format),
        .init(phrase: "dash", symbol: "-", category: .format),
        .init(phrase: "undo", symbol: "⌘Z", category: .action),
    ]

    private static let punctuationCommands: [(pattern: String, replacement: String)] = [
        (#"\s*\bnew paragraph\b\s*"#, "\n\n"),
        (#"\s*\b(?:new|next) line\b\s*"#, "\n"),
        (#"\s*\b(?:next bullet|bullet point|bullet)\b\s*"#, "\n• "),
        (#"\s*\bquestion mark\b"#, "?"),
        (#"\s*\bexclamation (?:mark|point)\b"#, "!"),
        (#"\s*\b(?:ellipsis|dot dot dot)\b"#, "..."),
        (#"\s*\b(?:period|full stop)\b(?=\s|$)"#, "."),
        (#"\s*\bcomma\b(?=\s|$)"#, ","),
        (#"\s*\bsemicolon\b(?=\s|$)"#, ";"),
        (#"\s*\bcolon\b(?=\s|$)"#, ":"),
        (#"\bopen paren(?:thesis)?\b\s*"#, "("),
        (#"\s*\bclose paren(?:thesis)?\b"#, ")"),
        (#"\bopen bracket\b\s*"#, "["),
        (#"\s*\bclose bracket\b"#, "]"),
        (#"\bopen quote\b\s*"#, "\""),
        (#"\s*\bclose quote\b"#, "\""),
        (#"\s*\b(?:hyphen|dash)\b\s*"#, "-"),
        (#"\s*\b(?:forward slash|slash)\b\s*"#, "/"),
        (#"\bat sign\b\s*"#, "@"),
        (#"\bhashtag\b\s*"#, "#"),
    ]

    private static let fillers = [
        #"(?i)\b(?:um+|uh+|uhm+|erm+|hmm+)\b[,\s]*"#,
        #"(?i)\byou know,\s*"#,
    ]

    public static func process(_ raw: String, cleanup: CleanupMode, voiceCommands: Bool, replacements: [Replacement] = []) -> ProcessedTranscript {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var action: VoiceAction = .none

        if voiceCommands, !text.isEmpty {
            // 1. Standalone shortcut/system commands (strip edge punctuation & fillers first).
            let stripped = stripFillersAndEdgePunctuation(text).lowercased()
            switch stripped {
            case "undo that", "undo":
                return ProcessedTranscript(text: "", sendReturn: false, action: .undo)
            case "select all":
                return ProcessedTranscript(text: "", sendReturn: false, action: .selectAll)
            case "copy that":
                return ProcessedTranscript(text: "", sendReturn: false, action: .copySelection)
            case "paste that":
                return ProcessedTranscript(text: "", sendReturn: false, action: .pasteClipboard)
            case "delete line", "clear line":
                return ProcessedTranscript(text: "", sendReturn: false, action: .deleteLine)
            case "cancel dictation", "escape", "cancel", "never mind":
                return ProcessedTranscript(text: "", sendReturn: false, action: .cancel)
            case "scratch all", "clear all":
                return ProcessedTranscript(text: "", sendReturn: false, action: .none)
            default:
                break
            }

            // 2. Trailing submit/navigation commands.
            if let range = text.range(of: #"(?:[,\s]+|^)(?:send it|hit enter|press enter|enter)[.!?]*$"#, options: [.regularExpression, .caseInsensitive]) {
                action = .pressReturn
                text.removeSubrange(range)
            } else if let range = text.range(of: #"(?:[,\s]+|^)(?:press tab|next field)[.!?]*$"#, options: [.regularExpression, .caseInsensitive]) {
                action = .pressTab
                text.removeSubrange(range)
            }

            // 3. Full buffer wipe command mid-utterance.
            if let range = text.range(of: #"(?:^|\s)\b(?:scratch all|clear all)\b[.!?,\s]*"#, options: [.regularExpression, .caseInsensitive]) {
                text = String(text[range.upperBound...])
            }

            // 4. "scratch that" / "delete that" drops everything since the last sentence break.
            text = replace(#"([.!?\n][ \t]*|^)[^.!?\n]*?\b(?:scratch|delete) that\b[,.]?[ \t]*"#, in: text, with: "$1", caseInsensitive: true)

            // 5. Inline quote / casing transforms.
            text = applyInlineTransforms(text)

            // 6. Punctuation & structural commands.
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

        return ProcessedTranscript(
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            sendReturn: action == .pressReturn,
            action: action
        )
    }

    /// Splits a live partial transcript into words the recognizer is unlikely to revise and the last two, which it often does.
    public static func splitPartial(_ transcript: String, isFinal: Bool) -> (confirmed: String, provisional: String) {
        if isFinal { return (transcript, "") }
        let words = transcript.split(separator: " ")
        guard words.count > 2 else { return ("", transcript) }
        return (words.dropLast(2).joined(separator: " "), words.suffix(2).joined(separator: " "))
    }

    /// Splits live text into plain speech spans and highlighted voice-command spans so the
    /// notch can render commands distinctly before release.
    public static func highlight(_ text: String, voiceCommands: Bool = true) -> [DisplaySegment] {
        guard voiceCommands, !text.isEmpty else {
            return text.isEmpty ? [] : [DisplaySegment(text: text, kind: .text)]
        }

        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var matches: [(range: NSRange, spec: CommandTokenSpec)] = []

        for spec in displayCommands {
            let escaped = NSRegularExpression.escapedPattern(for: spec.phrase)
            guard let rx = try? NSRegularExpression(pattern: "\\b\(escaped)\\b", options: [.caseInsensitive]) else { continue }
            for match in rx.matches(in: text, range: fullRange) {
                let candidate = match.range
                // Skip if overlapping a longer match already accepted.
                let overlaps = matches.contains { existing in
                    NSIntersectionRange(existing.range, candidate).length > 0
                }
                if !overlaps {
                    matches.append((candidate, spec))
                }
            }
        }

        guard !matches.isEmpty else {
            return [DisplaySegment(text: text, kind: .text)]
        }

        matches.sort { $0.range.location < $1.range.location }
        var result: [DisplaySegment] = []
        var cursor = 0
        for item in matches {
            if item.range.location > cursor {
                let plain = nsText.substring(with: NSRange(location: cursor, length: item.range.location - cursor))
                if !plain.isEmpty { result.append(DisplaySegment(text: plain, kind: .text)) }
            }
            let rawSlice = nsText.substring(with: item.range)
            result.append(DisplaySegment(text: rawSlice, kind: .command(symbol: item.spec.symbol, category: item.spec.category)))
            cursor = item.range.location + item.range.length
        }
        if cursor < nsText.length {
            let tail = nsText.substring(from: cursor)
            if !tail.isEmpty { result.append(DisplaySegment(text: tail, kind: .text)) }
        }
        return result
    }

    private static func applyInlineTransforms(_ input: String) -> String {
        var text = input
        if let rx = try? NSRegularExpression(pattern: #"\bquote\s+(.+?)\s+unquote\b"#, options: [.caseInsensitive]) {
            text = rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\"$1\"")
        }
        if let rx = try? NSRegularExpression(pattern: #"\b(?:all caps|uppercase)\s+([A-Za-z0-9_-]+)"#, options: [.caseInsensitive]) {
            var mutable = text
            let matches = rx.matches(in: mutable, range: NSRange(mutable.startIndex..., in: mutable)).reversed()
            for match in matches {
                guard let full = Range(match.range, in: mutable),
                      let word = Range(match.range(at: 1), in: mutable) else { continue }
                mutable.replaceSubrange(full, with: mutable[word].uppercased())
            }
            text = mutable
        }
        if let rx = try? NSRegularExpression(pattern: #"\bcapitalize\s+([A-Za-z0-9_-]+)"#, options: [.caseInsensitive]) {
            var mutable = text
            let matches = rx.matches(in: mutable, range: NSRange(mutable.startIndex..., in: mutable)).reversed()
            for match in matches {
                guard let full = Range(match.range, in: mutable),
                      let word = Range(match.range(at: 1), in: mutable) else { continue }
                let str = String(mutable[word])
                mutable.replaceSubrange(full, with: str.prefix(1).uppercased() + str.dropFirst())
            }
            text = mutable
        }
        return text
    }

    private static func stripFillersAndEdgePunctuation(_ text: String) -> String {
        var out = text
        for pattern in fillers {
            out = replace(pattern, in: out, with: " ")
        }
        let trim = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        return out.trimmingCharacters(in: trim)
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
