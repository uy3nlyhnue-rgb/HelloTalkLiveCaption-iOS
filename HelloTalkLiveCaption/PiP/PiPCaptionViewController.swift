import UIKit
import AVKit
import CoreMedia
import CoreVideo
import NaturalLanguage

enum CaptionDisplayMode: Int, CaseIterable {
    case bilingual = 0
    case vietnameseOnly = 1
    case originalOnly = 2

    var title: String {
        switch self {
        case .bilingual: return "Song ngữ"
        case .vietnameseOnly: return "Chỉ Việt"
        case .originalOnly: return "Chỉ gốc"
        }
    }
}

/// Layer-backed view hosting AVSampleBufferDisplayLayer for reliable background-safe iOS PiP
/// (proven active over HelloTalk on Free Apple ID without CallKit/VoIP entitlements).
final class SampleBufferContainerView: UIView {
    override class var layerClass: AnyClass {
        return AVSampleBufferDisplayLayer.self
    }

    var displayLayer: AVSampleBufferDisplayLayer {
        return layer as! AVSampleBufferDisplayLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayer()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureLayer()
    }

    private func configureLayer() {
        backgroundColor = .clear
        isOpaque = false
        displayLayer.backgroundColor = UIColor.clear.cgColor
        displayLayer.isOpaque = false
        ensureControlTimebase()
    }

    @discardableResult
    func ensureControlTimebase() -> CMTimebase? {
        if let existing = displayLayer.controlTimebase {
            return existing
        }
        var timebase: CMTimebase?
        let status = CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(),
            timebaseOut: &timebase
        )
        guard status == noErr, let tb = timebase else { return nil }
        CMTimebaseSetTime(tb, time: .zero)
        CMTimebaseSetRate(tb, rate: 1.0)
        displayLayer.controlTimebase = tb
        return tb
    }
}

/// Renders HelloTalk Voice Room "CC" Live Caption cards into 2x Retina BGRA pixel buffers
/// with compact heights, bottom-up packing, and zero YouTube-style footer bar.
final class PiPCaptionContentViewController: UIViewController {

    struct PiPCaptionLayoutSnapshot {
        let enSlotRect: CGRect
        let viSlotRect: CGRect
        let dividerY: CGFloat
        let priorStartY: CGFloat
        let priorBlockRects: [CGRect]
    }

    private struct CaptionEntry {
        let orig: String
        var vi: String
    }

    private struct DrawnTextHitTarget {
        let text: String
        let rect: CGRect
        let font: UIFont
        let paragraphStyle: NSParagraphStyle
    }

    private(set) var routeBadgeText = "🎧 Sẵn sàng"
    private(set) var sourceBadgeText = "🇺🇸 EN"
    private(set) var confidencePct: Int?
    private var committedHistory: [CaptionEntry] = []
    private(set) var activeEnText = "Live Caption • Mọi App"
    private(set) var activeViText = "Sẵn sàng nghe & dịch tiếng Việt..."
    private(set) var activeViIsDraft = false
    private(set) var quickReplyText = ""
    private(set) var quickReplyEnglish = ""
    private(set) var quickReplyPhonetic = ""
    private(set) var quickReplyVietnamese = ""
    private(set) var isQuickReplyVisibleOnPiP = true
    private(set) var pttStatusText = ""
    private(set) var pttPhoneticText = ""
    private(set) var isPttActiveBanner = false
    private(set) var broadcastAlertText = ""
    private(set) var lookupWordText = ""
    private(set) var lookupPhoneticText = ""
    private(set) var lookupMeaningText = ""
    private(set) var detectedNoticeText = ""
    private(set) var selfCheckSpoken = ""
    private(set) var selfCheckUnclear: [String] = []
    private(set) var selfCheckSuggestion = ""
    private(set) var selfCheckTranslation = ""
    private(set) var isSelfCheckLive = false
    private var selfCheckHideWorkItem: DispatchWorkItem?

    private(set) var displayMode: CaptionDisplayMode = .bilingual
    var isTranslateVisible: Bool { displayMode != .originalOnly }
    private(set) var isPausedState = false
    private(set) var currentThemeIndex = 0
    private(set) var currentOpacity: CGFloat = 0.78
    private(set) var currentSizePreset = 1
    private(set) var customLogicalSize: CGSize = CGSize(width: 440, height: 192)
    private(set) var currentFontSizePt: CGFloat = 17
    private(set) var currentHistoryFontSizePt: CGFloat = 15
    private var pttBannerAutoHideWorkItem: DispatchWorkItem?
    private var lookupBannerAutoHideWorkItem: DispatchWorkItem?
    private var detectedNoticeWorkItem: DispatchWorkItem?
    private var drawnOriginalTargets: [DrawnTextHitTarget] = []
    private var activeEnRatchetH: CGFloat = 0
    private var activeViRatchetH: CGFloat = 0

    var onStateUpdated: (() -> Void)?

    static let minCustomWidth: CGFloat = 280
    static let maxCustomWidth: CGFloat = 560
    static let minCustomHeight: CGFloat = 100
    static let maxCustomHeight: CGFloat = 420

    var activeLogicalSize: CGSize {
        currentSizePreset == 3 ? customLogicalSize : Self.sizeForPreset(currentSizePreset)
    }

    static func sizeForPreset(_ preset: Int) -> CGSize {
        switch preset {
        case 0: return CGSize(width: 400, height: 140) // Nhỏ
        case 2: return CGSize(width: 460, height: 248) // Lớn (gọn đẹp, dồn sát đáy)
        default: return CGSize(width: 440, height: 192) // Vừa
        }
    }

    static func clampCustomSize(_ size: CGSize) -> CGSize {
        let clampedW = min(max(size.width, minCustomWidth), maxCustomWidth)
        let clampedH = min(max(size.height, minCustomHeight), maxCustomHeight)
        let evenW = CGFloat((Int(round(clampedW)) / 2) * 2)
        let evenH = CGFloat((Int(round(clampedH)) / 2) * 2)
        return CGSize(width: max(minCustomWidth, evenW), height: max(minCustomHeight, evenH))
    }

    static func clampOpacity(_ opacity: CGFloat) -> CGFloat {
        min(max(opacity, 0.0), 1.0)
    }

    static func contentInsets(for logicalSize: CGSize) -> UIEdgeInsets {
        let padX: CGFloat = logicalSize.width >= 360 ? 18 : 14
        let padY: CGFloat = logicalSize.height <= 125 ? 10 : 14
        return UIEdgeInsets(top: padY, left: padX, bottom: padY, right: padX)
    }

