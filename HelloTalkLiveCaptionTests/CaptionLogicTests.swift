import XCTest
@testable import HelloTalkLiveCaption

final class CaptionLogicTests: XCTestCase {

    func testQuestionFormattingAndPronounFix() {
        let seg = SmartSentenceSegmenter()
        XCTAssertEqual(seg.formatSentence("where do you live", isFinal: true), "Where do you live?")
        XCTAssertEqual(seg.formatSentence("i'm from vietnam", isFinal: true), "I'm from vietnam.")
        XCTAssertEqual(seg.formatSentence("you know what i mean right", isFinal: true), "You know what I mean right?")
    }

    func testFillerWordCleanup() {
        let seg = SmartSentenceSegmenter()
        let cleaned = seg.cleanFillers("um hello uh everyone the the weather is nice", enabled: true)
        XCTAssertEqual(cleaned, "hello everyone the weather is nice")
    }

    func testLongClauseSplittingAtConnector() {
        let seg = SmartSentenceSegmenter()
        var committed: [String] = []
        seg.onSentenceCommitted = { committed.append($0) }

        let longUtterance = "i wanted to join the voice room earlier but my internet connection was slow"
        seg.onPartial(longUtterance, filterFillers: true)

        XCTAssertEqual(committed.count, 1)
        XCTAssertEqual(committed.first, "I wanted to join the voice room earlier.")
    }

    func testQuickReplyIntentMatching() {
        let replies = QuickReplyGenerator.shared.matchOfflineReplies("Can you hear me clearly?")
        XCTAssertFalse(replies.isEmpty)
        XCTAssertTrue(replies.first?.english.contains("loud and clear") == true)
        XCTAssertFalse(replies.first?.vietnamese.isEmpty == true)
    }

    func testVocabularyStorePersistence() {
        let tmpUrl = FileManager.default.temporaryDirectory.appendingPathComponent("test_vocab_\(UUID().uuidString).json")
        let store = VocabularyStore(customURL: tmpUrl)
        store.save(english: "awesome", vietnamese: "tuyệt vời")
        store.save(english: "never mind", vietnamese: "đừng bận tâm")

        let all = store.loadAll()
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all.first?.english, "never mind")

        if let idToDel = all.first?.id {
            store.delete(id: idToDel)
        }
        XCTAssertEqual(store.loadAll().count, 1)
        store.clearAll()
        XCTAssertEqual(store.loadAll().count, 0)
        try? FileManager.default.removeItem(at: tmpUrl)
    }

    func testYouTubeVideoIdExtractionAndCaptionParsing() {
        let f = YouTubeTranscriptFetcher.shared
        XCTAssertEqual(f.extractVideoId(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=12s"), "dQw4w9WgXcQ")
        XCTAssertEqual(f.extractVideoId(from: "https://youtu.be/abcDEF12345?si=xyz"), "abcDEF12345")
        XCTAssertEqual(f.extractVideoId(from: "https://youtube.com/shorts/9876543210a"), "9876543210a")

        let json3 = """
        {"events":[{"tStartMs":1500,"dDurationMs":2200,"segs":[{"utf8":"Hello "},{"utf8":"everyone &amp; welcome!"}]}]}
        """.data(using: .utf8)!
        let cues = f.parseJson3Captions(data: json3)
        XCTAssertEqual(cues.count, 1)
        XCTAssertEqual(cues.first?.startSec, 1.5)
        XCTAssertEqual(cues.first?.english, "Hello everyone & welcome!")
    }

    func testPiPSizePresetsAndOpacityClamping() {
        let small = PiPCaptionContentViewController.sizeForPreset(0)
        let medium = PiPCaptionContentViewController.sizeForPreset(1)
        let large = PiPCaptionContentViewController.sizeForPreset(2)

        XCTAssertTrue(small.height < medium.height && medium.height < large.height)
        XCTAssertEqual(PiPCaptionContentViewController.clampOpacity(0.05), 0.20, accuracy: 0.001)
        XCTAssertEqual(PiPCaptionContentViewController.clampOpacity(1.50), 1.00, accuracy: 0.001)
        XCTAssertEqual(PiPCaptionContentViewController.clampOpacity(0.65), 0.65, accuracy: 0.001)

        // Verify SampleBuffer bitmap PiP frame renders non-nil IOSurface buffer & PTT state updates
        let vc = PiPCaptionContentViewController()
        vc.updateActiveCaption(english: "How are you?", vietnamese: "Bạn khỏe không?")
        XCTAssertNotNil(vc.renderPixelBuffer())
    }

    func testSourceLanguagesAndCjkFormatting() {
        XCTAssertEqual(SourceLanguage.english.translateCode, "en")
        XCTAssertEqual(SourceLanguage.chinese.translateCode, "zh-CN")
        XCTAssertEqual(SourceLanguage.japanese.translateCode, "ja")
        XCTAssertEqual(SourceLanguage.korean.translateCode, "ko")

        let seg = SmartSentenceSegmenter()
        XCTAssertEqual(seg.formatSentence("你好吗", isFinal: true), "你好吗?")
        XCTAssertEqual(seg.formatSentence("元気ですか？", isFinal: true), "元気ですか？")
    }
}
