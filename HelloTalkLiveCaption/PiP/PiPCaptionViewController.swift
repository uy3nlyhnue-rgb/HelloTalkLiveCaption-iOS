import UIKit
import AVKit
import CoreMedia
import CoreVideo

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

/// Layer-backed view hosting AVSampleBufferDisplayLayer for iOS Picture-in-Picture
/// with interactive playback/skip overlay buttons right inside the floating PiP window.
final class SampleBufferContainerView: UIView {
    override class var layerClass: AnyClass {
        return AVSampleBufferDisplayLayer.self
    }

    var displayLayer: AVSampleBufferDisplayLayer {
        return layer as! AVSampleBufferDisplayLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        displayLayer.backgroundColor = UIColor.clear.cgColor
        displayLayer.isOpaque = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        isOpaque = false
        displayLayer.backgroundColor = UIColor.clear.cgColor
        displayLayer.isOpaque = false
    }
}

/// Renders HelloTalk Voice Room "CC" Live Caption cards into 2x Retina BGRA pixel buffers
/// with 0%..100% alpha transparency and up to 4 stacked recent turns in Large preset.
final class PiPCaptionContentViewController: UIViewController {

    private struct CaptionEntry {
        let orig: String
        var vi: String
    }

    private(set) var routeBadgeText = "🎧 Sẵn sàng"
    private(set) var sourceBadgeText = "🇺🇸 EN"
    private var committedHistory: [CaptionEntry] = []
    private(set) var activeEnText = "HelloTalk Live Caption"
    private(set) var activeViText = "Sẵn sàng nghe & dịch tiếng Việt..."
    private(set) var quickReplyText = ""
    private(set) var pttStatusText = ""
    private(set) var pttPhoneticText = ""
    private(set) var isPttActiveBanner = false

    private(set) var displayMode: CaptionDisplayMode = .bilingual
    var isTranslateVisible: Bool { displayMode != .originalOnly }
    private(set) var isPausedState = false
    private(set) var currentThemeIndex = 0
    private(set) var currentOpacity: CGFloat = 0.72
    private(set) var currentSizePreset = 1
    private(set) var currentFontSizePt: CGFloat = 17

    var onStateUpdated: (() -> Void)?

    static func sizeForPreset(_ preset: Int) -> CGSize {
        switch preset {
        case 0: return CGSize(width: 400, height: 140) // Nhỏ
        case 2: return CGSize(width: 460, height: 248) // Lớn (gọn đẹp không che app, dồn sát đáy)
        default: return CGSize(width: 440, height: 192) // Vừa
        }
    }

    static func clampOpacity(_ opacity: CGFloat) -> CGFloat {
        min(max(opacity, 0.0), 1.0)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = Self.sizeForPreset(currentSizePreset)
        view.backgroundColor = .clear
    }

    func applyTheme(_ themeIndex: Int) {
        currentThemeIndex = themeIndex
        DispatchQueue.main.async { [weak self] in
            self?.onStateUpdated?()
        }
    }

    func applyOpacity(_ opacity: CGFloat) {
        currentOpacity = Self.clampOpacity(opacity)
        DispatchQueue.main.async { [weak self] in
            self?.onStateUpdated?()
        }
    }