    static func normalizeWrappableText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{2007}", with: " ")
    }

    /// Mirrors CSS `word-break: normal; overflow-wrap: break-word;` on iOS:
    /// wraps naturally at word boundaries for EN/VI and breaks mid-token only for unbroken URLs/strings.
    static func makeCaptionParagraphStyle(lineSpacing: CGFloat = 2.5, alignment: NSTextAlignment = .left) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byWordWrapping
        style.lineSpacing = lineSpacing
        if #available(iOS 14.0, *) {
            style.lineBreakStrategy = []
        }
        return style
    }

    static func wrappedLines(for text: String, font: UIFont, maxWidth: CGFloat) -> [String] {
        let normalized = normalizeWrappableText(text)
        guard !normalized.isEmpty, maxWidth > 0 else { return [] }
        let storage = NSTextStorage(
            string: normalized,
            attributes: [
                .font: font,
                .paragraphStyle: makeCaptionParagraphStyle()
            ]
        )
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)

        var lines: [String] = []
        let nsText = normalized as NSString
        var glyphIndex = 0
        while glyphIndex < manager.numberOfGlyphs {
            var lineRange = NSRange()
            manager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &lineRange)
            let charRange = manager.characterRange(forGlyphRange: lineRange, actualGlyphRange: nil)
            let line = nsText.substring(with: charRange).trimmingCharacters(in: .newlines)
            if !line.isEmpty {
                lines.append(line)
            }
            glyphIndex = NSMaxRange(lineRange)
        }
        return lines
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = activeLogicalSize
        view.backgroundColor = .clear
    }

    func applyTheme(_ themeIndex: Int) {
        currentThemeIndex = themeIndex
        DispatchQueue.main.async { [weak self] in
            self?.onStateUpdated?()
        }
    }

    func syncSystemAppearance(isLight: Bool, preferredDarkTheme: Int) {
        let nextIndex = isLight ? 4 : (preferredDarkTheme % 4)
        guard currentThemeIndex != nextIndex else { return }
        applyTheme(nextIndex)
    }

    func applyOpacity(_ opacity: CGFloat) {
        currentOpacity = Self.clampOpacity(opacity)
        DispatchQueue.main.async { [weak self] in
            self?.onStateUpdated?()
        }
    }

    func applySizePreset(_ preset: Int) {
        currentSizePreset = min(max(preset, 0), 3)
        if currentSizePreset != 3 {
            customLogicalSize = Self.sizeForPreset(currentSizePreset)
        }
        activeEnRatchetH = 0
        activeViRatchetH = 0
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.preferredContentSize = self.activeLogicalSize
            self.onStateUpdated?()
        }
    }

    func applyCustomSize(_ size: CGSize) {
        let clamped = Self.clampCustomSize(size)
        currentSizePreset = 3
        customLogicalSize = clamped
        activeEnRatchetH = 0
        activeViRatchetH = 0
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.preferredContentSize = clamped
            self.onStateUpdated?()
        }
    }

    func setDisplayMode(_ mode: CaptionDisplayMode) {
        displayMode = mode
        activeEnRatchetH = 0
        activeViRatchetH = 0
        DispatchQueue.main.async { [weak self] in
            self?.onStateUpdated?()
        }
    }

    func setTranslateVisible(_ visible: Bool) {
        setDisplayMode(visible ? .bilingual : .originalOnly)
    }

    func setSourceBadge(_ badge: String) {
        DispatchQueue.main.async { [weak self] in
            self?.sourceBadgeText = badge
            self?.confidencePct = nil
            self?.onStateUpdated?()
        }
    }

    /// Compact recognition confidence shown next to the language flag (updates only on >=5 point change to avoid flicker).
    func setRecognitionConfidence(_ value: Double) {
        let pct = min(100, max(0, Int((value * 100).rounded())))
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let old = self.confidencePct, abs(old - pct) < 5 { return }
            self.confidencePct = pct
            self.onStateUpdated?()
        }
    }

    func setPausedState(_ paused: Bool) {
        isPausedState = paused
        DispatchQueue.main.async { [weak self] in
            self?.onStateUpdated?()
        }
    }

    func updateRouteBadge(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.routeBadgeText = text
            self?.onStateUpdated?()
        }
    }

    func setBroadcastAlert(_ text: String?) {
        let next = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.broadcastAlertText != next else { return }
            self.broadcastAlertText = next
            self.onStateUpdated?()
        }
    }

    func applyFontSize(_ sizePt: CGFloat) {
        currentFontSizePt = min(max(sizePt, 14), 28)
        activeEnRatchetH = 0
        activeViRatchetH = 0
        DispatchQueue.main.async { [weak self] in
            self?.onStateUpdated?()
        }
    }

    func applyHistoryFontSize(_ sizePt: CGFloat) {
        currentHistoryFontSizePt = min(max(sizePt, 11), 26)
        DispatchQueue.main.async { [weak self] in
            self?.onStateUpdated?()
        }
    }

    func updateActiveCaption(english: String, vietnamese: String, isDraft: Bool = true) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if !english.isEmpty { self.activeEnText = english }
            if !vietnamese.isEmpty {
                self.activeViText = vietnamese
                self.activeViIsDraft = isDraft
            }
            if !english.isEmpty,
               let idx = self.committedHistory.lastIndex(where: { $0.orig == english }),
               !vietnamese.isEmpty {
                self.committedHistory[idx].vi = vietnamese
            }
            if isDraft {
                let snap = self.layoutSnapshot()
                self.activeEnRatchetH = max(self.activeEnRatchetH, snap.enSlotRect.height)
                self.activeViRatchetH = max(self.activeViRatchetH, snap.viSlotRect.height)
            }
            self.onStateUpdated?()
        }
    }

    func updateCommittedTranslation(english: String, vietnamese: String) {
        guard !english.isEmpty, !vietnamese.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let idx = self.committedHistory.lastIndex(where: { $0.orig == english }) {
                self.committedHistory[idx].vi = vietnamese
            }
            if self.activeEnText == english {
                self.activeViText = vietnamese
                self.activeViIsDraft = false
            }
            self.onStateUpdated?()
        }
    }

    func updateCommittedSentenceAndTranslation(oldOriginal: String, newOriginal: String, newVietnamese: String) {
        guard !oldOriginal.isEmpty, !newOriginal.isEmpty, !newVietnamese.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let idx = self.committedHistory.lastIndex(where: { $0.orig == oldOriginal }) {
                self.committedHistory[idx] = CaptionEntry(orig: newOriginal, vi: newVietnamese)
            }
            if self.activeEnText == oldOriginal {
                self.activeEnText = newOriginal
                self.activeViText = newVietnamese
            }
            self.onStateUpdated?()
        }
    }

    func pushCommittedSentence(english: String, vietnamese: String, previousEn: String?, previousVi: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let last = self.committedHistory.last, last.orig == english {
                self.committedHistory[self.committedHistory.count - 1].vi = vietnamese
            } else {
                self.committedHistory.append(CaptionEntry(orig: english, vi: vietnamese))
                if self.committedHistory.count > 12 {
                    self.committedHistory.removeFirst(self.committedHistory.count - 12)
                }
            }
            self.activeEnText = english
            self.activeViText = vietnamese
            self.activeViIsDraft = true
            self.activeEnRatchetH = 0
            self.activeViRatchetH = 0
            self.onStateUpdated?()
        }
    }

    func updateVietnamesePttState(isListening: Bool, spokenText: String?, translatedTarget: String?, phoneticGuide: String? = nil) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.pttBannerAutoHideWorkItem?.cancel()
            self.pttBannerAutoHideWorkItem = nil
            self.isPttActiveBanner = isListening
            if isListening {
                let preview = (spokenText?.isEmpty == false) ? "\"\(spokenText!)\"" : "Đang nghe tiếng Việt (ngừng 1.8s hoặc chạm ▶ để dịch)..."
                self.pttStatusText = "🔴 NÓI VIỆT: \(preview)"
                self.pttPhoneticText = ""
            } else if let target = translatedTarget, !target.isEmpty {
                let isErr = target.hasPrefix("⚠")
                self.pttStatusText = isErr ? target : "💬 ĐỌC: \(target)"
                self.pttPhoneticText = phoneticGuide?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let hideItem = DispatchWorkItem { [weak self] in
                    guard let self = self, !self.isPttActiveBanner else { return }
                    self.pttStatusText = ""
                    self.pttPhoneticText = ""
                    self.onStateUpdated?()
                }
                self.pttBannerAutoHideWorkItem = hideItem
                DispatchQueue.main.asyncAfter(deadline: .now() + 22.0, execute: hideItem)
            } else {
                self.pttStatusText = ""
                self.pttPhoneticText = ""
            }
            self.onStateUpdated?()
        }
    }

    /// Live self pronunciation check banner (user's own mic in the voice room).
    /// `isLive` = still speaking (partial text). Final shows unclear words in red + suggestion, auto-hides.
    func updateSelfSpeechCheck(
        spoken: String,
        unclearWords: [String],
        suggestion: String?,
        isLive: Bool,
        translation: String? = nil
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.selfCheckHideWorkItem?.cancel()
            self.selfCheckSpoken = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
            self.selfCheckUnclear = unclearWords
            self.selfCheckSuggestion = suggestion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let vi = translation {
                self.selfCheckTranslation = vi.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if isLive {
                // Keep prior partial translation only when still speaking the same utterance
                if self.selfCheckSpoken.isEmpty { self.selfCheckTranslation = "" }
            } else {
                self.selfCheckTranslation = ""
            }
            self.isSelfCheckLive = isLive
            let hideItem = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.selfCheckSpoken = ""
                self.selfCheckUnclear = []
                self.selfCheckSuggestion = ""
                self.selfCheckTranslation = ""
                self.isSelfCheckLive = false
                self.onStateUpdated?()
            }
            self.selfCheckHideWorkItem = hideItem
            DispatchQueue.main.asyncAfter(deadline: .now() + (isLive ? 4.0 : 7.0), execute: hideItem)
            self.onStateUpdated?()
        }
    }

    /// Builds "🗣️ Bạn: ..." with unclear words highlighted red + underlined.
    static func selfCheckAttributedLine(spoken: String, unclearWords: [String], isLive: Bool, style: NSParagraphStyle) -> NSAttributedString {
        let baseFont = UIFont.systemFont(ofSize: 12.5, weight: .bold)
        let out = NSMutableAttributedString(
            string: isLive ? "🗣️ Bạn đang nói: " : "🗣️ Bạn: ",
            attributes: [.font: baseFont, .foregroundColor: UIColor(white: 0.85, alpha: 1), .paragraphStyle: style]
        )
        var pending = Set(unclearWords.map { $0.lowercased() })
        let words = normalizeWrappableText(spoken).split(separator: " ", omittingEmptySubsequences: true)
        for (i, w) in words.enumerated() {
            let key = String(w).lowercased().trimmingCharacters(in: .punctuationCharacters)
            let isBad = !isLive && (pending.contains(key) || pending.contains(String(w).lowercased()))
            if isBad { pending.remove(key) }
            var attrs: [NSAttributedString.Key: Any] = [
                .font: baseFont,
                .foregroundColor: isBad ? UIColor(red: 248/255, green: 113/255, blue: 113/255, alpha: 1) : UIColor.white,
                .paragraphStyle: style
            ]
            if isBad { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            out.append(NSAttributedString(string: (i > 0 ? " " : "") + String(w), attributes: attrs))
        }
        return out
    }

    func showLanguageDetectedBanner(badge: String, nameVi: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.detectedNoticeWorkItem?.cancel()
            self.detectedNoticeText = "🌐 Đã nhận dạng: \(badge) (\(nameVi)) → Đang dịch Tiếng Việt..."
            let hideItem = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.detectedNoticeText = ""
                self.onStateUpdated?()
            }
            self.detectedNoticeWorkItem = hideItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: hideItem)
            self.onStateUpdated?()
        }
    }

    func updateWordLookupState(word: String?, phonetic: String?, meaning: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.lookupBannerAutoHideWorkItem?.cancel()
            self.lookupBannerAutoHideWorkItem = nil

            let cleanWord = word?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !cleanWord.isEmpty else {
                self.lookupWordText = ""
                self.lookupPhoneticText = ""
                self.lookupMeaningText = ""
                self.onStateUpdated?()
                return
            }

            self.lookupWordText = cleanWord
            self.lookupPhoneticText = phonetic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.lookupMeaningText = meaning?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            let hideItem = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.lookupWordText = ""
                self.lookupPhoneticText = ""
                self.lookupMeaningText = ""
                self.onStateUpdated?()
            }
            self.lookupBannerAutoHideWorkItem = hideItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 12.0, execute: hideItem)
            self.onStateUpdated?()
        }
    }

    func wordAtPreviewPoint(_ pointInView: CGPoint, viewSize: CGSize) -> String? {
        let logical = activeLogicalSize
        guard viewSize.width > 0, viewSize.height > 0, logical.width > 0, logical.height > 0 else { return nil }
        let scale = min(viewSize.width / logical.width, viewSize.height / logical.height)
        guard scale > 0 else { return nil }
        let drawnW = logical.width * scale
        let drawnH = logical.height * scale
        let originX = (viewSize.width - drawnW) * 0.5
        let originY = (viewSize.height - drawnH) * 0.5
        let pt = CGPoint(x: (pointInView.x - originX) / scale, y: (pointInView.y - originY) / scale)
        guard pt.x >= 0, pt.y >= 0, pt.x <= logical.width, pt.y <= logical.height else { return nil }

        guard let target = drawnOriginalTargets.first(where: { $0.rect.insetBy(dx: -6, dy: -6).contains(pt) }) else {
            return nil
        }

        let localPt = CGPoint(
            x: min(max(0, pt.x - target.rect.minX), max(1, target.rect.width - 1)),
            y: min(max(0, pt.y - target.rect.minY), max(1, target.rect.height - 1))
        )

        let storage = NSTextStorage(
            string: target.text,
            attributes: [.font: target.font, .paragraphStyle: target.paragraphStyle]
        )
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: target.rect.size)
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)

        var fraction: CGFloat = 0
        let charIndex = manager.characterIndex(for: localPt, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
        return Self.extractWord(atUtf16Index: charIndex, in: target.text)
    }

    static func extractWord(atUtf16Index charIndex: Int, in text: String) -> String? {
        let nsStr = text as NSString
        guard nsStr.length > 0 else { return nil }
        let safeIdx = min(max(0, charIndex), nsStr.length - 1)
        let utf16Offset = text.utf16.index(text.utf16.startIndex, offsetBy: safeIdx)
        if let strIdx = String.Index(utf16Offset, within: text) {
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = text
            let range = tokenizer.tokenRange(at: strIdx)
            let token = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty {
                return token
            }
        }
        var start = safeIdx
        var end = safeIdx
        while start > 0 {
            if let sc = UnicodeScalar(nsStr.character(at: start - 1)), CharacterSet.whitespacesAndNewlines.contains(sc) { break }
            start -= 1
        }
        while end < nsStr.length {
            if let sc = UnicodeScalar(nsStr.character(at: end)), CharacterSet.whitespacesAndNewlines.contains(sc) { break }
            end += 1
        }
        let word = nsStr.substring(with: NSRange(location: start, length: max(0, end - start))).trimmingCharacters(in: .whitespacesAndNewlines)
        return word.isEmpty ? nil : word
    }

    func resetDisplay() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.pttBannerAutoHideWorkItem?.cancel()
            self.pttBannerAutoHideWorkItem = nil
            self.lookupBannerAutoHideWorkItem?.cancel()
            self.lookupBannerAutoHideWorkItem = nil
            self.committedHistory.removeAll()
            self.activeEnText = "Đang lắng nghe..."
            self.activeViText = "Bản dịch tiếng Việt sẽ hiện ở đây"
            self.quickReplyText = ""
            self.quickReplyEnglish = ""
            self.quickReplyPhonetic = ""
            self.quickReplyVietnamese = ""
            self.pttStatusText = ""
            self.pttPhoneticText = ""
            self.isPttActiveBanner = false
            self.lookupWordText = ""
            self.lookupPhoneticText = ""
            self.lookupMeaningText = ""
            self.detectedNoticeWorkItem?.cancel()
            self.detectedNoticeWorkItem = nil
            self.detectedNoticeText = ""
            self.activeEnRatchetH = 0
            self.activeViRatchetH = 0
            self.onStateUpdated?()
        }
    }

    func setQuickReplyVisible(_ visible: Bool) {
        isQuickReplyVisibleOnPiP = visible
        DispatchQueue.main.async { [weak self] in
            self?.onStateUpdated?()
        }
    }

    func updateQuickReplyHint(_ reply: QuickReply?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let r = reply {
                self.quickReplyEnglish = r.english.trimmingCharacters(in: .whitespacesAndNewlines)
                self.quickReplyPhonetic = r.phonetic.trimmingCharacters(in: .whitespacesAndNewlines)
                self.quickReplyVietnamese = r.vietnamese.trimmingCharacters(in: .whitespacesAndNewlines)
                self.quickReplyText = "💡 \"\(self.quickReplyEnglish)\" • \(self.quickReplyVietnamese)"
            } else {
                self.quickReplyEnglish = ""
                self.quickReplyPhonetic = ""
                self.quickReplyVietnamese = ""
                self.quickReplyText = ""
            }
            self.onStateUpdated?()
        }
    }

    static func fitTailText(
        _ text: String,
        font: UIFont,
        maxWidth: CGFloat,
        maxHeight: CGFloat,
        paragraphStyle: NSParagraphStyle
    ) -> String {
        let normalized = normalizeWrappableText(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, maxWidth > 0, maxHeight > 0 else { return normalized }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraphStyle]
        let fits: (String) -> Bool = { candidate in
            let rect = NSAttributedString(string: candidate, attributes: attrs).boundingRect(
                with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin],
                context: nil
            )
            return ceil(rect.height) <= maxHeight
        }
        if fits(normalized) { return normalized }

        let words = normalized.split(separator: " ", omittingEmptySubsequences: true)
        if words.count > 1 {
            var lo = 1
            var hi = words.count - 1
            var best = words.count - 1
            while lo <= hi {
                let mid = (lo + hi) / 2
                let cand = "… " + words[mid...].joined(separator: " ")
                if fits(cand) {
                    best = mid
                    hi = mid - 1
                } else {
                    lo = mid + 1
                }
            }
            return "… " + words[best...].joined(separator: " ")
        }

        let chars = Array(normalized)
        var lo = 0
        var hi = max(0, chars.count - 1)
        var best = hi
        while lo <= hi {
            let mid = (lo + hi) / 2
            let cand = "… " + String(chars[mid...])
            if fits(cand) {
                best = mid
                hi = mid - 1
            } else {
                lo = mid + 1
            }
        }
        return "… " + String(chars[best...])
    }

    private struct TopBannerContent {
        let titleAttr: NSAttributedString
        let titleH: CGFloat
        let titleTruncated: Bool
        let subAttr: NSAttributedString?
        let subH: CGFloat
        let subTruncated: Bool
        let bgColor: UIColor
        let borderColor: UIColor?
        let bannerH: CGFloat
        let innerW: CGFloat
        let bannerPadX: CGFloat
        let bannerPadY: CGFloat
        let interGap: CGFloat
    }

    private func computeTopBannerContent(contentW: CGFloat, logicalHeight: CGFloat, bannerStyle: NSParagraphStyle) -> TopBannerContent? {
        let bannerPadX: CGFloat = 10
        let bannerPadY: CGFloat = 5
        let innerW = max(100, contentW - bannerPadX * 2)

        if !pttStatusText.isEmpty {
            let titleAttr = NSAttributedString(
                string: Self.normalizeWrappableText(pttStatusText),
                attributes: [
                    .font: UIFont.systemFont(ofSize: 12, weight: .bold),
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: bannerStyle
                ]
            )
            let maxTargetH: CGFloat = logicalHeight <= 130 ? 30 : 48
            let natTargetH = ceil(titleAttr.boundingRect(with: CGSize(width: innerW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
            let titleH = min(maxTargetH, natTargetH)

            var subAttr: NSAttributedString?
            var subH: CGFloat = 0
            var subTruncated = false
            if !pttPhoneticText.isEmpty && !isPttActiveBanner {
                let pAttr = NSAttributedString(
                    string: Self.normalizeWrappableText("🗣 Đọc: \(pttPhoneticText)"),
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 11, weight: .semibold),
                        .foregroundColor: UIColor(red: 254/255, green: 240/255, blue: 138/255, alpha: 1.0),
                        .paragraphStyle: bannerStyle
                    ]
                )
                let maxPhonH: CGFloat = logicalHeight <= 130 ? 24 : 40
                let natPhonH = ceil(pAttr.boundingRect(with: CGSize(width: innerW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
                subH = min(maxPhonH, natPhonH)
                subTruncated = natPhonH > maxPhonH
                subAttr = pAttr
            }

            let interGap: CGFloat = subH > 0 ? 3 : 0
            let bannerH = bannerPadY + titleH + interGap + subH + bannerPadY
            let isErr = pttStatusText.hasPrefix("⚠")
            let bg = (isPttActiveBanner || isErr)
                ? UIColor(red: 220/255, green: 38/255, blue: 38/255, alpha: 0.95)
                : UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.94)
            return TopBannerContent(
                titleAttr: titleAttr, titleH: titleH, titleTruncated: natTargetH > maxTargetH,
                subAttr: subAttr, subH: subH, subTruncated: subTruncated,
                bgColor: bg, borderColor: nil,
                bannerH: bannerH, innerW: innerW, bannerPadX: bannerPadX, bannerPadY: bannerPadY, interGap: interGap
            )
        }

        if !selfCheckSpoken.isEmpty {
            let titleAttr = Self.selfCheckAttributedLine(
                spoken: selfCheckSpoken, unclearWords: selfCheckUnclear, isLive: isSelfCheckLive, style: bannerStyle
            )
            let maxTitleH: CGFloat = logicalHeight <= 130 ? 32 : 52
            let natTitleH = ceil(titleAttr.boundingRect(with: CGSize(width: innerW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
            let titleH = min(maxTitleH, natTitleH)

            var subAttr: NSAttributedString?
            var subH: CGFloat = 0
            var subTruncated = false
            let subLines: [String]
            if isSelfCheckLive {
                subLines = selfCheckTranslation.isEmpty ? [] : ["🇻🇳 \(selfCheckTranslation)"]
            } else {
                var parts: [String] = []
                if !selfCheckTranslation.isEmpty {
                    parts.append("🇻🇳 \(selfCheckTranslation)")
                }
                if !selfCheckSuggestion.isEmpty {
                    parts.append("✅ Nên nói: \(selfCheckSuggestion)")
                } else if selfCheckUnclear.isEmpty {
                    parts.append("✅ Phát âm rõ, câu ổn!")
                } else {
                    parts.append("⚠️ Từ đỏ máy nghe chưa rõ, hãy luyện lại")
                }
                subLines = parts
            }
            if !subLines.isEmpty {
                let subText = subLines.joined(separator: "\n")
                let sAttr = NSAttributedString(
                    string: Self.normalizeWrappableText(subText),
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 12, weight: .semibold),
                        .foregroundColor: UIColor(red: 250/255, green: 204/255, blue: 21/255, alpha: 1.0),
                        .paragraphStyle: bannerStyle
                    ]
                )
                let maxSubH: CGFloat = logicalHeight <= 130 ? 34 : 56
                let natSubH = ceil(sAttr.boundingRect(with: CGSize(width: innerW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
                subH = min(maxSubH, natSubH)
                subTruncated = natSubH > maxSubH
                subAttr = sAttr
            }
            let interGap: CGFloat = subH > 0 ? 3 : 0
            let bannerH = bannerPadY + titleH + interGap + subH + bannerPadY
            return TopBannerContent(
                titleAttr: titleAttr, titleH: titleH, titleTruncated: natTitleH > maxTitleH,
                subAttr: subAttr, subH: subH, subTruncated: subTruncated,
                bgColor: UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 0.97),
                borderColor: UIColor(red: 34/255, green: 197/255, blue: 94/255, alpha: 0.85),
                bannerH: bannerH, innerW: innerW, bannerPadX: bannerPadX, bannerPadY: bannerPadY, interGap: interGap
            )
        }

        if !broadcastAlertText.isEmpty {
            let titleAttr = NSAttributedString(
                string: Self.normalizeWrappableText(broadcastAlertText),
                attributes: [
                    .font: UIFont.systemFont(ofSize: 11.5, weight: .bold),
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: bannerStyle
                ]
            )
            let maxH: CGFloat = logicalHeight <= 130 ? 34 : 52
            let natH = ceil(titleAttr.boundingRect(with: CGSize(width: innerW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
            let titleH = min(maxH, natH)
            let bannerH = bannerPadY + titleH + bannerPadY
            return TopBannerContent(
                titleAttr: titleAttr, titleH: titleH, titleTruncated: natH > maxH,
                subAttr: nil, subH: 0, subTruncated: false,
                bgColor: UIColor(red: 217/255, green: 119/255, blue: 6/255, alpha: 0.96),
                borderColor: UIColor(red: 253/255, green: 224/255, blue: 71/255, alpha: 0.75),
                bannerH: bannerH, innerW: innerW, bannerPadX: bannerPadX, bannerPadY: bannerPadY, interGap: 0
            )
        }

        if !lookupWordText.isEmpty {
            let head = lookupPhoneticText.isEmpty
                ? "📖 \(lookupWordText)"
                : "📖 \(lookupWordText) • 🗣 \(lookupPhoneticText)"
            let titleAttr = NSAttributedString(
                string: Self.normalizeWrappableText(head),
                attributes: [
                    .font: UIFont.systemFont(ofSize: 12, weight: .bold),
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: bannerStyle
                ]
            )
            let maxHeadH: CGFloat = logicalHeight <= 130 ? 22 : 34
            let natHeadH = ceil(titleAttr.boundingRect(with: CGSize(width: innerW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
            let titleH = min(maxHeadH, natHeadH)

            var subAttr: NSAttributedString?
            var subH: CGFloat = 0
            var subTruncated = false
            if !lookupMeaningText.isEmpty {
                let mAttr = NSAttributedString(
                    string: Self.normalizeWrappableText("🇻🇳 \(lookupMeaningText)"),
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 11.5, weight: .semibold),
                        .foregroundColor: UIColor(red: 186/255, green: 230/255, blue: 253/255, alpha: 1.0),
                        .paragraphStyle: bannerStyle
                    ]
                )
                let maxMeaningH: CGFloat = logicalHeight <= 130 ? 22 : 36
                let natMeaningH = ceil(mAttr.boundingRect(with: CGSize(width: innerW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
                subH = min(maxMeaningH, natMeaningH)
                subTruncated = natMeaningH > maxMeaningH
                subAttr = mAttr
            }

            let interGap: CGFloat = subH > 0 ? 2 : 0
            let bannerH = bannerPadY + titleH + interGap + subH + bannerPadY
            let bg = UIColor(red: 14/255, green: 116/255, blue: 144/255, alpha: 0.95)
            let border = UIColor(red: 56/255, green: 189/255, blue: 248/255, alpha: 0.75)
            return TopBannerContent(
                titleAttr: titleAttr, titleH: titleH, titleTruncated: natHeadH > maxHeadH,
                subAttr: subAttr, subH: subH, subTruncated: subTruncated,
                bgColor: bg, borderColor: border,
                bannerH: bannerH, innerW: innerW, bannerPadX: bannerPadX, bannerPadY: bannerPadY, interGap: interGap
            )
        }

        if !detectedNoticeText.isEmpty {
            let titleAttr = NSAttributedString(
                string: Self.normalizeWrappableText(detectedNoticeText),
                attributes: [
                    .font: UIFont.systemFont(ofSize: 11.5, weight: .bold),
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: bannerStyle
                ]
            )
            let maxH: CGFloat = logicalHeight <= 130 ? 22 : 34
            let natH = ceil(titleAttr.boundingRect(with: CGSize(width: innerW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
            let titleH = min(maxH, natH)
            let bannerH = bannerPadY + titleH + bannerPadY
            let bg = UIColor(red: 5/255, green: 150/255, blue: 105/255, alpha: 0.94)
            let border = UIColor(red: 110/255, green: 231/255, blue: 183/255, alpha: 0.75)
            return TopBannerContent(
                titleAttr: titleAttr, titleH: titleH, titleTruncated: natH > maxH,
                subAttr: nil, subH: 0, subTruncated: false,
                bgColor: bg, borderColor: border,
                bannerH: bannerH, innerW: innerW, bannerPadX: bannerPadX, bannerPadY: bannerPadY, interGap: 0
            )
        }

        return nil
    }

    private struct BottomQuickReplyStrip {
        let line1Attr: NSAttributedString
        let line1H: CGFloat
        let line2Attr: NSAttributedString?
        let line2H: CGFloat
        let stripH: CGFloat
        let padX: CGFloat
        let padY: CGFloat
        let innerW: CGFloat
        let bgColor: UIColor
        let borderColor: UIColor
    }

    private func computeBottomQuickReplyStrip(contentW: CGFloat, logicalHeight: CGFloat, hasTopBanner: Bool, isLightTheme: Bool) -> BottomQuickReplyStrip? {
        guard isQuickReplyVisibleOnPiP, !quickReplyEnglish.isEmpty else { return nil }
        if logicalHeight <= 148 && hasTopBanner { return nil }

        let padX: CGFloat = 8
        let padY: CGFloat = 4
        let innerW = max(100, contentW - padX * 2)
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        style.lineBreakMode = .byTruncatingTail

        let headStr = quickReplyVietnamese.isEmpty
            ? "💡 \(quickReplyEnglish)"
            : "💡 \(quickReplyEnglish) • \(quickReplyVietnamese)"
        let line1Color = isLightTheme
            ? UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 1.0)
            : UIColor.white
        let line1Font = UIFont.systemFont(ofSize: 11.5, weight: .bold)
        let line1Attr = NSAttributedString(
            string: Self.normalizeWrappableText(headStr),
            attributes: [.font: line1Font, .foregroundColor: line1Color, .paragraphStyle: style]
        )
        let line1H = ceil(line1Font.lineHeight)

        var line2Attr: NSAttributedString?
        var line2H: CGFloat = 0
        if logicalHeight > 148 && !quickReplyPhonetic.isEmpty {
            let line2Color = isLightTheme
                ? UIColor(red: 180/255, green: 83/255, blue: 9/255, alpha: 1.0)
                : UIColor(red: 254/255, green: 240/255, blue: 138/255, alpha: 1.0)
            let line2Font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
            line2Attr = NSAttributedString(
                string: Self.normalizeWrappableText("🗣 \(quickReplyPhonetic)"),
                attributes: [.font: line2Font, .foregroundColor: line2Color, .paragraphStyle: style]
            )
            line2H = ceil(line2Font.lineHeight)
        }

        let gap: CGFloat = line2H > 0 ? 1.5 : 0
        let stripH = padY + line1H + gap + line2H + padY
        let bgColor = isLightTheme
            ? UIColor(red: 254/255, green: 243/255, blue: 199/255, alpha: 0.92)
            : UIColor(red: 30/255, green: 41/255, blue: 59/255, alpha: 0.92)
        let borderColor = isLightTheme
            ? UIColor(red: 217/255, green: 119/255, blue: 6/255, alpha: 0.45)
            : UIColor(red: 251/255, green: 191/255, blue: 36/255, alpha: 0.55)
        return BottomQuickReplyStrip(
            line1Attr: line1Attr, line1H: line1H,
            line2Attr: line2Attr, line2H: line2H,
            stripH: stripH, padX: padX, padY: padY, innerW: innerW,
            bgColor: bgColor, borderColor: borderColor
        )
    }

    /// Computes fixed, non-jumping PiP geometry where lower history rows remain anchored
    /// at the exact same Y coordinate regardless of live partial length or async translation state.
    func layoutSnapshot(for logical: CGSize? = nil) -> PiPCaptionLayoutSnapshot {
        let size = logical ?? activeLogicalSize
        let insets = Self.contentInsets(for: size)
        let padX = insets.left
        let contentW = max(120, size.width - insets.left - insets.right)
        let bodyParagraphStyle = Self.makeCaptionParagraphStyle(lineSpacing: 1.5)
        let bannerParagraphStyle = Self.makeCaptionParagraphStyle(lineSpacing: 1.5)

        var curY = insets.top + 17
        let topBanner = computeTopBannerContent(contentW: contentW, logicalHeight: size.height, bannerStyle: bannerParagraphStyle)
        if let banner = topBanner {
            curY += banner.bannerH + 5
        }
        let bottomStrip = computeBottomQuickReplyStrip(
            contentW: contentW,
            logicalHeight: size.height,
            hasTopBanner: topBanner != nil,
            isLightTheme: (currentThemeIndex % 5 == 4)
        )
        let bottomReserve: CGFloat = bottomStrip.map { $0.stripH + 4 } ?? 0

        let bodyTop = curY
        let bodyBottom = max(bodyTop + 28, size.height - insets.bottom - bottomReserve)
        let totalAvailH = bodyBottom - bodyTop

        let enFont = UIFont.systemFont(ofSize: currentFontSizePt, weight: .bold)
        let viSize = (displayMode == .vietnameseOnly) ? currentFontSizePt : max(currentFontSizePt - 2.0, 12)
        let viFont = UIFont.systemFont(ofSize: viSize, weight: .semibold)
        let enLineH = ceil(enFont.lineHeight) + 1
        let viLineH = ceil(viFont.lineHeight) + 1
        let activeGap: CGFloat = 3

        let measureHeight: (String, UIFont) -> CGFloat = { raw, font in
            let norm = Self.normalizeWrappableText(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !norm.isEmpty else { return ceil(font.lineHeight) + 1 }
            let rect = NSAttributedString(
                string: norm,
                attributes: [.font: font, .paragraphStyle: bodyParagraphStyle]
            ).boundingRect(
                with: CGSize(width: contentW, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin],
                context: nil
            )
            return max(ceil(font.lineHeight) + 1, ceil(rect.height) + 1)
        }

        let naturalEnH = (displayMode != .vietnameseOnly) ? measureHeight(activeEnText, enFont) : 0
        let viDisplayText = activeViText.isEmpty ? "" : (activeViIsDraft ? "🇻🇳 ✎ \(activeViText)" : "🇻🇳 \(activeViText)")
        let naturalViH = (displayMode != .originalOnly && !viDisplayText.isEmpty) ? measureHeight(viDisplayText, viFont) : 0

        let enSlotH: CGFloat
        let viSlotH: CGFloat
        switch displayMode {
        case .bilingual:
            // Auto-fit active lines tightly: 1 line stays 1 line (zero blank space),
            // long sentences expand across multiple lines so no words are hidden behind "…",
            // and active ratchet prevents downward/upward jitter during draft fluctuations.
            let usable = max(28, totalAvailH - activeGap)
            let desiredEn = max(naturalEnH, activeViIsDraft ? activeEnRatchetH : 0)
            let desiredVi = max(naturalViH, activeViIsDraft ? activeViRatchetH : 0)
            if desiredEn + desiredVi <= usable {
                enSlotH = desiredEn
                viSlotH = desiredVi
            } else {
                var allocEn = min(desiredEn, floor(usable * 0.48))
                var allocVi = min(desiredVi, max(viLineH, usable - allocEn))
                let rem = usable - (allocEn + allocVi)
                if rem > 0 {
                    if desiredEn > allocEn { allocEn = min(desiredEn, allocEn + rem) }
                    else if desiredVi > allocVi { allocVi = min(desiredVi, allocVi + rem) }
                }
                enSlotH = allocEn
                viSlotH = allocVi
            }
        case .vietnameseOnly:
            enSlotH = 0
            let desiredVi = max(naturalViH, activeViIsDraft ? activeViRatchetH : 0)
            viSlotH = min(desiredVi, max(viLineH, totalAvailH))
        case .originalOnly:
            viSlotH = 0
            let desiredEn = max(naturalEnH, activeViIsDraft ? activeEnRatchetH : 0)
            enSlotH = min(desiredEn, max(enLineH, totalAvailH))
        }

        let enSlotRect = CGRect(x: padX, y: bodyTop, width: contentW, height: enSlotH)
        let viSlotY = bodyTop + (enSlotH > 0 ? enSlotH + activeGap : 0)
        let viSlotRect = CGRect(x: padX, y: viSlotY, width: contentW, height: viSlotH)
        let activeZoneBottom = (viSlotH > 0 ? viSlotRect.maxY : enSlotRect.maxY)
        let dividerY = activeZoneBottom + 3
        let priorStartY = activeZoneBottom + 6

        let isShowingLatestCommitted = (committedHistory.last?.orig == activeEnText)
        let priorPool = isShowingLatestCommitted ? Array(committedHistory.dropLast()) : committedHistory
        let smallOrigFont = UIFont.systemFont(ofSize: currentHistoryFontSizePt, weight: .medium)
        let smallViFont = UIFont.systemFont(ofSize: max(currentHistoryFontSizePt - 0.5, 10.5), weight: .regular)
        let priorParagraphStyle = Self.makeCaptionParagraphStyle(lineSpacing: 1.5)

        var priorRects: [CGRect] = []
        var usedPriorH: CGFloat = 0
        let availPriorH = max(0, bodyBottom - priorStartY)
        var drawY = priorStartY
        for entry in priorPool.reversed() {
            var oH: CGFloat = 0
            if displayMode != .vietnameseOnly {
                let a = NSAttributedString(
                    string: Self.normalizeWrappableText(entry.orig),
                    attributes: [.font: smallOrigFont, .paragraphStyle: priorParagraphStyle]
                )
                oH = ceil(a.boundingRect(with: CGSize(width: contentW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
            }
            var vH: CGFloat = 0
            if displayMode != .originalOnly && !entry.vi.isEmpty {
                let a = NSAttributedString(
                    string: Self.normalizeWrappableText("🇻🇳 \(entry.vi)"),
                    attributes: [.font: smallViFont, .paragraphStyle: priorParagraphStyle]
                )
                vH = ceil(a.boundingRect(with: CGSize(width: contentW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
            }
            let blockH = oH + vH + 3
            let remaining = availPriorH - usedPriorH
            if blockH <= remaining {
                priorRects.append(CGRect(x: padX, y: drawY, width: contentW, height: blockH))
                drawY += blockH
                usedPriorH += blockH
                if priorRects.count >= 5 { break }
            } else if remaining >= 20 {
                priorRects.append(CGRect(x: padX, y: drawY, width: contentW, height: remaining))
                break
            } else {
                break
            }
        }

        return PiPCaptionLayoutSnapshot(
            enSlotRect: enSlotRect,
            viSlotRect: viSlotRect,
            dividerY: dividerY,
            priorStartY: priorStartY,
            priorBlockRects: priorRects
        )
    }

    private func captionTextShadow() -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.92)
        shadow.shadowOffset = CGSize(width: 0, height: 1)
        shadow.shadowBlurRadius = 2.5
        return shadow
    }

    /// Renders in-app preview image matching the PiP frame identically.
    func renderPreviewImage() -> UIImage? {
        let logical = activeLogicalSize
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = false
        return UIGraphicsImageRenderer(size: logical, format: format).image { rendererCtx in
            drawCaption(in: rendererCtx.cgContext, logical: logical)
        }
    }

    /// Renders HelloTalk-styled translucent CC card into an IOSurface-backed BGRA CVPixelBuffer.
    func renderPixelBuffer() -> CVPixelBuffer? {
        let logical = activeLogicalSize
        let width = Int(logical.width * 2)
        let height = Int(logical.height * 2)

        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        var pbOut: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pbOut) == kCVReturnSuccess,
              let pb = pbOut else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let ctx = CGContext(
            data: base,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 2.0, y: -2.0)

        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        drawCaption(in: ctx, logical: logical)
        return pb
    }

    private func drawCaption(in ctx: CGContext, logical: CGSize) {
        let alpha = Self.clampOpacity(currentOpacity)
        ctx.clear(CGRect(origin: .zero, size: logical))

        let bgColor: UIColor
        let origColor: UIColor
        let viColor: UIColor
        let mutedColor: UIColor
        let isLightTheme = (currentThemeIndex % 5 == 4)
        switch currentThemeIndex % 5 {
        case 1:
            bgColor = UIColor(red: 12/255, green: 16/255, blue: 26/255, alpha: alpha)
            origColor = UIColor(red: 253/255, green: 224/255, blue: 71/255, alpha: 1.0)
            viColor = UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 1.0)
            mutedColor = UIColor(red: 203/255, green: 213/255, blue: 225/255, alpha: 1.0)
        case 2:
            bgColor = UIColor(white: 0.04, alpha: alpha)
            origColor = .white
            viColor = UIColor(red: 103/255, green: 232/255, blue: 249/255, alpha: 1.0)
            mutedColor = UIColor(red: 203/255, green: 213/255, blue: 225/255, alpha: 1.0)
        case 3:
            bgColor = UIColor(red: 8/255, green: 11/255, blue: 18/255, alpha: alpha)
            origColor = .white
            viColor = UIColor(red: 253/255, green: 224/255, blue: 71/255, alpha: 1.0)
            mutedColor = UIColor(red: 203/255, green: 213/255, blue: 225/255, alpha: 1.0)
        case 4:
            bgColor = UIColor(red: 248/255, green: 250/255, blue: 252/255, alpha: alpha)
            origColor = UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 1.0)
            viColor = UIColor(red: 3/255, green: 105/255, blue: 161/255, alpha: 1.0)
            mutedColor = UIColor(red: 71/255, green: 85/255, blue: 105/255, alpha: 1.0)
        default:
            bgColor = UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: alpha)
            origColor = .white
            viColor = UIColor(red: 56/255, green: 189/255, blue: 248/255, alpha: 1.0)
            mutedColor = UIColor(red: 203/255, green: 213/255, blue: 225/255, alpha: 1.0)
        }

        // Soft rounded card (12pt corners) with subtle border highlight
        let cardPath = UIBezierPath(roundedRect: CGRect(origin: .zero, size: logical), cornerRadius: 12)
        cardPath.addClip()

        if alpha > 0.02 {
            bgColor.setFill()
            ctx.fill(CGRect(origin: .zero, size: logical))

            let borderStroke = isLightTheme
                ? UIColor(red: 148/255, green: 163/255, blue: 184/255, alpha: 0.45 * alpha)
                : UIColor(white: 1.0, alpha: 0.16 * alpha)
            let borderPath = UIBezierPath(roundedRect: CGRect(origin: .zero, size: logical).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 11.5)
            borderPath.lineWidth = 1.0
            borderStroke.setStroke()
            borderPath.stroke()

            let htBlue = UIColor(red: 29/255, green: 155/255, blue: 240/255, alpha: min(1.0, max(0.25, alpha)))
            htBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: logical.width, height: 2.5))
        }

        let shadow = (isLightTheme && alpha >= 0.55) ? NSShadow() : captionTextShadow()
        let insets = Self.contentInsets(for: logical)
        let padX = insets.left
        let contentW = max(120, logical.width - insets.left - insets.right)
        var curY = insets.top
        let bodyParagraphStyle = Self.makeCaptionParagraphStyle(lineSpacing: 1.5)
        let bannerParagraphStyle = Self.makeCaptionParagraphStyle(lineSpacing: 1.5)
        let headerStyle = NSMutableParagraphStyle()
        headerStyle.alignment = .left
        headerStyle.lineBreakMode = .byTruncatingTail

        // 1. Clean HelloTalk Header (leaves space at corners for rounded PiP bezel & Apple HUD)
        let ccRect = CGRect(x: padX, y: curY, width: 22, height: 14)
        (isPausedState ? UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.95) : UIColor(red: 29/255, green: 155/255, blue: 240/255, alpha: 0.95)).setFill()
        UIBezierPath(roundedRect: ccRect, cornerRadius: 4).fill()

        let ccStyle = NSMutableParagraphStyle()
        ccStyle.alignment = .center
        NSAttributedString(
            string: isPausedState ? "⏸" : "CC",
            attributes: [
                .font: UIFont.systemFont(ofSize: 9.5, weight: .heavy),
                .foregroundColor: UIColor.white,
                .paragraphStyle: ccStyle
            ]
        ).draw(in: CGRect(x: ccRect.minX, y: ccRect.minY + 1, width: ccRect.width, height: 12))

        // Highlighted Language Pill right beside CC badge so detected language is visible at a glance
        let pillText = Self.normalizeWrappableText("\(sourceBadgeText)\(confidencePct.map { " \($0)%" } ?? "") ⇄ 🇻🇳")
        let pillFont = UIFont.systemFont(ofSize: 10.0, weight: .bold)
        let pillTextSize = (pillText as NSString).size(withAttributes: [.font: pillFont])
        let pillW = min(max(78, ceil(pillTextSize.width) + 12), max(78, contentW - 70))
        let pillRect = CGRect(x: ccRect.maxX + 5, y: curY, width: pillW, height: 14)
        let isAutoNonEn = sourceBadgeText.contains("🌐→") && !sourceBadgeText.contains("EN")
        let pillBg = isAutoNonEn
            ? UIColor(red: 5/255, green: 150/255, blue: 105/255, alpha: 0.96)
            : UIColor(red: 14/255, green: 116/255, blue: 144/255, alpha: 0.94)
        pillBg.setFill()
        UIBezierPath(roundedRect: pillRect, cornerRadius: 4.5).fill()

        NSAttributedString(
            string: pillText,
            attributes: [
                .font: pillFont,
                .foregroundColor: UIColor.white,
                .paragraphStyle: headerStyle
            ]
        ).draw(with: CGRect(x: pillRect.minX + 6, y: curY + 0.5, width: pillW - 10, height: 13), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)

        let metaText = Self.normalizeWrappableText("• \(displayMode.title) • \(routeBadgeText)")
        let metaX = pillRect.maxX + 5
        let metaW = max(24, (padX + contentW) - metaX)
        NSAttributedString(
            string: metaText,
            attributes: [
                .font: UIFont.systemFont(ofSize: 10.0, weight: .semibold),
                .foregroundColor: isPausedState
                    ? UIColor(red: 248/255, green: 113/255, blue: 113/255, alpha: 1.0)
                    : mutedColor,
                .shadow: shadow,
                .paragraphStyle: headerStyle
            ]
        ).draw(with: CGRect(x: metaX, y: curY + 1, width: metaW, height: 13), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        curY += 17

        // 2. Top Interactive Banner (PTT Vietnamese->Target OR Compact Word Lookup Card)
        let topBannerDrawn = computeTopBannerContent(contentW: contentW, logicalHeight: logical.height, bannerStyle: bannerParagraphStyle)
        if let banner = topBannerDrawn {
            let bannerRect = CGRect(x: padX, y: curY, width: contentW, height: banner.bannerH)
            let bannerPath = UIBezierPath(roundedRect: bannerRect, cornerRadius: 7)
            banner.bgColor.setFill()
            bannerPath.fill()
            if let border = banner.borderColor {
                border.setStroke()
                bannerPath.lineWidth = 1.0
                bannerPath.stroke()
            }

            let targetOpts: NSStringDrawingOptions = banner.titleTruncated ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : [.usesLineFragmentOrigin]
            banner.titleAttr.draw(with: CGRect(x: bannerRect.minX + banner.bannerPadX, y: bannerRect.minY + banner.bannerPadY, width: banner.innerW, height: banner.titleH), options: targetOpts, context: nil)

            if let sAttr = banner.subAttr, banner.subH > 0 {
                let subOpts: NSStringDrawingOptions = banner.subTruncated ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : [.usesLineFragmentOrigin]
                sAttr.draw(with: CGRect(x: bannerRect.minX + banner.bannerPadX, y: bannerRect.minY + banner.bannerPadY + banner.titleH + banner.interGap, width: banner.innerW, height: banner.subH), options: subOpts, context: nil)
            }
            curY += banner.bannerH + 5
        }

        var nextTargets: [DrawnTextHitTarget] = []

        // Fixed priorStartY prevents lower rows from jumping while active EN + VI hug tightly (no black gap between them)
        let bottomStrip = computeBottomQuickReplyStrip(
            contentW: contentW,
            logicalHeight: logical.height,
            hasTopBanner: topBannerDrawn != nil,
            isLightTheme: isLightTheme
        )
        let bottomReserve: CGFloat = bottomStrip.map { $0.stripH + 4 } ?? 0
        let snap = layoutSnapshot(for: logical)
        let bodyBottom = max(snap.priorStartY, logical.height - insets.bottom - bottomReserve)

        var activeEnActualBottom = snap.enSlotRect.minY
        if displayMode != .vietnameseOnly && snap.enSlotRect.height > 0 {
            let enFont = UIFont.systemFont(ofSize: currentFontSizePt, weight: .bold)
            let fittedEn = Self.fitTailText(
                activeEnText,
                font: enFont,
                maxWidth: snap.enSlotRect.width,
                maxHeight: snap.enSlotRect.height,
                paragraphStyle: bodyParagraphStyle
            )
            let enAttr = NSAttributedString(
                string: fittedEn,
                attributes: [
                    .font: enFont,
                    .foregroundColor: origColor,
                    .shadow: shadow,
                    .paragraphStyle: bodyParagraphStyle
                ]
            )
            let measuredEnH = ceil(enAttr.boundingRect(with: CGSize(width: snap.enSlotRect.width, height: snap.enSlotRect.height), options: [.usesLineFragmentOrigin], context: nil).height) + 1
            let drawEnH = min(snap.enSlotRect.height, measuredEnH)
            let drawEnRect = CGRect(x: snap.enSlotRect.minX, y: snap.enSlotRect.minY, width: snap.enSlotRect.width, height: drawEnH)
            let enDrawOpts: NSStringDrawingOptions = (measuredEnH > snap.enSlotRect.height) ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : [.usesLineFragmentOrigin]
            enAttr.draw(with: drawEnRect, options: enDrawOpts, context: nil)
            nextTargets.append(DrawnTextHitTarget(text: fittedEn, rect: drawEnRect, font: enFont, paragraphStyle: bodyParagraphStyle))
            activeEnActualBottom = drawEnRect.maxY
        }

        if displayMode != .originalOnly && snap.viSlotRect.height > 0 && !activeViText.isEmpty {
            let viSize = (displayMode == .vietnameseOnly) ? currentFontSizePt : max(currentFontSizePt - 2.0, 12)
            let viFont = UIFont.systemFont(ofSize: viSize, weight: .semibold)
            let compactViY = (displayMode == .bilingual) ? min(snap.viSlotRect.minY, activeEnActualBottom + 3) : snap.viSlotRect.minY
            let maxCompactViH = max(snap.viSlotRect.height, snap.dividerY - 3 - compactViY)
            let fittedVi = Self.fitTailText(
                (activeViIsDraft ? "🇻🇳 ✎ \(activeViText)" : "🇻🇳 \(activeViText)"),
                font: viFont,
                maxWidth: snap.viSlotRect.width,
                maxHeight: maxCompactViH,
                paragraphStyle: bodyParagraphStyle
            )
            let viAttr = NSAttributedString(
                string: fittedVi,
                attributes: [
                    .font: viFont,
                    .foregroundColor: viColor,
                    .shadow: shadow,
                    .paragraphStyle: bodyParagraphStyle
                ]
            )
            let measuredViH = ceil(viAttr.boundingRect(with: CGSize(width: snap.viSlotRect.width, height: maxCompactViH), options: [.usesLineFragmentOrigin], context: nil).height) + 1
            let viDrawOpts: NSStringDrawingOptions = (measuredViH > maxCompactViH) ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : [.usesLineFragmentOrigin]
            let viDrawRect = CGRect(x: snap.viSlotRect.minX, y: compactViY, width: snap.viSlotRect.width, height: maxCompactViH)
            viAttr.draw(with: viDrawRect, options: viDrawOpts, context: nil)
        }

        // Pack previous turns top-down tightly inside [snap.priorStartY, bodyBottom] without leaving black voids
        let isShowingLatestCommitted = (committedHistory.last?.orig == activeEnText)
        let priorPool = isShowingLatestCommitted ? Array(committedHistory.dropLast()) : committedHistory
        let smallOrigFont = UIFont.systemFont(ofSize: currentHistoryFontSizePt, weight: .medium)
        let smallViFont = UIFont.systemFont(ofSize: max(currentHistoryFontSizePt - 0.5, 10.5), weight: .regular)
        let priorParagraphStyle = Self.makeCaptionParagraphStyle(lineSpacing: 1.5)

        struct PreparedBlock {
            let orig: NSAttributedString?
            let origH: CGFloat
            let origClipped: Bool
            let vi: NSAttributedString?
            let viH: CGFloat
            let viClipped: Bool
            let totalH: CGFloat
        }

        var prepared: [PreparedBlock] = []
        var usedPriorH: CGFloat = 0
        let availPriorH = max(0, bodyBottom - snap.priorStartY)

        for entry in priorPool.reversed() {
            var oAttr: NSAttributedString?
            var oH: CGFloat = 0
            if displayMode != .vietnameseOnly {
                let a = NSAttributedString(
                    string: Self.normalizeWrappableText(entry.orig),
                    attributes: [
                        .font: smallOrigFont,
                        .foregroundColor: mutedColor.withAlphaComponent(0.92),
                        .shadow: shadow,
                        .paragraphStyle: priorParagraphStyle
                    ]
                )
                oH = ceil(a.boundingRect(with: CGSize(width: contentW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
                oAttr = a
            }
            var vAttr: NSAttributedString?
            var vH: CGFloat = 0
            if displayMode != .originalOnly && !entry.vi.isEmpty {
                let a = NSAttributedString(
                    string: Self.normalizeWrappableText("🇻🇳 \(entry.vi)"),
                    attributes: [
                        .font: smallViFont,
                        .foregroundColor: viColor.withAlphaComponent(0.86),
                        .shadow: shadow,
                        .paragraphStyle: priorParagraphStyle
                    ]
                )
                vH = ceil(a.boundingRect(with: CGSize(width: contentW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height) + 1
                vAttr = a
            }
            let blockH = oH + vH + 3
            let remaining = availPriorH - usedPriorH
            if blockH <= remaining {
                prepared.append(PreparedBlock(orig: oAttr, origH: oH, origClipped: false, vi: vAttr, viH: vH, viClipped: false, totalH: blockH))
                usedPriorH += blockH
                if prepared.count >= 5 { break }
            } else if remaining >= 20 {
                let clippedOrigH = min(oH, remaining)
                let remAfterOrig = max(0, remaining - clippedOrigH)
                let clippedViH = (remAfterOrig >= 14) ? min(vH, remAfterOrig) : 0
                prepared.append(PreparedBlock(
                    orig: oAttr,
                    origH: clippedOrigH,
                    origClipped: clippedOrigH < oH,
                    vi: clippedViH > 0 ? vAttr : nil,
                    viH: clippedViH,
                    viClipped: clippedViH > 0 && clippedViH < vH,
                    totalH: clippedOrigH + clippedViH
                ))
                break
            } else {
                break
            }
        }

        if !prepared.isEmpty && availPriorH > 0 {
            UIColor(red: 148/255, green: 163/255, blue: 184/255, alpha: 0.24).setFill()
            ctx.fill(CGRect(x: padX, y: snap.dividerY, width: contentW, height: 1))
        }

        var drawY = snap.priorStartY
        for block in prepared {
            if let oa = block.orig, block.origH > 0 {
                let rect = CGRect(x: padX, y: drawY, width: contentW, height: block.origH)
                let opts: NSStringDrawingOptions = block.origClipped ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : [.usesLineFragmentOrigin]
                oa.draw(with: rect, options: opts, context: nil)
                nextTargets.append(DrawnTextHitTarget(text: oa.string, rect: rect, font: smallOrigFont, paragraphStyle: priorParagraphStyle))
                drawY += block.origH
            }
            if let va = block.vi, block.viH > 0 {
                let opts: NSStringDrawingOptions = block.viClipped ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : [.usesLineFragmentOrigin]
                va.draw(with: CGRect(x: padX, y: drawY, width: contentW, height: block.viH), options: opts, context: nil)
                drawY += block.viH
            }
            drawY += 3
        }
        if let strip = bottomStrip {
            let stripRect = CGRect(
                x: padX,
                y: logical.height - insets.bottom - strip.stripH,
                width: contentW,
                height: strip.stripH
            )
            let stripPath = UIBezierPath(roundedRect: stripRect, cornerRadius: 7)
            strip.bgColor.setFill()
            stripPath.fill()
            strip.borderColor.setStroke()
            stripPath.lineWidth = 1.0
            stripPath.stroke()

            strip.line1Attr.draw(
                with: CGRect(x: stripRect.minX + strip.padX, y: stripRect.minY + strip.padY, width: strip.innerW, height: strip.line1H),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                context: nil
            )
            if let l2 = strip.line2Attr, strip.line2H > 0 {
                l2.draw(
                    with: CGRect(x: stripRect.minX + strip.padX, y: stripRect.minY + strip.padY + strip.line1H + 1.5, width: strip.innerW, height: strip.line2H),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    context: nil
                )
            }
        }
        if Thread.isMainThread {
            drawnOriginalTargets = nextTargets
        }
    }
}

final class PiPManager: NSObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    static let shared = PiPManager()

    private var pipController: AVPictureInPictureController?
    let contentVC = PiPCaptionContentViewController()
    let sampleView = SampleBufferContainerView()
    private weak var previewImageView: UIImageView?

    private var frameCounter: Int = 0
    private var lastEnqueuedPtsSec: Double = -0.001
    private var isPiPPlayingState = true
    private var heartbeatTimer: DispatchSourceTimer?

    var hasControlTimebase: Bool { sampleView.displayLayer.controlTimebase != nil }
    var isPiPActive: Bool { pipController?.isPictureInPictureActive ?? false }
    var isPiPAutoStartEnabled: Bool { pipController?.canStartPictureInPictureAutomaticallyFromInline ?? false }
    private var shouldKeepPiPAlive = false

    var onPiPStatusChanged: ((Bool) -> Void)?
    var onPiPPlayPauseToggled: ((Bool) -> Void)?
    var onPiPSkipToggled: ((Bool) -> Void)?
    var onPiPError: ((String) -> Void)?

    private override init() {
        super.init()
        sampleView.displayLayer.videoGravity = .resizeAspect
        contentVC.onStateUpdated = { [weak self] in
            self?.renderAndEnqueueFrame()
        }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleAppWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleAppDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func handleAppWillResignActive() {
        guard shouldKeepPiPAlive, let pip = pipController else { return }
        sampleView.ensureControlTimebase()
        if let tb = sampleView.displayLayer.controlTimebase {
            CMTimebaseSetRate(tb, rate: 1.0)
        }
        renderAndEnqueueFrame()
        pip.canStartPictureInPictureAutomaticallyFromInline = true
        pip.invalidatePlaybackState()
        if !pip.isPictureInPictureActive {
            pip.startPictureInPicture()
        }
    }

    @objc private func handleAppDidBecomeActive() {
        guard shouldKeepPiPAlive else { return }
        sampleView.ensureControlTimebase()
        if let tb = sampleView.displayLayer.controlTimebase {
            CMTimebaseSetRate(tb, rate: isPiPPlayingState ? 1.0 : 0.0)
        }
        renderAndEnqueueFrame()
        pipController?.invalidatePlaybackState()
    }

    func setupPiP(with hostContainer: UIView, previewImageView: UIImageView? = nil) {
        self.previewImageView = previewImageView
        sampleView.frame = hostContainer.bounds
        sampleView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if sampleView.superview !== hostContainer {
            sampleView.removeFromSuperview()
            hostContainer.insertSubview(sampleView, at: 0)
        }

        sampleView.ensureControlTimebase()
        renderAndEnqueueFrame()

        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: sampleView.displayLayer,
            playbackDelegate: self
        )
        pipController = AVPictureInPictureController(contentSource: source)
        pipController?.canStartPictureInPictureAutomaticallyFromInline = false
        // Hide ↺15 / ↻15 YouTube-style skip chrome cleanly while keeping ▶/⏸ interactive
        pipController?.requiresLinearPlayback = true
        pipController?.delegate = self
        pipController?.invalidatePlaybackState()
    }

    func setAutoStartEnabled(_ enabled: Bool) {
        pipController?.canStartPictureInPictureAutomaticallyFromInline = enabled
    }

    func setLinearPlayback(_ linear: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.pipController?.requiresLinearPlayback = linear
            self?.pipController?.invalidatePlaybackState()
        }
    }

    func setPlayingState(_ playing: Bool, updateBannerPaused: Bool = true) {
        isPiPPlayingState = playing
        if updateBannerPaused {
            contentVC.setPausedState(!playing)
        }
        pipController?.invalidatePlaybackState()
    }

    func startPiP() {
        shouldKeepPiPAlive = true
        sampleView.ensureControlTimebase()
        if let tb = sampleView.displayLayer.controlTimebase {
            CMTimebaseSetRate(tb, rate: 1.0)
        }
        renderAndEnqueueFrame()
        startHeartbeat()
        guard let pip = pipController else { return }
        pip.canStartPictureInPictureAutomaticallyFromInline = true
        pip.invalidatePlaybackState()
        if !pip.isPictureInPictureActive {
            pip.startPictureInPicture()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
            guard let self = self, self.shouldKeepPiPAlive, let p = self.pipController else { return }
            self.renderAndEnqueueFrame()
            p.invalidatePlaybackState()
            if !p.isPictureInPictureActive {
                p.startPictureInPicture()
            }
        }
    }

    func stopPiP() {
        shouldKeepPiPAlive = false
        stopHeartbeat()
        pipController?.canStartPictureInPictureAutomaticallyFromInline = false
        guard let pip = pipController, pip.isPictureInPictureActive else { return }
        pip.stopPictureInPicture()
    }

    private func startHeartbeat() {
        stopHeartbeat()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 6.0, repeating: 6.0)
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            if self.isPiPPlayingState, let tb = self.sampleView.ensureControlTimebase() {
                CMTimebaseSetRate(tb, rate: 1.0)
            }
            self.renderAndEnqueueFrame()
        }
        heartbeatTimer = timer
        timer.resume()
    }

    private func stopHeartbeat() {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
    }

    func renderAndEnqueueFrame() {
        if let imgView = previewImageView {
            imgView.image = contentVC.renderPreviewImage()
        }
        let tb = sampleView.ensureControlTimebase()
        if sampleView.displayLayer.status == .failed {
            sampleView.displayLayer.flush()
            lastEnqueuedPtsSec = -0.001
        }
        guard let pb = contentVC.renderPixelBuffer() else { return }
        frameCounter = (frameCounter + 1) % 60000
        let baseSec = tb.map { max(0.0, CMTimeGetSeconds(CMTimebaseGetTime($0))) } ?? 0.0
        let pts = max(lastEnqueuedPtsSec + 0.001, baseSec)
        lastEnqueuedPtsSec = pts
        if let sb = createSampleBuffer(from: pb, ptsSeconds: pts) {
            sampleView.displayLayer.enqueue(sb)
        }
    }

    private func createSampleBuffer(from pixelBuffer: CVPixelBuffer, ptsSeconds: Double) -> CMSampleBuffer? {
        var formatDesc: CMVideoFormatDescription?
        let status1 = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDesc
        )
        guard status1 == noErr, let desc = formatDesc else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 2),
            presentationTimeStamp: CMTime(seconds: ptsSeconds, preferredTimescale: 600),
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let status2 = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: desc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        guard status2 == noErr, let sb = sampleBuffer else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true),
           let rawDict = CFArrayGetValueAtIndex(attachments, 0) {
            let dict = Unmanaged<CFMutableDictionary>.fromOpaque(rawDict).takeUnretainedValue()
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sb
    }

    // MARK: - AVPictureInPictureControllerDelegate

    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        sampleView.ensureControlTimebase()
        renderAndEnqueueFrame()
        pictureInPictureController.invalidatePlaybackState()
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        renderAndEnqueueFrame()
        pictureInPictureController.invalidatePlaybackState()
        onPiPStatusChanged?(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        renderAndEnqueueFrame()
        pictureInPictureController.invalidatePlaybackState()
        onPiPStatusChanged?(false)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.onPiPError?(error.localizedDescription)
        }
    }

    // MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        isPiPPlayingState = playing
        DispatchQueue.main.async { [weak self] in
            self?.onPiPPlayPauseToggled?(playing)
            self?.pipController?.invalidatePlaybackState()
        }
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        return CMTimeRange(start: .zero, duration: CMTime(seconds: 3600, preferredTimescale: 600))
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        return !isPiPPlayingState
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        DispatchQueue.main.async { [weak self] in
            self?.renderAndEnqueueFrame()
            self?.pipController?.invalidatePlaybackState()
        }
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        let isForward = skipInterval.seconds >= 0
        DispatchQueue.main.async { [weak self] in
            self?.onPiPSkipToggled?(isForward)
        }
        completionHandler()
    }
}
