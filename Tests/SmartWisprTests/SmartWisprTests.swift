import Foundation
import XCTest
@testable import SmartWisprCore

final class TranscriptProcessorTests: XCTestCase {
    private func process(_ raw: String, _ cleanup: CleanupMode = .light, commands: Bool = true) -> ProcessedTranscript {
        TranscriptProcessor.process(raw, cleanup: cleanup, voiceCommands: commands)
    }

    func testOffLeavesTextAsRecognized() {
        XCTAssertEqual(process("um so hello there", .off, commands: false).text, "um so hello there")
    }

    func testLightCleanupRemovesFillersAndCapitalizes() {
        XCTAssertEqual(process("um so uh the build is ready").text, "So the build is ready")
        XCTAssertEqual(process("you know, it works").text, "It works")
    }

    func testSmartCleanupEndsLongSentencesWithAPeriod() {
        XCTAssertEqual(process("the build is ready now", .smart).text, "The build is ready now.")
        XCTAssertEqual(process("ship it", .smart).text, "Ship it")
        XCTAssertEqual(process("is it ready yet, Sam?", .smart).text, "Is it ready yet, Sam?")
    }

    func testPunctuationCommands() {
        XCTAssertEqual(process("hello comma world period").text, "Hello, world.")
        XCTAssertEqual(process("are you there question mark").text, "Are you there?")
        XCTAssertEqual(process("wow exclamation point").text, "Wow!")
        XCTAssertEqual(process("first new line second").text, "First\nSecond")
        XCTAssertEqual(process("one new paragraph two").text, "One\n\nTwo")
    }

    func testCommandsAreLiteralWhenTurnedOff() {
        XCTAssertEqual(process("hello comma world", commands: false).text, "Hello comma world")
    }

    func testScratchThatDropsTheCurrentSentence() {
        XCTAssertEqual(process("The build is ready. Send it to Bob scratch that send it to Sam.").text, "The build is ready. Send it to Sam.")
    }

    func testSendItPressesReturnAndIsRemoved() {
        let result = process("see you at noon send it")
        XCTAssertEqual(result.text, "See you at noon")
        XCTAssertTrue(result.sendReturn)
        XCTAssertFalse(process("I will send it tomorrow").sendReturn)
    }

    func testEnterVoiceCommandVariants() {
        let trailing = process("ship the build enter")
        XCTAssertEqual(trailing.text, "Ship the build")
        XCTAssertTrue(trailing.sendReturn)

        let punctuated = process("looks good, enter.")
        XCTAssertEqual(punctuated.text, "Looks good")
        XCTAssertTrue(punctuated.sendReturn)

        let hitEnter = process("open settings press enter")
        XCTAssertEqual(hitEnter.text, "Open settings")
        XCTAssertTrue(hitEnter.sendReturn)

        let standalone = process("enter")
        XCTAssertEqual(standalone.text, "")
        XCTAssertTrue(standalone.sendReturn)

        let midSentence = process("I will enter the room")
        XCTAssertEqual(midSentence.text, "I will enter the room")
        XCTAssertFalse(midSentence.sendReturn)
    }

    func testExpandedVoiceCommandsAndHighlighting() {
        let bullet = process("tasks bullet buy milk next bullet ship app")
        XCTAssertTrue(bullet.text.contains("\n•"))

        let caps = process("say all caps asap please")
        XCTAssertEqual(caps.text, "Say ASAP please")

        let quoted = process("title quote hello world unquote")
        XCTAssertEqual(quoted.text, "Title \"hello world\"")

        let undo = process("undo that")
        XCTAssertEqual(undo.action, .undo)
        XCTAssertEqual(undo.text, "")

        let selectAll = process("select all")
        XCTAssertEqual(selectAll.action, .selectAll)

        let tab = process("first name press tab")
        XCTAssertEqual(tab.text, "First name")
        XCTAssertEqual(tab.action, .pressTab)

        let segments = TranscriptProcessor.highlight("ship the build new line enter")
        XCTAssertTrue(segments.contains { $0.isCommand && $0.text.lowercased() == "new line" })
        XCTAssertTrue(segments.contains { $0.isCommand && $0.text.lowercased() == "enter" })
        XCTAssertTrue(segments.contains { !$0.isCommand && $0.text.contains("ship the build") })
    }

    func testEmptyInputStaysEmpty() {
        XCTAssertEqual(process("   ").text, "")
        XCTAssertEqual(process("um uh").text, "")
    }

    func testWordCount() {
        XCTAssertEqual(process("one two\nthree", .off).wordCount, 3)
    }

    func testSplitPartialKeepsTheLastTwoWordsProvisional() {
        XCTAssertEqual(TranscriptProcessor.splitPartial("one two", isFinal: false).provisional, "one two")
        let split = TranscriptProcessor.splitPartial("the build is ready now", isFinal: false)
        XCTAssertEqual(split.confirmed, "the build is")
        XCTAssertEqual(split.provisional, "ready now")
        XCTAssertEqual(TranscriptProcessor.splitPartial("done here now", isFinal: true).confirmed, "done here now")
    }
}