    func applySizePreset(_ preset: Int) {
        currentSizePreset = min(max(preset, 0), 2)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.preferredContentSize = Self.sizeForPreset(self.currentSizePreset)
            self.onStateUpdated?()
        }
    }

    func setDisplayMode(_ mode: CaptionDisplayMode) {
        displayMode = mode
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
            self?.onStateUpdated?()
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

    func applyFontSize(_ sizePt: CGFloat) {
        currentFontSizePt = min(max(sizePt, 14), 28)
        DispatchQueue.main.async { [weak self] in
            self?.onStateUpdated?()
        }
    }

    func updateActiveCaption(english: String, vietnamese: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if !english.isEmpty { self.activeEnText = english }
            if !vietnamese.isEmpty { self.activeViText = vietnamese }
            if !english.isEmpty,
               let idx = self.committedHistory.lastIndex(where: { $0.orig == english }),
               !vietnamese.isEmpty {
                self.committedHistory[idx].vi = vietnamese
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
            self.onStateUpdated?()
        }
    }

    func updateVietnamesePttState(isListening: Bool, spokenText: String?, translatedTarget: String?, phoneticGuide: String? = nil) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.isPttActiveBanner = isListening
            if isListening {
                let preview = (spokenText?.isEmpty == false) ? "\"\(spokenText!)\"" : "Đang nghe tiếng Việt (ngừng 1.8s tự dịch)..."
                self.pttStatusText = "🔴 NÓI VIỆT: \(preview)"
                self.pttPhoneticText = ""
            } else if let target = translatedTarget, !target.isEmpty {
                self.pttStatusText = "💬 ĐỌC: \(target)"
                self.pttPhoneticText = phoneticGuide?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            } else {
                self.pttStatusText = ""
                self.pttPhoneticText = ""
            }
            self.onStateUpdated?()
        }
    }

    func resetDisplay() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.committedHistory.removeAll()
            self.activeEnText = "Đang lắng nghe..."
            self.activeViText = "Bản dịch tiếng Việt sẽ hiện ở đây"
            self.quickReplyText = ""
            self.pttStatusText = ""
            self.pttPhoneticText = ""
            self.isPttActiveBanner = false
            self.onStateUpdated?()
        }
    }

    func updateQuickReplyHint(_ reply: QuickReply?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let r = reply {
                self.quickReplyText = "💡 \"\(r.english)\" • \(r.vietnamese)"
            } else {
                self.quickReplyText = ""
            }
            self.onStateUpdated?()
        }
    }

    private func captionTextShadow() -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.92)
        shadow.shadowOffset = CGSize(width: 0, height: 1)
        shadow.shadowBlurRadius = 2.5
        return shadow
    }

    /// Renders HelloTalk-styled translucent CC card into an IOSurface-backed BGRA CVPixelBuffer.
    func renderPixelBuffer() -> CVPixelBuffer? {
        let logical = Self.sizeForPreset(currentSizePreset)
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

        let alpha = Self.clampOpacity(currentOpacity)
        ctx.clear(CGRect(origin: .zero, size: logical))

        let bgColor: UIColor
        let origColor: UIColor
        let viColor: UIColor
        switch currentThemeIndex % 4 {
        case 1:
            bgColor = UIColor(red: 12/255, green: 16/255, blue: 26/255, alpha: alpha)
            origColor = UIColor(red: 253/255, green: 224/255, blue: 71/255, alpha: 1.0)
            viColor = UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 1.0)
        case 2:
            bgColor = UIColor(white: 0.04, alpha: alpha)
            origColor = .white
            viColor = UIColor(red: 103/255, green: 232/255, blue: 249/255, alpha: 1.0)
        case 3:
            bgColor = UIColor(red: 8/255, green: 11/255, blue: 18/255, alpha: alpha)
            origColor = .white
            viColor = UIColor(red: 253/255, green: 224/255, blue: 71/255, alpha: 1.0)
        default:
            bgColor = UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: alpha)
            origColor = .white
            viColor = UIColor(red: 56/255, green: 189/255, blue: 248/255, alpha: 1.0)
        }

        if alpha > 0.01 {
            bgColor.setFill()
            ctx.fill(CGRect(origin: .zero, size: logical))
        }

        let htBlue = UIColor(red: 29/255, green: 155/255, blue: 240/255, alpha: max(0.35, alpha))
        htBlue.setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: logical.width, height: 2))

        let shadow = captionTextShadow()
        let padX: CGFloat = 12
        let contentW = logical.width - padX * 2
        var curY: CGFloat = 6

        // 1. HelloTalk "CC" Pill + Language Pair + Audio Telemetry
        let ccRect = CGRect(x: padX, y: curY, width: 22, height: 15)
        let ccPath = UIBezierPath(roundedRect: ccRect, cornerRadius: 4)
        (isPausedState ? UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.95) : UIColor(red: 29/255, green: 155/255, blue: 240/255, alpha: 0.95)).setFill()
        ccPath.fill()

        let ccStyle = NSMutableParagraphStyle()
        ccStyle.alignment = .center
        NSAttributedString(
            string: isPausedState ? "⏸" : "CC",
            attributes: [
                .font: UIFont.systemFont(ofSize: 9.5, weight: .heavy),
                .foregroundColor: UIColor.white,
                .paragraphStyle: ccStyle
            ]
        ).draw(in: CGRect(x: ccRect.minX, y: ccRect.minY + 1.5, width: ccRect.width, height: 13))

        let statusText = "\(sourceBadgeText)⇄🇻🇳 • \(displayMode.title) • \(routeBadgeText)"
        NSAttributedString(
            string: statusText,
            attributes: [
                .font: UIFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: isPausedState
                    ? UIColor(red: 248/255, green: 113/255, blue: 113/255, alpha: 1.0)
                    : UIColor(red: 203/255, green: 213/255, blue: 225/255, alpha: 1.0),
                .shadow: shadow
            ]
        ).draw(with: CGRect(x: ccRect.maxX + 6, y: curY + 1, width: contentW - 28, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        curY += 18

        // 2. Active Vietnamese PTT Banner (clean 1-line listening OR 2-line ĐỌC + Phiên âm)
        if !pttStatusText.isEmpty {
            let hasPhonetic = !pttPhoneticText.isEmpty && !isPttActiveBanner
            let bannerH: CGFloat = hasPhonetic ? 38 : 23
            let bannerBg = isPttActiveBanner
                ? UIColor(red: 220/255, green: 38/255, blue: 38/255, alpha: 0.95)
                : UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.94)
            let bannerRect = CGRect(x: padX, y: curY, width: contentW, height: bannerH)
            bannerBg.setFill()
            UIBezierPath(roundedRect: bannerRect, cornerRadius: 6).fill()

            NSAttributedString(
                string: pttStatusText,
                attributes: [
                    .font: UIFont.systemFont(ofSize: 11.5, weight: .bold),
                    .foregroundColor: UIColor.white
                ]
            ).draw(with: CGRect(x: bannerRect.minX + 8, y: bannerRect.minY + 3, width: bannerRect.width - 16, height: 16), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)

            if hasPhonetic {
                NSAttributedString(
                    string: "🗣 Đọc: \(pttPhoneticText)",
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 10.5, weight: .semibold),
                        .foregroundColor: UIColor(red: 254/255, green: 240/255, blue: 138/255, alpha: 1.0)
                    ]
                ).draw(with: CGRect(x: bannerRect.minX + 8, y: bannerRect.minY + 19, width: bannerRect.width - 16, height: 16), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            }
            curY += bannerH + 5
        }

        let bodyTop = curY
        let footerH: CGFloat = 19
        let bodyBottom = logical.height - footerH - 5
        let totalAvailH = max(40, bodyBottom - bodyTop)

        // 3. Measure Active Live Turn first so it sits flush at bottom (zero black void!)
        let maxActiveOrigH = (displayMode == .bilingual) ? (totalAvailH * 0.38) : (totalAvailH * 0.65)
        let maxActiveViH = (displayMode == .vietnameseOnly) ? (totalAvailH * 0.65) : (totalAvailH * 0.36)

        var enAttr: NSAttributedString?
        var enDrawH: CGFloat = 0
        if displayMode != .vietnameseOnly {
            let attr = NSAttributedString(
                string: activeEnText,
                attributes: [
                    .font: UIFont.systemFont(ofSize: currentFontSizePt, weight: .bold),
                    .foregroundColor: origColor,
                    .shadow: shadow
                ]
            )
            let b = attr.boundingRect(with: CGSize(width: contentW, height: maxActiveOrigH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            enDrawH = ceil(b.height) + 2
            enAttr = attr
        }

        var viAttr: NSAttributedString?
        var viDrawH: CGFloat = 0
        if displayMode != .originalOnly && !activeViText.isEmpty {
            let viSize = (displayMode == .vietnameseOnly) ? currentFontSizePt : max(currentFontSizePt - 2.0, 12)
            let attr = NSAttributedString(
                string: "🇻🇳 \(activeViText)",
                attributes: [
                    .font: UIFont.systemFont(ofSize: viSize, weight: .semibold),
                    .foregroundColor: viColor,
                    .shadow: shadow
                ]
            )
            let b = attr.boundingRect(with: CGSize(width: contentW, height: maxActiveViH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            viDrawH = ceil(b.height) + 2
            viAttr = attr
        }

        let activeGap: CGFloat = (enDrawH > 0 && viDrawH > 0) ? 2 : 0
        let activeTotalH = enDrawH + activeGap + viDrawH
        let activeTop = max(bodyTop, bodyBottom - activeTotalH)

        // 4. Pack previous turns bottom-up cleanly inside [bodyTop, activeTop - 5] without clipping glyphs
        let isShowingLatestCommitted = (committedHistory.last?.orig == activeEnText)
        let priorPool = isShowingLatestCommitted ? Array(committedHistory.dropLast()) : committedHistory
        let smallOrigFont = UIFont.systemFont(ofSize: min(max(currentFontSizePt - 5.0, 11), 15), weight: .medium)
        let smallViFont = UIFont.systemFont(ofSize: min(max(currentFontSizePt - 5.5, 10.5), 14.5), weight: .regular)

        struct PreparedBlock {
            let orig: NSAttributedString?
            let origH: CGFloat
            let vi: NSAttributedString?
            let viH: CGFloat
            let totalH: CGFloat
        }

        var prepared: [PreparedBlock] = []
        var usedPriorH: CGFloat = 0
        let availPriorH = max(0, activeTop - 5 - bodyTop)

        for entry in priorPool.reversed() {
            var oAttr: NSAttributedString?
            var oH: CGFloat = 0
            if displayMode != .vietnameseOnly {
                let a = NSAttributedString(
                    string: entry.orig,
                    attributes: [
                        .font: smallOrigFont,
                        .foregroundColor: UIColor(red: 203/255, green: 213/255, blue: 225/255, alpha: 0.90),
                        .shadow: shadow
                    ]
                )
                oH = ceil(a.boundingRect(with: CGSize(width: contentW, height: 42), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil).height) + 1
                oAttr = a
            }
            var vAttr: NSAttributedString?
            var vH: CGFloat = 0
            if displayMode != .originalOnly && !entry.vi.isEmpty {
                let a = NSAttributedString(
                    string: "🇻🇳 \(entry.vi)",
                    attributes: [
                        .font: smallViFont,
                        .foregroundColor: viColor.withAlphaComponent(0.86),
                        .shadow: shadow
                    ]
                )
                vH = ceil(a.boundingRect(with: CGSize(width: contentW, height: 40), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil).height) + 1
                vAttr = a
            }
            let blockH = oH + vH + 3
            guard usedPriorH + blockH <= availPriorH else { break }
            prepared.append(PreparedBlock(orig: oAttr, origH: oH, vi: vAttr, viH: vH, totalH: blockH))
            usedPriorH += blockH
            if prepared.count >= 5 { break }
        }

        // Draw fitted prior turns anchored right above activeTop so zero empty gap sits above or below
        var drawY = max(bodyTop, activeTop - 4 - usedPriorH)
        for block in prepared.reversed() {
            if let oa = block.orig {
                oa.draw(with: CGRect(x: padX, y: drawY, width: contentW, height: block.origH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                drawY += block.origH
            }
            if let va = block.vi {
                va.draw(with: CGRect(x: padX, y: drawY, width: contentW, height: block.viH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                drawY += block.viH
            }
            drawY += 3
        }

        // Draw Active Live Turn anchored at bodyBottom
        var actY = activeTop
        if let ea = enAttr {
            ea.draw(with: CGRect(x: padX, y: actY, width: contentW, height: enDrawH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            actY += enDrawH + activeGap
        }
        if let va = viAttr {
            va.draw(with: CGRect(x: padX, y: actY, width: contentW, height: viDrawH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }

        // 5. Interactive Footer Bar (Alpha scales cleanly with slider down to 0%)
        let legendRect = CGRect(x: 0, y: logical.height - footerH, width: logical.width, height: footerH)
        if alpha > 0.02 {
            UIColor(red: 10/255, green: 15/255, blue: 28/255, alpha: min(0.82, alpha * 0.90)).setFill()
            ctx.fill(legendRect)
        }

        let pStyle = NSMutableParagraphStyle()
        pStyle.alignment = .center
        let legendStr = isPttActiveBanner
            ? "↺15 Làm mới Mic   •   ▶/⏸ Dừng   •   ↻15 ⏹ DỊCH NGAY"
            : "↺15 Làm mới Mic   •   ▶/⏸ Dừng   •   ↻15 🎙 Nói Việt"
        NSAttributedString(
            string: legendStr,
            attributes: [
                .font: UIFont.systemFont(ofSize: 10.5, weight: .bold),
                .foregroundColor: isPttActiveBanner
                    ? UIColor(red: 248/255, green: 113/255, blue: 113/255, alpha: 1.0)
                    : UIColor(red: 125/255, green: 211/255, blue: 252/255, alpha: 0.98),
                .paragraphStyle: pStyle,
                .shadow: shadow
            ]
        ).draw(with: legendRect.insetBy(dx: 8, dy: 2.5), options: [.usesLineFragmentOrigin], context: nil)

        return pb
    }
}

final class PiPManager: NSObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    static let shared = PiPManager()

    private var pipController: AVPictureInPictureController?
    let contentVC = PiPCaptionContentViewController()
    let sampleView = SampleBufferContainerView()

    private var frameCounter: Int = 0
    private var isPiPPlayingState = true
    private var heartbeatTimer: DispatchSourceTimer?

    var onPiPStatusChanged: ((Bool) -> Void)?
    var onPiPPlayPauseToggled: ((Bool) -> Void)?
    var onPiPSkipBackward: (() -> Void)? // ↺15 -> Làm mới Mic
    var onPiPSkipForward: (() -> Void)?  // ↻15 -> 🎙 Nói Việt

    private override init() {
        super.init()
        sampleView.displayLayer.videoGravity = .resizeAspect
        contentVC.onStateUpdated = { [weak self] in
            self?.renderAndEnqueueFrame()
        }
    }

    func setupPiP(with hostContainer: UIView) {
        sampleView.frame = hostContainer.bounds
        sampleView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if sampleView.superview !== hostContainer {
            sampleView.removeFromSuperview()
            hostContainer.addSubview(sampleView)
        }

        renderAndEnqueueFrame()

        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: sampleView.displayLayer,
            playbackDelegate: self
        )
        pipController = AVPictureInPictureController(contentSource: source)
        pipController?.canStartPictureInPictureAutomaticallyFromInline = true
        pipController?.requiresLinearPlayback = false
        pipController?.delegate = self
    }

    func setPlayingState(_ playing: Bool) {
        isPiPPlayingState = playing
        contentVC.setPausedState(!playing)
        pipController?.invalidatePlaybackState()
    }

    func startPiP() {
        renderAndEnqueueFrame()
        startHeartbeat()
        guard let pip = pipController else { return }
        if !pip.isPictureInPictureActive {
            pip.startPictureInPicture()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
            guard let self = self, let p = self.pipController, !p.isPictureInPictureActive else { return }
            self.renderAndEnqueueFrame()
            p.startPictureInPicture()
        }
    }

    func stopPiP() {
        stopHeartbeat()
        guard let pip = pipController, pip.isPictureInPictureActive else { return }
        pip.stopPictureInPicture()
    }

    private func startHeartbeat() {
        stopHeartbeat()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 12.0, repeating: 12.0)
        timer.setEventHandler { [weak self] in
            self?.renderAndEnqueueFrame()
        }
        heartbeatTimer = timer
        timer.resume()
    }

    private func stopHeartbeat() {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
    }

    func renderAndEnqueueFrame() {
        if sampleView.displayLayer.status == .failed {
            sampleView.displayLayer.flush()
        }
        guard let pb = contentVC.renderPixelBuffer() else { return }
        frameCounter = (frameCounter + 1) % 60000
        let pts = 1800.0 + Double(frameCounter) * 0.01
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

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        renderAndEnqueueFrame()
        onPiPStatusChanged?(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        renderAndEnqueueFrame()
        onPiPStatusChanged?(false)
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
        }
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        let secs = CMTimeGetSeconds(skipInterval)
        DispatchQueue.main.async { [weak self] in
            if secs < 0 {
                self?.onPiPSkipBackward?()
            } else {
                self?.onPiPSkipForward?()
            }
            self?.pipController?.invalidatePlaybackState()
            completionHandler()
        }
    }
}
