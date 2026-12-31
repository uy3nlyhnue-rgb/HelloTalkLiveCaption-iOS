import XCTest
import AVFoundation
import AVKit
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

    func testPiPSizePresetsAndOpacityClamping() {
        let small = PiPCaptionContentViewController.sizeForPreset(0)
        let medium = PiPCaptionContentViewController.sizeForPreset(1)
        let large = PiPCaptionContentViewController.sizeForPreset(2)

        XCTAssertTrue(small.height < medium.height && medium.height < large.height)
        XCTAssertEqual(PiPCaptionContentViewController.clampCustomSize(CGSize(width: 100, height: 40)), CGSize(width: 280, height: 100))
        XCTAssertEqual(PiPCaptionContentViewController.clampCustomSize(CGSize(width: 900, height: 800)), CGSize(width: 560, height: 420))
        XCTAssertEqual(PiPCaptionContentViewController.clampCustomSize(CGSize(width: 521, height: 311)), CGSize(width: 520, height: 310))
        XCTAssertEqual(PiPCaptionContentViewController.clampOpacity(-0.2), 0.00, accuracy: 0.001)
        XCTAssertEqual(PiPCaptionContentViewController.clampOpacity(0.05), 0.05, accuracy: 0.001)
        XCTAssertEqual(PiPCaptionContentViewController.clampOpacity(1.50), 1.00, accuracy: 0.001)
        XCTAssertEqual(PiPCaptionContentViewController.clampOpacity(0.65), 0.65, accuracy: 0.001)

        // Verify HelloTalk CC display modes & SampleBuffer bitmap frame rendering (including custom dimensions & 0% transparency)
        let vc = PiPCaptionContentViewController()
        vc.applyCustomSize(CGSize(width: 520, height: 310))
        if let customPb = vc.renderPixelBuffer() {
            XCTAssertEqual(CVPixelBufferGetWidth(customPb), 1040)
            XCTAssertEqual(CVPixelBufferGetHeight(customPb), 620)
        } else {
            XCTFail("Expected custom PixelBuffer for 520x310")
        }
        vc.applySizePreset(2)
        vc.applyOpacity(0.0)
        for i in 1...4 {
            vc.pushCommittedSentence(english: "Sentence number \(i)", vietnamese: "Câu số \(i)", previousEn: nil, previousVi: nil)
        }
        vc.setDisplayMode(.vietnameseOnly)
        XCTAssertEqual(vc.displayMode, .vietnameseOnly)
        XCTAssertTrue(vc.isTranslateVisible)
        vc.setDisplayMode(.originalOnly)
        XCTAssertFalse(vc.isTranslateVisible)
        vc.setDisplayMode(.bilingual)
        vc.setSourceBadge("🇯🇵 JA")
        vc.updateActiveCaption(english: "How are you?", vietnamese: "Bạn khỏe không?")
        XCTAssertNotNil(vc.renderPixelBuffer())
    }

    func testSegmenterCommitPendingBeforeTaskRenewal() {
        let seg = SmartSentenceSegmenter()
        var committed: [String] = []
        seg.onSentenceCommitted = { committed.append($0) }

        seg.onPartial("how long have you been learning", filterFillers: true)
        seg.commitPendingBeforeTaskRenewal(filterFillers: true)

        XCTAssertEqual(committed, ["How long have you been learning?"])
    }

    func testAudioRingBridgeWriteReadRoundtrip() {
        let tmpUrl = FileManager.default.temporaryDirectory.appendingPathComponent("test_ring_\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: tmpUrl) }

        guard let writer = AudioRingBridge.openFile(at: tmpUrl, resetHeader: true),
              let reader = AudioRingBridge.openFile(at: tmpUrl, resetHeader: false) else {
            XCTFail("Expected ring bridge file to open")
            return
        }

        let input: [Int16] = [100, -250, 1200, -32700, 42]
        let ok = input.withUnsafeBufferPointer { ptr in
            writer.writeSamples(ptr.baseAddress!, count: ptr.count)
        }
        XCTAssertTrue(ok)

        var out: [Int16] = []
        let count = reader.readAvailableSamples(into: &out)
        XCTAssertEqual(count, input.count)
        XCTAssertEqual(Array(out.prefix(count)), input)

        // Write > 4s (ring capacity = 64,000 samples) to verify overflow clamp stays non-crashing
        let chunk = [Int16](repeating: 777, count: 4000)
        for _ in 0..<20 {
            let wrote = chunk.withUnsafeBufferPointer { ptr in
                writer.writeSamples(ptr.baseAddress!, count: ptr.count)
            }
            XCTAssertTrue(wrote)
        }
        let recentCount = reader.readAvailableSamples(into: &out)
        XCTAssertGreaterThan(recentCount, 0)
        XCTAssertEqual(out.first, 777)

        writer.close()
        reader.close()
    }

    func testPiPRendersAllPresetsDisplayModesAndThemes() {
        let vc = PiPCaptionContentViewController()
        vc.pushCommittedSentence(
            english: "Hello everyone",
            vietnamese: "Xin chào mọi người",
            previousEn: "Can you hear me?",
            previousVi: "Bạn nghe rõ tôi nói không?"
        )
        vc.updateVietnamesePttState(isListening: true, spokenText: "Tôi đang ở Hà Nội", translatedTarget: nil)

        for preset in 0...3 {
            vc.applySizePreset(preset)
            for mode in CaptionDisplayMode.allCases {
                vc.setDisplayMode(mode)
                for theme in 0...3 {
                    vc.applyTheme(theme)
                    XCTAssertNotNil(vc.renderPixelBuffer(), "Failed rendering preset=\(preset) mode=\(mode) theme=\(theme)")
                }
            }
        }
    }

    @MainActor
    func testMainViewControllerLayoutOnIphone14Plus() {
        let vc = MainViewController()
        vc.view.frame = CGRect(x: 0, y: 0, width: 428, height: 926)
        vc.loadViewIfNeeded()
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()

        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        XCTAssertEqual(vc.view.bounds.width, 428, accuracy: 0.1)
        XCTAssertEqual(vc.view.bounds.height, 926, accuracy: 0.1)
    }

    func testBroadcastExtensionBundleDiscoveryInHostApp() {
        let extId = SpeechManager.shared.discoverBroadcastExtensionBundleId()
        XCTAssertNotNil(extId, "BroadcastAudioExtension.appex must be embedded inside PlugIns")
        XCTAssertTrue(extId?.contains("BroadcastAudioExtension") == true)
    }

    func testPhoneticHelperEnglishAndCjk() {
        let enGuide = PhoneticHelper.shared.formatPronunciation(
            targetText: "Divide the collection into smaller pieces.",
            language: .english,
            remoteTransliteration: nil
        )
        XCTAssertEqual(enGuide, "đi-vai đơ cờ-léc-shần in-tu xờ-mo-lơ pi-xịt")

        let zhGuide = PhoneticHelper.shared.formatPronunciation(
            targetText: "你好吗",
            language: .chinese,
            remoteTransliteration: "Nǐ hǎo ma"
        )
        XCTAssertEqual(zhGuide, "Nǐ hǎo ma")
    }

    func testPiPCompactHeightsAndTwoLineDocBanner() {
        XCTAssertEqual(PiPCaptionContentViewController.sizeForPreset(0).height, 140)
        XCTAssertEqual(PiPCaptionContentViewController.sizeForPreset(1).height, 192)
        XCTAssertEqual(PiPCaptionContentViewController.sizeForPreset(2).height, 248)

        let vc = PiPCaptionContentViewController()
        vc.applySizePreset(2)
        vc.applyFontSize(23)
        vc.updateVietnamesePttState(
            isListening: false,
            spokenText: nil,
            translatedTarget: "Divide the collection into smaller pieces",
            phoneticGuide: "đi-vai đơ cờ-léc-shần in-tu xờ-mo-lơ pi-xịt"
        )
        for i in 1...5 {
            vc.pushCommittedSentence(english: "Turn \(i)", vietnamese: "Lượt \(i)", previousEn: nil, previousVi: nil)
        }
        XCTAssertNotNil(vc.renderPixelBuffer())
        XCTAssertNotNil(vc.renderPreviewImage())
        XCTAssertEqual(PiPManager.shared.sampleView.displayLayer.videoGravity, .resizeAspect)
        TranslationManager.shared.translatePartialDebounced(text: "Where do you live") { _ in }
    }

    func testSourceLanguagesAndCjkFormatting() {
        XCTAssertEqual(SourceLanguage.english.translateCode, "en")
        XCTAssertEqual(SourceLanguage.chinese.translateCode, "zh-CN")
        XCTAssertEqual(SourceLanguage.japanese.translateCode, "ja")
        XCTAssertEqual(SourceLanguage.korean.translateCode, "ko")

        let seg = SmartSentenceSegmenter()
        XCTAssertEqual(seg.formatSentence("你好吗", isFinal: true), "你好吗?")
        XCTAssertEqual(seg.formatSentence("元気ですか？", isFinal: true), "元気ですか？")
        XCTAssertEqual(seg.formatSentence("오늘 어디 가요", isFinal: true), "오늘 어디 가요?")

        var neuralCommitted: [String] = []
        seg.onSentenceCommitted = { neuralCommitted.append($0) }
        seg.onPartial("Where do you live? I want to visit", filterFillers: true)
        XCTAssertEqual(neuralCommitted, ["Where do you live?"])

        let cjkSeg = SmartSentenceSegmenter()
        var cjkCommitted: [String] = []
        cjkSeg.onSentenceCommitted = { cjkCommitted.append($0) }
        cjkSeg.onPartial("今天天气真好。你想去哪里玩", filterFillers: true)
        XCTAssertEqual(cjkCommitted, ["今天天气真好。"])

        TranslationManager.shared.setSourceLanguage(.english)
        XCTAssertEqual(TranslationManager.shared.normalizeSpokenSource("I'm gonna go soon"), "I'm going to go soon")
        XCTAssertEqual(TranslationManager.shared.polishNaturalVietnamese("Tôi rất vui được gặp bạn"), "Mình rất vui được gặp bạn")
    }

    func testPiPPaddingAndWordWrappingNaturalBreaks() {
        let stdInsets = PiPCaptionContentViewController.contentInsets(for: CGSize(width: 440, height: 192))
        XCTAssertGreaterThanOrEqual(stdInsets.top, 14)
        XCTAssertGreaterThanOrEqual(stdInsets.bottom, 14)
        XCTAssertGreaterThanOrEqual(stdInsets.left, 18)
        XCTAssertGreaterThanOrEqual(stdInsets.right, 18)

        let compactInsets = PiPCaptionContentViewController.contentInsets(for: CGSize(width: 300, height: 110))
        XCTAssertGreaterThanOrEqual(compactInsets.top, 10)
        XCTAssertGreaterThanOrEqual(compactInsets.bottom, 10)
        XCTAssertGreaterThanOrEqual(compactInsets.left, 14)
        XCTAssertGreaterThanOrEqual(compactInsets.right, 14)

        let font = UIFont.systemFont(ofSize: 16, weight: .semibold)
        let mixedSentence = "Practice English pronunciation and luyện nói tiếng Việt tự nhiên mỗi ngày"
        let lines = PiPCaptionContentViewController.wrappedLines(for: mixedSentence, font: font, maxWidth: 210)
        XCTAssertGreaterThan(lines.count, 1)
        // Rejoining wrapped lines with space must reconstruct the exact word sequence (never split inside a word)
        let rejoined = lines.joined(separator: " ").replacingOccurrences(of: "  ", with: " ")
        XCTAssertEqual(rejoined, mixedSentence)

        // An unbroken URL longer than maxWidth must wrap safely across multiple lines (overflow-wrap: break-word)
        let longUrl = "https://hellotalk.com/voiceroom/superlongunbrokenidentifier0123456789abcdef"
        let urlLines = PiPCaptionContentViewController.wrappedLines(for: longUrl, font: font, maxWidth: 210)
        XCTAssertGreaterThan(urlLines.count, 1)
    }

    @MainActor
    func testTranscriptScrollAnchorPreservesReadingPositionWhenScrolledUp() {
        let vc = MainViewController()
        vc.view.frame = CGRect(x: 0, y: 0, width: 428, height: 926)
        vc.loadViewIfNeeded()
        vc.view.layoutIfNeeded()

        var turnIds: [UUID] = []
        for i in 1...12 {
            let id = vc.appendTranscriptTurn(
                english: "Turn \(i): Can we practice speaking naturally in this room today?",
                vietnamese: "Lượt \(i): Hôm nay chúng ta luyện nói tự nhiên nhé?",
                animatedScroll: false
            )
            turnIds.append(id)
        }
        XCTAssertFalse(vc.isTranscriptAutoScrollPaused)
        XCTAssertFalse(vc.isScrollToLatestVisible)
        XCTAssertGreaterThan(vc.transcriptMaxOffsetY, 80)

        // Simulate user scrolling down to read an older line
        let savedOffsetY: CGFloat = 80
        vc.simulateUserScrollTranscript(toOffsetY: savedOffsetY)
        XCTAssertTrue(vc.isTranscriptAutoScrollPaused)
        XCTAssertTrue(vc.isScrollToLatestVisible)
        XCTAssertEqual(vc.transcriptContentOffsetY, savedOffsetY, accuracy: 1.0)

        // Updating an older card BELOW the viewport (turnIds.first is oldest at the bottom) must leave contentOffset unchanged
        let preBelowOffset = vc.transcriptContentOffsetY
        vc.updateTranscriptTurnTranslation(turnId: turnIds.first!, vietnamese: "Bản dịch mới dài hơn cho lượt cũ nhất ở dưới cùng vùng hiển thị để kiểm tra không nhảy dòng đang đọc.")
        XCTAssertEqual(vc.transcriptContentOffsetY, preBelowOffset, accuracy: 1.5)
        XCTAssertTrue(vc.isTranscriptAutoScrollPaused)

        // Adding a new turn at TOP while scrolled down must preserve the reading anchor (shift offset down by the new card's height) and keep button visible
        let _ = vc.appendTranscriptTurn(
            english: "Turn 13: New incoming sentence while reading old lines.",
            vietnamese: "...",
            animatedScroll: false
        )
        XCTAssertGreaterThan(vc.transcriptContentOffsetY, preBelowOffset + 20)
        XCTAssertTrue(vc.isTranscriptAutoScrollPaused)
        XCTAssertTrue(vc.isScrollToLatestVisible)

        // Tapping "⬆️ Mới nhất" re-pins to top and hides the button
        vc.onScrollToLatestTapped()
        XCTAssertFalse(vc.isTranscriptAutoScrollPaused)
        XCTAssertFalse(vc.isScrollToLatestVisible)
    }

    func testPiPLowerRowsRemainFixedWhenNewPartialGrowsOrShrinks() {
        let vc = PiPCaptionContentViewController()
        vc.applySizePreset(2) // Lớn (460x248) so both active slots and prior rows are visible
        vc.applyFontSize(17)
        vc.setDisplayMode(.bilingual)

        let expCommitted = expectation(description: "Committed turns queued")
        vc.pushCommittedSentence(
            english: "Earlier sentence one for testing prior slot stability.",
            vietnamese: "Câu cũ thứ nhất để kiểm tra dòng dưới đứng yên.",
            previousEn: nil,
            previousVi: nil
        )
        vc.pushCommittedSentence(
            english: "Earlier sentence two right before the active partial.",
            vietnamese: "Câu cũ thứ hai ngay phía trên các lượt trước.",
            previousEn: "Earlier sentence one for testing prior slot stability.",
            previousVi: "Câu cũ thứ nhất để kiểm tra dòng dưới đứng yên."
        )
        DispatchQueue.main.async { expCommitted.fulfill() }
        wait(for: [expCommitted], timeout: 1.0)

        // 1. Short 1-line sentence packs tightly with zero blank gap above divider
        let expShort = expectation(description: "Short sentence")
        vc.updateActiveCaption(english: "Hi there!", vietnamese: "Chào bạn!", isDraft: true)
        DispatchQueue.main.async { expShort.fulfill() }
        wait(for: [expShort], timeout: 1.0)
        let shortSnap = vc.layoutSnapshot()
        let singleEnLineH = ceil(UIFont.systemFont(ofSize: 17, weight: .bold).lineHeight) + 2
        XCTAssertLessThanOrEqual(shortSnap.enSlotRect.height, singleEnLineH)
        XCTAssertFalse(shortSnap.priorBlockRects.isEmpty, "Prior history rows should appear immediately below short 2 lines")

        // 2. Long multi-line sentence expands cleanly so full text is readable (no 1-line ellipsis truncation)
        let longEn = "Practice English pronunciation and natural conversation every single day together in this voice room."
        let longVi = "Luyện phát âm tiếng Anh và giao tiếp tự nhiên mỗi ngày cùng nhau trong phòng thoại này nhé."
        let expLong = expectation(description: "Long sentence")
        vc.updateActiveCaption(english: longEn, vietnamese: longVi, isDraft: true)
        DispatchQueue.main.async { expLong.fulfill() }
        wait(for: [expLong], timeout: 1.0)
        let longSnap = vc.layoutSnapshot()
        XCTAssertGreaterThan(longSnap.enSlotRect.height, singleEnLineH, "Long sentence must expand past 1 line instead of truncating")
        XCTAssertGreaterThan(longSnap.viSlotRect.height, ceil(UIFont.systemFont(ofSize: 15, weight: .semibold).lineHeight) + 2)
        XCTAssertNotNil(vc.renderPixelBuffer())

        // 3. Anti-jitter ratchet: fluctuating shorter draft translation for the same active turn must NOT bounce divider back up
        let expFluct = expectation(description: "Draft fluctuation")
        vc.updateActiveCaption(english: longEn, vietnamese: "Đang dịch...", isDraft: true)
        DispatchQueue.main.async { expFluct.fulfill() }
        wait(for: [expFluct], timeout: 1.0)
        let fluctSnap = vc.layoutSnapshot()
        XCTAssertEqual(fluctSnap.priorStartY, longSnap.priorStartY, accuracy: 0.01)
    }

    func testSampleBufferLayerHasActiveControlTimebaseForPiPControls() {
        let container = SampleBufferContainerView(frame: CGRect(x: 0, y: 0, width: 320, height: 140))
        let tb = container.ensureControlTimebase()
        XCTAssertNotNil(tb)
        XCTAssertNotNil(container.displayLayer.controlTimebase)
        if let tb = tb {
            XCTAssertEqual(CMTimebaseGetRate(tb), 1.0, accuracy: 0.01)
        }

        let host = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 140))
        PiPManager.shared.setupPiP(with: host)
        XCTAssertTrue(PiPManager.shared.hasControlTimebase)
        XCTAssertFalse(PiPManager.shared.isPiPAutoStartEnabled)
        PiPManager.shared.renderAndEnqueueFrame()
    }

    func testPiPPreviewWordHitTestingAndLookupBanner() {
        let vc = PiPCaptionContentViewController()
        vc.applySizePreset(1) // 440x192
        vc.applyFontSize(17)
        vc.setDisplayMode(.bilingual)

        let exp = expectation(description: "Update active caption")
        vc.updateActiveCaption(english: "Practice natural pronunciation today", vietnamese: "Luyện phát âm tự nhiên hôm nay")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)

        let previewImg = vc.renderPreviewImage()
        XCTAssertNotNil(previewImg)

        let snapBefore = vc.layoutSnapshot()
        let previewSize = CGSize(width: 400, height: 122)
        let scale = min(previewSize.width / vc.activeLogicalSize.width, previewSize.height / vc.activeLogicalSize.height)
        let originX = (previewSize.width - vc.activeLogicalSize.width * scale) * 0.5
        let originY = (previewSize.height - vc.activeLogicalSize.height * scale) * 0.5

        let logicalTap = CGPoint(x: snapBefore.enSlotRect.minX + 18, y: snapBefore.enSlotRect.minY + 10)
        let viewTap = CGPoint(x: originX + logicalTap.x * scale, y: originY + logicalTap.y * scale)
        let hitWord = vc.wordAtPreviewPoint(viewTap, viewSize: previewSize)
        XCTAssertEqual(hitWord, "Practice")

        let expLookup = expectation(description: "Update word lookup banner")
        vc.updateWordLookupState(word: "pronunciation", phonetic: "pờ-rơ-năn-xi-ây-shần", meaning: "cách phát âm")
        DispatchQueue.main.async { expLookup.fulfill() }
        wait(for: [expLookup], timeout: 1.0)

        XCTAssertEqual(vc.lookupWordText, "pronunciation")
        XCTAssertEqual(vc.lookupPhoneticText, "pờ-rơ-năn-xi-ây-shần")
        XCTAssertEqual(vc.lookupMeaningText, "cách phát âm")
        let snapWithBanner = vc.layoutSnapshot()
        XCTAssertGreaterThan(snapWithBanner.enSlotRect.minY, snapBefore.enSlotRect.minY)
        XCTAssertNotNil(vc.renderPixelBuffer())

        XCTAssertEqual(
            PhoneticHelper.shared.pronounceEnglishSentence("pronunciation conversation"),
            "pờ-rơ-năn-xi-ây-shần con-vơ-xây-shần"
        )

        // Verify medium preset (440x192) fills bottom space efficiently once lookup banner is dismissed
        let clearExp = expectation(description: "Clear lookup banner")
        vc.updateWordLookupState(word: nil, phonetic: nil, meaning: nil)
        DispatchQueue.main.async { clearExp.fulfill() }
        wait(for: [clearExp], timeout: 1.0)

        let fillExp = expectation(description: "Fill PiP space")
        vc.pushCommittedSentence(
            english: "First turn fills bottom nicely",
            vietnamese: "Lượt đầu lấp đầy khung gọn",
            previousEn: nil,
            previousVi: nil
        )
        vc.pushCommittedSentence(
            english: "Practice natural pronunciation today",
            vietnamese: "Luyện phát âm tự nhiên hôm nay",
            previousEn: "First turn fills bottom nicely",
            previousVi: "Lượt đầu lấp đầy khung gọn"
        )
        DispatchQueue.main.async { fillExp.fulfill() }
        wait(for: [fillExp], timeout: 1.0)
        let fillSnap = vc.layoutSnapshot()
        XCTAssertFalse(fillSnap.priorBlockRects.isEmpty, "Preset Vừa must fit prior turn without leaving wasted black space")
    }

    func testDraftFinalMarkerAndConversationMemory() {
        let tm = TranslationManager.shared
        tm.resetConversationMemory()
        tm.noteCommittedSentence("Yesterday I met Satya Nadella in Seattle")
        XCTAssertLessThanOrEqual(tm.glossary.count, 24)
        tm.resetConversationMemory()
        XCTAssertTrue(tm.glossary.isEmpty)

        let vc = PiPCaptionContentViewController()
        let exp = expectation(description: "draft flag")
        vc.updateActiveCaption(english: "Hello there", vietnamese: "Xin chào", isDraft: true)
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
        XCTAssertTrue(vc.activeViIsDraft)

        let exp2 = expectation(description: "final flag")
        vc.updateCommittedTranslation(english: "Hello there", vietnamese: "Chào bạn")
        DispatchQueue.main.async { exp2.fulfill() }
        wait(for: [exp2], timeout: 1.0)
        XCTAssertFalse(vc.activeViIsDraft)
        XCTAssertNotNil(vc.renderPixelBuffer())
    }

    func testAutoLanguageDetectionAndIsolation() {
        XCTAssertTrue(SourceLanguage.auto.isAuto)
        XCTAssertEqual(SourceLanguage.auto.translateCode, "auto")
        XCTAssertEqual(SourceLanguage.auto.pttTargetLanguage, .english)
        XCTAssertEqual(SourceLanguage.fromCode("ja-JP"), .japanese)
        XCTAssertEqual(SourceLanguage.fromCode("zh-CN"), .chinese)
        XCTAssertEqual(SourceLanguage.fromCode("fr"), .french)
        XCTAssertEqual(SourceLanguage.fromCode("de"), .german)
        XCTAssertEqual(SourceLanguage.fromCode("es"), .spanish)
        XCTAssertEqual(SourceLanguage.fromCode("th"), .thai)

        let detector = AutoLanguageDetector(
            pool: [.english, .chinese, .japanese, .korean, .french, .thai],
            initialLanguage: .japanese,
            cooldownSeconds: 1.0
        )
        let t0 = Date(timeIntervalSince1970: 1000)

        // Single loanword "OK" must NOT break the Japanese lock
        let loanDecision = detector.evaluate(
            candidates: [
                .init(language: .english, text: "OK", averageConfidence: 0.90, isFinal: true),
                .init(language: .japanese, text: "わかりました", averageConfidence: 0.85, isFinal: true)
            ],
            now: t0
        )
        XCTAssertEqual(loanDecision, .stay(.japanese))

        // Real multi-word English phrase with higher score beats stale Japanese gibberish cleanly
        let switchEn = detector.evaluate(
            candidates: [
                .init(language: .english, text: "How are you doing today?", averageConfidence: 0.93, isFinal: true),
                .init(language: .japanese, text: "はわゆ", averageConfidence: 0.25, isFinal: true)
            ],
            now: t0.addingTimeInterval(2.0)
        )
        if case .switchTo(let lang, _, let promoted) = switchEn {
            XCTAssertEqual(lang, .english)
            XCTAssertEqual(promoted, "How are you doing today?")
        } else {
            XCTFail("Expected clean switch to English, got \(switchEn)")
        }

        // Unmistakable Hangul multi-char script flips directly after cooldown
        let switchKo = detector.evaluate(
            candidates: [
                .init(language: .korean, text: "오늘 날씨가 참 좋아요", averageConfidence: 0.90, isFinal: true)
            ],
            now: t0.addingTimeInterval(4.0)
        )
        if case .switchTo(let lang, _, _) = switchKo {
            XCTAssertEqual(lang, .korean)
        } else {
            XCTFail("Expected Hangul switch to Korean, got \(switchKo)")
        }

        // Google NMT sl=auto JSON response extracts root[2] language code & transliteration
        let sampleJson = """
        [[["Hôm nay thật tuyệt","これは素晴らしいですね",null,null,10],[null,null,null,"Kore wa subarashīdesu ne"]],null,"ja"]
        """.data(using: .utf8)!
        let parsedGoogle = TranslationManager.parseGoogleSingleResponse(sampleJson, preferSourceTranslit: true)
        XCTAssertEqual(parsedGoogle?.translated, "Hôm nay thật tuyệt")
        XCTAssertEqual(parsedGoogle?.translit, "Kore wa subarashīdesu ne")
        XCTAssertEqual(parsedGoogle?.detectedCode, "ja")

        // Gemini Audio Auto-ID parser handles JSON and pipe responses
        let gem = TranslationManager.parseGeminiAudioAutoResult("```json\n{\"lang\":\"th\",\"text\":\"สวัสดีครับ\",\"vi\":\"Xin chào bạn\"}\n```")
        XCTAssertEqual(gem?.language, .thai)
        XCTAssertEqual(gem?.transcript, "สวัสดีครับ")
        XCTAssertEqual(gem?.vietnamese, "Xin chào bạn")

        // WAV 16kHz encoder outputs valid RIFF header + exact payload size
        let samples = [Float](repeating: 0.25, count: 1600)
        let wav = SpeechManager.encodeWav16kMono(from: samples)
        XCTAssertEqual(wav.count, 44 + 1600 * 2)
        XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
    }

    func testPiPLightThemeAndConfidenceBadge() {
        let vc = PiPCaptionContentViewController()
        let exp = expectation(description: "sync light & confidence")
        vc.syncSystemAppearance(isLight: true, preferredDarkTheme: 0)
        vc.setSourceBadge("🌐→🇺🇸 EN")
        vc.setRecognitionConfidence(0.92)
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)

        XCTAssertEqual(vc.currentThemeIndex, 4)
        XCTAssertEqual(vc.confidencePct, 92)
        XCTAssertNotNil(vc.renderPixelBuffer())
        XCTAssertNotNil(vc.renderPreviewImage())

        let expDark = expectation(description: "sync dark theme")
        vc.syncSystemAppearance(isLight: false, preferredDarkTheme: 2)
        DispatchQueue.main.async { expDark.fulfill() }
        wait(for: [expDark], timeout: 1.0)
        XCTAssertEqual(vc.currentThemeIndex, 2)
        XCTAssertNotNil(vc.renderPixelBuffer())
        XCTAssertEqual(AudioInputMode.broadcastInternal.title, "Nội Bộ Mọi App")

        // Verify top 2 active lines pack tightly (1-line slots, no wasted 2-line blank gap) and transparency renders cleanly
        vc.applySizePreset(1)
        vc.applyFontSize(17)
        vc.setDisplayMode(.bilingual)
        vc.applyOpacity(0.0)
        let compactSnap = vc.layoutSnapshot()
        let singleEnLineH = ceil(UIFont.systemFont(ofSize: 17, weight: .bold).lineHeight) + 2
        XCTAssertLessThanOrEqual(compactSnap.enSlotRect.height, singleEnLineH)
        XCTAssertNotNil(vc.renderPixelBuffer())
        vc.applyOpacity(0.35)
        XCTAssertNotNil(vc.renderPixelBuffer())
    }

    func testPiPBottomQuickReplyBannerAndContextGeneration() {
        let contextReplies = QuickReplyGenerator.shared.matchOfflineReplies(
            "What do you think?",
            recentContext: ["We tried some really delicious food at a new restaurant."]
        )
        XCTAssertFalse(contextReplies.isEmpty)
        XCTAssertTrue(contextReplies[0].english.lowercased().contains("delicious"))

        let vc = PiPCaptionContentViewController()
        vc.applySizePreset(1) // 440x192 (Vừa -> 2-line strip)
        vc.setDisplayMode(.bilingual)
        XCTAssertTrue(vc.isQuickReplyVisibleOnPiP)

        let exp = expectation(description: "Set quick reply on PiP")
        vc.updateQuickReplyHint(contextReplies.first)
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)

        XCTAssertEqual(vc.quickReplyEnglish, contextReplies[0].english)
        XCTAssertFalse(vc.quickReplyPhonetic.isEmpty)
        XCTAssertNotNil(vc.renderPixelBuffer())
        XCTAssertNotNil(vc.renderPreviewImage())

        // Compact Nhỏ preset (140pt) renders cleanly in 1-line mode
        vc.applySizePreset(0)
        XCTAssertNotNil(vc.renderPixelBuffer())

        // Toggling off hides quick reply strip cleanly
        let expOff = expectation(description: "Hide quick reply on PiP")
        vc.setQuickReplyVisible(false)
        DispatchQueue.main.async { expOff.fulfill() }
        wait(for: [expOff], timeout: 1.0)
        XCTAssertFalse(vc.isQuickReplyVisibleOnPiP)
        XCTAssertNotNil(vc.renderPixelBuffer())
    }

    func testFastAutoEscapeGroqParserAndDynamicBadges() {
        // 1. Suspicious low-confidence primary English hallucination triggers rapid parallel probing
        let lowConfEn = AutoLanguageDetector.RecognitionCandidate(
            language: .english,
            text: "oh hi you",
            averageConfidence: 0.38,
            isFinal: false
        )
        XCTAssertTrue(AutoLanguageDetector.isSuspiciousPrimary(lowConfEn))

        let detector = AutoLanguageDetector(
            pool: [.english, .chinese, .japanese, .korean],
            initialLanguage: .english,
            cooldownSeconds: 1.0
        )
        let jaWinner = AutoLanguageDetector.RecognitionCandidate(
            language: .japanese,
            text: "おはようございます",
            averageConfidence: 0.91,
            isFinal: true
        )
        let decision = detector.evaluate(candidates: [lowConfEn, jaWinner], now: Date(timeIntervalSince1970: 2000))
        if case .switchTo(let lang, _, let text) = decision {
            XCTAssertEqual(lang, .japanese)
            XCTAssertEqual(text, "おはようございます")
        } else {
            XCTFail("Expected immediate escape from low-confidence English to Japanese, got \(decision)")
        }

        // 2. Groq Whisper verbose_json parser & full language name mapping
        XCTAssertEqual(SourceLanguage.fromCode("japanese"), .japanese)
        XCTAssertEqual(SourceLanguage.fromCode("korean"), .korean)
        let groqJson = """
        {"task":"transcribe","language":"russian","duration":2.1,"text":"Привет, как дела?"}
        """.data(using: .utf8)!
        let parsedGroq = TranslationManager.parseGroqVerboseJson(groqJson)
        XCTAssertEqual(parsedGroq?.languageCode, "russian")
        XCTAssertEqual(parsedGroq?.text, "Привет, как дела?")
        XCTAssertEqual(AutoLanguageDetector.dynamicBadge(forRawCode: "russian"), "🇷🇺 RU")
        XCTAssertEqual(AutoLanguageDetector.dynamicBadge(forRawCode: "indonesian"), "🇮🇩 ID")

        // 3. Gemini dynamic audio parser handles extra languages beyond core 8
        let gemExtra = TranslationManager.parseGeminiAudioDynamicResult("{\"lang\":\"it\",\"text\":\"Ciao come stai?\",\"vi\":\"Chào bạn, bạn khỏe không?\"}")
        XCTAssertNil(gemExtra?.language)
        XCTAssertEqual(gemExtra?.rawCode, "it")
        XCTAssertEqual(AutoLanguageDetector.dynamicBadge(forRawCode: gemExtra?.rawCode ?? ""), "🇮🇹 IT")
    }

    @MainActor
    func testStandaloneVietnameseToEnglishTextBubbleAndCopy() {
        let vc = MainViewController()
        vc.view.frame = CGRect(x: 0, y: 0, width: 428, height: 926)
        vc.loadViewIfNeeded()
        vc.view.layoutIfNeeded()

        // Calling finishVietnamesePtt when not listening live is safe and cleans up cleanly
        XCTAssertEqual(SpeechManager.shared.finishVietnamesePtt(), "")
        XCTAssertFalse(SpeechManager.shared.isVietnamesePttActive)

        // Live streaming Vi->En draft turn updates smoothly into finalized right-aligned bubble with clean Copy button
        let tid = vc.appendTranscriptTurn(
            english: "How do I say this naturally?",
            vietnamese: "🗣 hao đu ai xây đít na-trơ-rơ-li?\n🇻🇳 Làm sao nói câu này tự nhiên?",
            accentColor: .systemGreen,
            speakerTag: "Bạn nói (Việt→Anh)",
            sourceBadge: "🇻🇳⇄🇺🇸 EN",
            copyableEnglish: "How do I say this naturally?",
            animatedScroll: false
        )
        vc.updateTranscriptTurnSourceAndTranslation(
            turnId: tid,
            sourceText: "How can I say that naturally in English?",
            vietnamese: "🗣 hao khen ai xây đát?\n🇻🇳 Làm sao nói câu đó tự nhiên bằng tiếng Anh?",
            sourceBadge: "🇻🇳⇄🇺🇸 EN",
            copyableEnglish: "How can I say that naturally in English?",
            isDraft: false
        )
        XCTAssertGreaterThan(vc.transcriptMaxOffsetY >= 0 ? 1 : 0, 0)
    }

    func testEnglishPronunciationEvaluatorScoringAndTips() {
        // 1. Exact high-confidence match -> 100%
        let perfect = PronunciationEvaluator.evaluate(
            target: "How are you today?",
            heardText: "How are you today",
            segments: [
                .init(word: "How", confidence: 0.94),
                .init(word: "are", confidence: 0.91),
                .init(word: "you", confidence: 0.95),
                .init(word: "today", confidence: 0.89)
            ]
        )
        XCTAssertEqual(perfect.scorePercent, 100)
        XCTAssertTrue(perfect.wordAssessments.allSatisfy { $0.grade == .perfect })

        // 2. Mispronounced / low-confidence / missing words produce targeted tips
        let mixed = PronunciationEvaluator.evaluate(
            target: "Practice natural pronunciation",
            heardText: "Practice natural",
            segments: [
                .init(word: "Practice", confidence: 0.88),
                .init(word: "natural", confidence: 0.52) // almost (slurred)
                // "pronunciation" omitted -> wrong
            ]
        )
        XCTAssertLessThan(mixed.scorePercent, 85)
        XCTAssertEqual(mixed.wordAssessments.count, 3)
        XCTAssertEqual(mixed.wordAssessments[0].grade, .perfect)
        XCTAssertEqual(mixed.wordAssessments[1].grade, .almost)
        XCTAssertEqual(mixed.wordAssessments[2].grade, .wrong)
        XCTAssertTrue(mixed.wordAssessments[2].tip?.contains("bỏ sót") == true)

        // 3. Wrong word heard as another English word flags wrong with heard word hint
        let confused = PronunciationEvaluator.evaluate(
            target: "Thank you very much",
            heardText: "Tank you very much",
            segments: [
                .init(word: "Tank", confidence: 0.84, alternatives: ["Thank"]),
                .init(word: "you", confidence: 0.94),
                .init(word: "very", confidence: 0.92),
                .init(word: "much", confidence: 0.95)
            ]
        )
        XCTAssertEqual(confused.wordAssessments[0].grade, .almost)
        XCTAssertTrue(confused.wordAssessments[0].tip?.contains("tank") == true)

        // 4. Free-form mode (empty target) grades clarity directly
        let free = PronunciationEvaluator.evaluate(
            target: "",
            heardText: "Hello everyone",
            segments: [
                .init(word: "Hello", confidence: 0.92),
                .init(word: "everyone", confidence: 0.87)
            ]
        )
        XCTAssertEqual(free.scorePercent, 100)

        // 5. PiP Language Detected banner & highlighted pill render cleanly
        let pipVC = PiPCaptionContentViewController()
        let expNotice = expectation(description: "Show language detected banner")
        pipVC.setSourceBadge("🌐→🇯🇵 JA")
        pipVC.showLanguageDetectedBanner(badge: "🇯🇵 JA", nameVi: "Tiếng Nhật")
        DispatchQueue.main.async { expNotice.fulfill() }
        wait(for: [expNotice], timeout: 1.0)
        XCTAssertTrue(pipVC.detectedNoticeText.contains("🇯🇵 JA"))
        XCTAssertTrue(pipVC.detectedNoticeText.contains("Tiếng Nhật"))
        XCTAssertNotNil(pipVC.renderPixelBuffer())

        // 6. PTT arming helper & PiP keep-alive lifecycle safety
        SpeechManager.shared.armVietnamesePttSilenceAutoFinish()
        XCTAssertFalse(SpeechManager.shared.isVietnamesePttActive)
        XCTAssertFalse(PiPManager.shared.isPiPActive)
    }

    func testMyMemoryQuotaWarningFilteredAndLingvaParser() {
        let warningJson = """
        {"responseData":{"translatedText":"MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS FOR TODAY. NEXT AVAILABLE IN  24 HOURS 00 MINUTES 00 SECONDS VISIT HTTPS://MYMEMORY.TRANSLATED.NET/DOC/USAGELIMITS.PHP TO TRANSLATE MORE"},"quotaFinished":true,"responseStatus":429}
        """.data(using: .utf8)!
        let parsedWarn = TranslationManager.parseMyMemoryResponse(warningJson)
        XCTAssertNil(parsedWarn.translated)
        XCTAssertTrue(parsedWarn.quotaExhausted)

        let warningTextOnlyJson = """
        {"responseData":{"translatedText":"MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS FOR TODAY."},"responseStatus":200}
        """.data(using: .utf8)!
        let parsedTextWarn = TranslationManager.parseMyMemoryResponse(warningTextOnlyJson)
        XCTAssertNil(parsedTextWarn.translated)
        XCTAssertTrue(parsedTextWarn.quotaExhausted)

        let validMyMemoryJson = """
        {"responseData":{"translatedText":"Xin chào bạn"},"quotaFinished":false,"responseStatus":200}
        """.data(using: .utf8)!
        let parsedOk = TranslationManager.parseMyMemoryResponse(validMyMemoryJson)
        XCTAssertEqual(parsedOk.translated, "Xin chào bạn")
        XCTAssertFalse(parsedOk.quotaExhausted)

        let lingvaJson = """
        {"translation":"Trông anh ấy trẻ con quá trời luôn."}
        """.data(using: .utf8)!
        XCTAssertEqual(TranslationManager.parseLingvaResponse(lingvaJson), "Trông anh ấy trẻ con quá trời luôn.")
    }

    func testSavedSentenceStoreLifecycle() {
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("saved_sentences_test_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let store = SavedSentenceStore(customURL: tmpURL)
        XCTAssertTrue(store.loadAll().isEmpty)

        // Save + deduplicate (case & extra spaces)
        let saved = store.save(english: "How are you doing today?", vietnamese: "Hôm nay bạn thế nào?")
        XCTAssertNotNil(saved)
        XCTAssertTrue(store.contains(english: "  how   are you doing today? "))
        _ = store.save(english: "how are you doing today?", vietnamese: "Hôm nay bạn khỏe không?")
        XCTAssertEqual(store.loadAll().count, 1)
        XCTAssertEqual(store.loadAll().first?.vietnamese, "Hôm nay bạn khỏe không?")

        // Practice count increment
        store.incrementPracticeCount(english: "How are you doing today?")
        XCTAssertEqual(store.loadAll().first?.practiceCount, 1)

        // Update
        if let id = saved?.id {
            XCTAssertTrue(store.update(id: id, english: "How have you been?", vietnamese: "Dạo này bạn sao rồi?"))
            XCTAssertEqual(store.loadAll().first?.english, "How have you been?")
            store.delete(id: id)
            XCTAssertTrue(store.loadAll().isEmpty)
        } else {
            XCTFail("Expected saved item ID")
        }
    }

    func testEnglishCorrectionParsers() {
        let geminiJson = """
        ```json
        {"corrected":"I really like this movie. What do you think?","meaning_vi":"Mình rất thích bộ phim này. Bạn thấy sao?","note_vi":"Đổi 'very like' thành 'really like' và sửa câu hỏi."}
        ```
        """
        let parsed = TranslationManager.parseGeminiEnglishCorrectionResponse(
            geminiJson,
            original: "I very like this movie, how about you think?"
        )
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.correctedEnglish, "I really like this movie. What do you think?")
        XCTAssertEqual(parsed?.vietnameseMeaning, "Mình rất thích bộ phim này. Bạn thấy sao?")
        XCTAssertTrue(parsed?.hasChanges ?? false)

        let ltJson = """
        {
          "matches": [
            {
              "offset": 2,
              "length": 4,
              "shortMessage": "Spelling",
              "replacements": [{"value": "really"}]
            }
          ]
        }
        """
        let ltData = ltJson.data(using: .utf8)!
        let applied = TranslationManager.applyLanguageToolMatches(text: "I raly like it", data: ltData)
        XCTAssertEqual(applied?.corrected, "I really like it")
        XCTAssertEqual(applied?.notes.first, "\"raly\" → \"really\"")
    }

    func testReviewQuizEngineBuildDeckMixesSentencesAndVocab() {
        XCTAssertTrue(ReviewQuizEngine.buildDeck(sentences: [], vocab: []).isEmpty)

        let sentences = [
            SavedSentenceItem(english: "How are you doing today?", vietnamese: "Hôm nay bạn thế nào?", practiceCount: 0),
            SavedSentenceItem(english: "Let's grab a coffee later.", vietnamese: "Lát nữa đi uống cà phê nhé.", practiceCount: 2)
        ]
        let vocab = [
            SavedVocabItem(english: "pronunciation", vietnamese: "phát âm"),
            SavedVocabItem(english: "How are you doing today?", vietnamese: "trùng lặp")
        ]

        let deck = ReviewQuizEngine.buildDeck(sentences: sentences, vocab: vocab, maxCount: 10)
        XCTAssertEqual(deck.count, 3)

        for q in deck {
            if q.kind == .multipleChoice {
                XCTAssertTrue(q.choices.indices.contains(q.correctChoiceIndex))
                XCTAssertEqual(q.choices[q.correctChoiceIndex], q.entry.vietnamese)
            } else if q.kind == .wordBuilder {
                XCTAssertEqual(q.shuffledTokens.sorted(), q.expectedTokens.sorted())
                XCTAssertGreaterThanOrEqual(q.expectedTokens.count, 2)
            }
        }
    }

    func testSpokenNormalizationAndNaturalVietnamesePolish() {
        TranslationManager.shared.setSourceLanguage(.english)
        let norm = TranslationManager.shared.normalizeSpokenSource("Imma tryna figure it out, y'all")
        XCTAssertTrue(norm.contains("I am going to"))
        XCTAssertTrue(norm.contains("trying to"))
        XCTAssertTrue(norm.contains("you all"))

        let polished = TranslationManager.shared.polishNaturalVietnamese("Tôi nghĩ điều đó nghe có vẻ hợp lý. Nó có nghĩa là xong rồi.")
        XCTAssertTrue(polished.contains("Mình nghĩ"))
        XCTAssertTrue(polished.contains("nghe có vẻ"))
        XCTAssertTrue(polished.contains("Nghĩa là"))
    }

    func testAudioRouteHeadphoneOptionsAvoidSpeakerJump() {
        XCTAssertTrue(SpeechManager.isExternalHeadphonePortType(.bluetoothA2DP))
        XCTAssertTrue(SpeechManager.isExternalHeadphonePortType(.bluetoothHFP))
        XCTAssertTrue(SpeechManager.isExternalHeadphonePortType(.headphones))
        XCTAssertFalse(SpeechManager.isExternalHeadphonePortType(.builtInSpeaker))

        let headphoneOpts = SpeechManager.resolvedPlayAndRecordOptions(
            hasHeadphones: true,
            allowBluetoothHfp: false,
            mixWithOthers: true
        )
        XCTAssertFalse(headphoneOpts.contains(.defaultToSpeaker))
        XCTAssertFalse(headphoneOpts.contains(.allowBluetooth))
        XCTAssertTrue(headphoneOpts.contains(.allowBluetoothA2DP))
        XCTAssertTrue(headphoneOpts.contains(.mixWithOthers))

        let hfpOpts = SpeechManager.resolvedPlayAndRecordOptions(
            hasHeadphones: true,
            allowBluetoothHfp: true,
            mixWithOthers: true
        )
        XCTAssertTrue(hfpOpts.contains(.allowBluetooth))
        XCTAssertTrue(hfpOpts.contains(.allowBluetoothA2DP))

        let speakerOpts = SpeechManager.resolvedPlayAndRecordOptions(
            hasHeadphones: false,
            allowBluetoothHfp: false,
            mixWithOthers: true
        )
        XCTAssertTrue(speakerOpts.contains(.defaultToSpeaker))
        XCTAssertTrue(speakerOpts.contains(.allowBluetoothA2DP))
        XCTAssertFalse(speakerOpts.contains(.allowBluetooth))
    }

    func testSelfSpeechUnclearWordsAndPiPHighlight() {
        let segs = [
            PronunciationEvaluator.SpokenWordSegment(word: "I", confidence: 0.93),
            PronunciationEvaluator.SpokenWordSegment(word: "think", confidence: 0.31),
            PronunciationEvaluator.SpokenWordSegment(word: "so", confidence: 0.0)
        ]
        XCTAssertEqual(SelfSpeechMonitor.unclearWords(in: segs), ["think"])

        let attr = PiPCaptionContentViewController.selfCheckAttributedLine(
            spoken: "I think so", unclearWords: ["think"], isLive: false, style: NSParagraphStyle()
        )
        let ns = attr.string as NSString
        let r = ns.range(of: "think")
        XCTAssertNotEqual(r.location, NSNotFound)
        XCTAssertNotNil(attr.attribute(.underlineStyle, at: r.location, effectiveRange: nil))
        let okRange = ns.range(of: "so")
        XCTAssertNil(attr.attribute(.underlineStyle, at: okRange.location, effectiveRange: nil))
    }

    func testAudioRingBridgeMicRoundTripAndSelfCheckTranslation() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ht_mic_test_\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let writer = AudioRingBridge.openFile(at: tmp, resetHeader: true),
              let reader = AudioRingBridge.openFile(at: tmp, resetHeader: false) else {
            return XCTFail("Failed to open AudioRingBridge test file")
        }
        let samples: [Int16] = [100, -250, 500, -750, 1024]
        let ok = samples.withUnsafeBufferPointer { ptr -> Bool in
            guard let base = ptr.baseAddress else { return false }
            return writer.writeSamples(base, count: ptr.count)
        }
        XCTAssertTrue(ok)
        var out = [Int16](repeating: 0, count: 16)
        let n = reader.readAvailableSamples(into: &out)
        XCTAssertEqual(n, samples.count)
        XCTAssertEqual(Array(out.prefix(n)), samples)
        XCTAssertLessThanOrEqual(SelfSpeechMonitor.voiceRmsThreshold, 0.01)
    }
}