final class ReplacementTests: XCTestCase {
    func testWholeWordCaseInsensitive() {
        let list = [Replacement(spoken: "smart whisper", written: "SmartWispr"), Replacement(spoken: "cat", written: "dog")]
        XCTAssertEqual(Replacement.apply(list, to: "I use Smart  Whisper, not concat. Cat!"), "I use SmartWispr, not concat. dog!")
    }

    func testLongerPhrasesWinAndSpecialCharactersAreLiteral() {
        let list = [Replacement(spoken: "my email", written: "a@b.com"), Replacement(spoken: "my work email", written: "$1 work\\me")]
        XCTAssertEqual(Replacement.apply(list, to: "send my work email and my email"), "send $1 work\\me and a@b.com")
    }

    func testEmptySpokenIsIgnoredAndListRoundTrips() {
        let list = [Replacement(spoken: "  ", written: "x"), Replacement(spoken: "gm", written: "good morning")]
        XCTAssertEqual(Replacement.apply(list, to: "gm all"), "good morning all")
        XCTAssertEqual(Replacement.decodeList(Replacement.encodeList(list)), list)
        XCTAssertNil(Replacement.decodeList("not json"))
    }

    func testProcessorAppliesReplacementsAfterCleanup() {
        let result = TranscriptProcessor.process("um ping alex period", cleanup: .light, voiceCommands: true,
                                                 replacements: [Replacement(spoken: "alex", written: "@alex")])
        XCTAssertEqual(result.text, "Ping @alex.")
    }
}

final class SettingsTests: XCTestCase {
    func testRoundTripAndDefaults() throws {
        let suite = "SmartWisprTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(SmartWisprSettings.load(from: defaults), .defaults)
        var settings = SmartWisprSettings.defaults
        settings.autoPaste = false
        settings.cleanup = .smart
        settings.language = "hi-IN"
        settings.keepNotchVisible = false
        settings.soundCues = false
        settings.silenceTimeout = 8
        settings.inputDeviceUID = "BuiltInMicrophoneDevice"
        settings.restoreClipboard = false
        settings.duckAudio = false
        settings.replacements = [Replacement(spoken: "gm", written: "good morning")]
        settings.save(to: defaults)
        XCTAssertEqual(SmartWisprSettings.load(from: defaults), settings)
    }

    func testUnknownCleanupFallsBackToDefault() throws {
        let suite = "SmartWisprTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("aggressive", forKey: SettingsKey.cleanup)
        XCTAssertEqual(SmartWisprSettings.load(from: defaults).cleanup, .light)
    }

    func testEngineRoundTripAndUnknownFallback() throws {
        let suite = "SmartWisprTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = SmartWisprSettings.defaults
        for choice in SpeechEngine.allCases {
            settings.engine = choice
            settings.save(to: defaults)
            XCTAssertEqual(SmartWisprSettings.load(from: defaults).engine, choice)
        }
        XCTAssertTrue(SpeechEngine.phonon2.isEnglishOnly)
        XCTAssertTrue(SpeechEngine.bark3Clean.isEnglishOnly)
        XCTAssertFalse(SpeechEngine.parakeetUltra.isEnglishOnly)
        defaults.set("nonexistent-engine", forKey: SettingsKey.engine)
        XCTAssertEqual(SmartWisprSettings.load(from: defaults).engine, .apple)
    }
}

