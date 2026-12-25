import Foundation

public struct DictationRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var date: Date
    public var text: String
    public var rawText: String
    public var duration: Double
    public var app: String

    public init(id: UUID = UUID(), date: Date = Date(), text: String, rawText: String, duration: Double, app: String) {
        self.id = id
        self.date = date
        self.text = text
        self.rawText = rawText
        self.duration = duration
        self.app = app
    }

    public var wordCount: Int { text.split(whereSeparator: \.isWhitespace).count }
}

/// Recent dictations, newest first, saved as JSON on this Mac only.
public final class HistoryStore {
    public static let limit = 200

    public private(set) var records: [DictationRecord]
    private let fileURL: URL

    public static var defaultURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("SmartWispr", isDirectory: true).appendingPathComponent("history.json")
    }

    public init(fileURL: URL = HistoryStore.defaultURL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? Self.decoder.decode([DictationRecord].self, from: data) {
            records = decoded
        } else {
            records = []
        }
    }

    public func add(_ record: DictationRecord) {
        records.insert(record, at: 0)
        if records.count > Self.limit { records.removeLast(records.count - Self.limit) }
        save()
    }

    public func clear() {
        records.removeAll()
        save()
    }

    /// Total words dictated today, for the menu header.
    public func wordsToday(calendar: Calendar = .current, now: Date = Date()) -> Int {
        records.filter { calendar.isDate($0.date, inSameDayAs: now) }.reduce(0) { $0 + $1.wordCount }
    }

    /// Words per minute across today's dictations, or nil before the first one.
    public func averageWPM(calendar: Calendar = .current, now: Date = Date()) -> Int? {
        let today = records.filter { calendar.isDate($0.date, inSameDayAs: now) && $0.duration >= 1 }
        let minutes = today.reduce(0) { $0 + $1.duration } / 60
        guard minutes > 0 else { return nil }
        return Int((Double(today.reduce(0) { $0 + $1.wordCount }) / minutes).rounded())
    }

    /// Consecutive days with at least one dictation, counting back from today (or yesterday, if today has none yet).
    public func streakDays(calendar: Calendar = .current, now: Date = Date()) -> Int {
        let days = Set(records.map { calendar.startOfDay(for: $0.date) })
        var day = calendar.startOfDay(for: now)
        if !days.contains(day) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day), days.contains(yesterday) else { return 0 }
            day = yesterday
        }
        var count = 0
        while days.contains(day) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(records).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("SmartWispr: could not save history: \(error.localizedDescription)")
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