final class HistoryStoreTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("smartwispr-\(UUID().uuidString)/history.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    func testAddPersistsNewestFirst() {
        let store = HistoryStore(fileURL: url)
        store.add(DictationRecord(text: "first", rawText: "first", duration: 1, app: "Notes"))
        store.add(DictationRecord(text: "second one", rawText: "second one", duration: 1, app: "Slack"))
        let reloaded = HistoryStore(fileURL: url)
        XCTAssertEqual(reloaded.records.map(\.text), ["second one", "first"])
        XCTAssertEqual(reloaded.wordsToday(), 3)
    }

    func testKeepsOnlyTheLimit() {
        let store = HistoryStore(fileURL: url)
        for index in 0..<(HistoryStore.limit + 5) {
            store.add(DictationRecord(text: "\(index)", rawText: "\(index)", duration: 1, app: "Notes"))
        }
        XCTAssertEqual(store.records.count, HistoryStore.limit)
        XCTAssertEqual(store.records.first?.text, "\(HistoryStore.limit + 4)")
    }

    func testClearEmptiesTheFile() {
        let store = HistoryStore(fileURL: url)
        store.add(DictationRecord(text: "x", rawText: "x", duration: 1, app: "Notes"))
        store.clear()
        XCTAssertTrue(HistoryStore(fileURL: url).records.isEmpty)
    }

    func testAverageWPMAndStreak() {
        let store = HistoryStore(fileURL: url)
        let calendar = Calendar.current
        let now = Date()
        XCTAssertNil(store.averageWPM(now: now))
        XCTAssertEqual(store.streakDays(now: now), 0)
        for back in [3, 2, 1] {
            let date = calendar.date(byAdding: .day, value: -back, to: now)!
            store.add(DictationRecord(date: date, text: "a b", rawText: "", duration: 2, app: "Notes"))
        }
        XCTAssertEqual(store.streakDays(now: now), 3, "a streak still counts before today's first dictation")
        store.add(DictationRecord(date: now, text: Array(repeating: "w", count: 30).joined(separator: " "), rawText: "", duration: 15, app: "Notes"))
        store.add(DictationRecord(date: now, text: Array(repeating: "w", count: 10).joined(separator: " "), rawText: "", duration: 5, app: "Notes"))
        XCTAssertEqual(store.averageWPM(now: now), 120)
        XCTAssertEqual(store.streakDays(now: now), 4)
    }

    func testDeleteSearchAndMarkdown() throws {
        let store = HistoryStore(fileURL: url)
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-24T09:30:00Z"))
        store.add(DictationRecord(date: date, text: "Ship the café build", rawText: "", duration: 2, app: "Slack"))
        store.add(DictationRecord(date: date.addingTimeInterval(60), text: "Lunch at noon\nok", rawText: "", duration: 2, app: "Messages"))
        XCTAssertEqual(store.search("CAFE ship").map(\.app), ["Slack"])
        XCTAssertEqual(store.search("messages").count, 1)
        XCTAssertEqual(store.search("  ").count, 2)

        let markdown = HistoryStore.markdown(store.records, timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(markdown, """
        # SmartWispr dictations

        ## Thursday, 24 December 2026

        - **09:31** · Messages · 4 words  \n  Lunch at noon
          ok
        - **09:30** · Slack · 4 words  \n  Ship the café build

        """)

        store.delete(id: store.records[0].id)
        XCTAssertEqual(HistoryStore(fileURL: url).records.map(\.app), ["Slack"])
    }

    func testWordsTodayIgnoresOtherDays() {
        let store = HistoryStore(fileURL: url)
        store.add(DictationRecord(date: Date(timeIntervalSinceNow: -3 * 86_400), text: "old words here", rawText: "", duration: 1, app: "Notes"))
        store.add(DictationRecord(text: "new", rawText: "", duration: 1, app: "Notes"))
        XCTAssertEqual(store.wordsToday(), 1)
    }
}

final class AdaptiveMemoryTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("smartwispr-mem-\(UUID().uuidString)/memory.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    func testExtractsTargetedCorrectionsAndIgnoresNoise() {
        let pair = AdaptiveMemory.extractCorrection(pasted: "I love using Paris Kite daily", edited: "I love using Parakeet daily")
        XCTAssertEqual(pair?.spoken, "Paris Kite")
        XCTAssertEqual(pair?.written, "Parakeet")
        XCTAssertNil(AdaptiveMemory.extractCorrection(pasted: "hello world", edited: "hello world"))
        XCTAssertNil(AdaptiveMemory.extractCorrection(pasted: "one two three four", edited: "completely different long rewrite text here"))
    }

    func testStorePromotesAfterThresholdAndPersists() {
        let store = AdaptiveMemoryStore(fileURL: url)
        let first = store.record(spoken: "paris kite", written: "Parakeet")
        XCTAssertFalse(first.newlyPromoted)
        XCTAssertTrue(store.promotedReplacements.isEmpty)

        let second = store.record(spoken: "Paris Kite", written: "Parakeet")
        XCTAssertTrue(second.newlyPromoted)
        XCTAssertEqual(second.entry.hits, 2)

        let reloaded = AdaptiveMemoryStore(fileURL: url)
        XCTAssertEqual(reloaded.promotedReplacements.count, 1)
        XCTAssertEqual(reloaded.promotedReplacements.first?.written, "Parakeet")
    }

    func testAppStyleProfileDetection() {
        XCTAssertEqual(AppStyleProfile.detect(bundleID: "com.tinyspeck.slackmacgap"), .casual)
        XCTAssertEqual(AppStyleProfile.casual.effectiveCleanup(from: .smart), .light)
        XCTAssertEqual(AppStyleProfile.detect(bundleID: "com.apple.Terminal"), .code)
        XCTAssertEqual(AppStyleProfile.code.effectiveCleanup(from: .smart), .off)
        XCTAssertEqual(AppStyleProfile.detect(bundleID: "com.apple.Notes"), .standard)
        XCTAssertEqual(AppStyleProfile.standard.effectiveCleanup(from: .smart), .smart)
    }
}
