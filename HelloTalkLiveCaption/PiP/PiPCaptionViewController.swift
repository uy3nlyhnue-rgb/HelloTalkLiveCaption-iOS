import UIKit
import AVKit
import CoreMedia
import CoreVideo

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

/// Holds caption display state & renders ultra-crisp 2x Retina bitmap frames
/// for both the in-app preview and the floating AVSampleBufferDisplayLayer PiP window.
final class PiPCaptionContentViewController: UIViewController {

    private(set) var routeBadgeText = "🎧 Sẵn sàng"
    private(set) var prevEnText = ""
    private(set) var prevViText = ""
    private(set) var activeEnText = "HelloTalk Live Caption"
    private(set) var activeViText = "Sẵn sàng nghe & dịch tiếng Việt..."
    private(set) var quickReplyText = ""
    private(set) var pttStatusText = ""
    private(set) var isPttActiveBanner = false

    private(set) var isTranslateVisible = true
    private(set) var isPausedState = false
    private var hasPrevVi = false
    private(set) var currentThemeIndex = 0
    private(set) var currentOpacity: CGFloat = 0.82
    private(set) var currentSizePreset = 1
    private(set) var currentFontSizePt: CGFloat = 18

    var onStateUpdated: (() -> Void)?

    static func sizeForPreset(_ preset: Int) -> CGSize {
        switch preset {
        case 0: return CGSize(width: 400, height: 156) // Nhỏ (Compact)
        case 2: return CGSize(width: 460, height: 292) // Lớn (Expanded)
        default: return CGSize(width: 440, height: 220) // Vừa (Default)
        }
    }

    static func clampOpacity(_ opacity: CGFloat) -> CGFloat {
        min(max(opacity, 0.20), 1.0)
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

    func setTranslateVisible(_ visible: Bool) {
        isTranslateVisible = visible
        DispatchQueue.main.async { [weak self] in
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
            self.onStateUpdated?()
        }
    }

    func pushCommittedSentence(english: String, vietnamese: String, previousEn: String?, previousVi: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let pEn = previousEn, !pEn.isEmpty {
                self.prevEnText = pEn
                let pVi = previousVi ?? ""
                self.hasPrevVi = !pVi.isEmpty
                self.prevViText = pVi
            }
            self.activeEnText = english
            self.activeViText = vietnamese
            self.onStateUpdated?()
        }
    }

    func updateVietnamesePttState(isListening: Bool, spokenText: String?, translatedTarget: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.isPttActiveBanner = isListening
            if isListening {
                let preview = (spokenText?.isEmpty == false) ? "\"\(spokenText!)\"" : "Hãy nói tiếng Việt..."
                self.pttStatusText = "🔴 ĐANG NGHE VIỆT (chạm ↻15 để dịch): \(preview)"
            } else if let target = translatedTarget, !target.isEmpty {
                self.pttStatusText = "💬 ĐỌC: \(target)"
            } else {
                self.pttStatusText = ""
            }
            self.onStateUpdated?()
        }
    }

    func resetDisplay() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.hasPrevVi = false
            self.prevEnText = ""
            self.prevViText = ""
            self.activeEnText = "Đang lắng nghe..."
            self.activeViText = "Bản dịch tiếng Việt sẽ hiện ở đây"
            self.quickReplyText = ""
            self.pttStatusText = ""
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

    /// Renders the current bilingual caption layout into an IOSurface-backed BGRA CVPixelBuffer.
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

        // Flip to UIKit top-left coordinate system and scale 2x for crisp text
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 2.0, y: -2.0)

        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        let alpha = Self.clampOpacity(currentOpacity)
        ctx.clear(CGRect(origin: .zero, size: logical))

        let bgColor: UIColor
        let enColor: UIColor
        switch currentThemeIndex % 4 {
        case 1: // Netflix Yellow EN
            bgColor = UIColor(white: 0.04, alpha: alpha)
            enColor = UIColor(red: 255/255, green: 224/255, blue: 130/255, alpha: 1.0)
        case 2: // Deep Navy Slate Translucent
            bgColor = UIColor(red: 16/255, green: 26/255, blue: 38/255, alpha: alpha * 0.90)
            enColor = .white
        case 3: // High Contrast Charcoal
            bgColor = UIColor(red: 8/255, green: 8/255, blue: 8/255, alpha: min(1.0, alpha + 0.12))
            enColor = .white
        default: // Translucent Dark Backdrop
            bgColor = UIColor(red: 14/255, green: 16/255, blue: 20/255, alpha: alpha)
            enColor = .white
        }

        bgColor.setFill()
        ctx.fill(CGRect(origin: .zero, size: logical))

        let padX: CGFloat = 14
        let contentW = logical.width - padX * 2
        var curY: CGFloat = 8

        // 1. Header Status Badge (Paused/Recording/Route)
        let pauseTag = isPausedState ? "⏸ TẠM DỪNG • " : ""
        let headerStr = NSAttributedString(
            string: "\(pauseTag)\(routeBadgeText)",
            attributes: [
                .font: UIFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: isPausedState
                    ? UIColor(red: 255/255, green: 138/255, blue: 128/255, alpha: 1.0)
                    : UIColor(white: 0.72, alpha: 1.0)
            ]
        )
        headerStr.draw(with: CGRect(x: padX, y: curY, width: contentW, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        curY += 17

        // 2. Active Vietnamese Push-to-Speak Banner (if active or translated!)
        if !pttStatusText.isEmpty {
            let bannerBg = isPttActiveBanner
                ? UIColor(red: 198/255, green: 40/255, blue: 40/255, alpha: 0.95)
                : UIColor(red: 46/255, green: 125/255, blue: 50/255, alpha: 0.92)
            let bannerRect = CGRect(x: padX, y: curY, width: contentW, height: 22)
            let path = UIBezierPath(roundedRect: bannerRect, cornerRadius: 6)
            bannerBg.setFill()
            path.fill()

            let pttAttr = NSAttributedString(
                string: pttStatusText,
                attributes: [
                    .font: UIFont.systemFont(ofSize: 12, weight: .bold),
                    .foregroundColor: UIColor(red: 255/255, green: 245/255, blue: 157/255, alpha: 1.0)
                ]
            )
            pttAttr.draw(with: bannerRect.insetBy(dx: 8, dy: 3), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            curY += 25
        } else if !prevEnText.isEmpty && currentSizePreset >= 1 {
            let pEnAttr = NSAttributedString(
                string: prevEnText,
                attributes: [
                    .font: UIFont.systemFont(ofSize: max(currentFontSizePt - 5, 11), weight: .regular),
                    .foregroundColor: UIColor(white: 0.68, alpha: 1.0)
                ]
            )
            pEnAttr.draw(with: CGRect(x: padX, y: curY, width: contentW, height: 16), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            curY += 17

            if isTranslateVisible && hasPrevVi && !prevViText.isEmpty && currentSizePreset == 2 {
                let pViAttr = NSAttributedString(
                    string: prevViText,
                    attributes: [
                        .font: UIFont.systemFont(ofSize: max(currentFontSizePt - 6, 10), weight: .regular),
                        .foregroundColor: UIColor(red: 128/255, green: 222/255, blue: 234/255, alpha: 0.85)
                    ]
                )
                pViAttr.draw(with: CGRect(x: padX, y: curY, width: contentW, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                curY += 16
            }
        }

        let footerH: CGFloat = 20
        let remainingH = max(40, logical.height - curY - footerH - 6)
        let enBoxH = isTranslateVisible ? (remainingH * 0.48) : remainingH

        // 3. Active Foreign Speech Text
        let enAttr = NSAttributedString(
            string: activeEnText,
            attributes: [
                .font: UIFont.systemFont(ofSize: currentFontSizePt, weight: .bold),
                .foregroundColor: enColor
            ]
        )
        let enBound = enAttr.boundingRect(with: CGSize(width: contentW, height: enBoxH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        enAttr.draw(with: CGRect(x: padX, y: curY, width: contentW, height: min(enBoxH, ceil(enBound.height) + 2)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        curY += min(enBoxH, ceil(enBound.height) + 4) + 2

        // 4. Active Vietnamese Translation
        if isTranslateVisible && !activeViText.isEmpty {
            let viAvail = max(18, logical.height - curY - footerH - 4)
            let viAttr = NSAttributedString(
                string: activeViText,
                attributes: [
                    .font: UIFont.systemFont(ofSize: max(currentFontSizePt - 2, 12), weight: .medium),
                    .foregroundColor: UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)
                ]
            )
            viAttr.draw(with: CGRect(x: padX, y: curY, width: contentW, height: viAvail), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }

        // 5. Interactive PiP Button Legend Bar (Aligned with Apple's 3 PiP overlay buttons: ↺15 | ▶/⏸ | ↻15)
        let legendRect = CGRect(x: 0, y: logical.height - footerH, width: logical.width, height: footerH)
        UIColor(white: 0.0, alpha: 0.55).setFill()
        ctx.fill(legendRect)

        let pStyle = NSMutableParagraphStyle()
        pStyle.alignment = .center
        let legendStr = isPttActiveBanner
            ? "↺15 Làm mới Mic   •   ▶/⏸ Dừng dịch   •   ↻15 ⏹ DỊCH NGAY"
            : "↺15 Làm mới Mic   •   ▶/⏸ Dừng dịch   •   ↻15 🎙 Nói Việt"
        let legendAttr = NSAttributedString(
            string: legendStr,
            attributes: [
                .font: UIFont.systemFont(ofSize: 10.5, weight: .bold),
                .foregroundColor: isPttActiveBanner
                    ? UIColor(red: 255/255, green: 138/255, blue: 128/255, alpha: 1.0)
                    : UIColor(red: 255/255, green: 224/255, blue: 130/255, alpha: 0.95),
                .paragraphStyle: pStyle
            ]
        )
        legendAttr.draw(with: legendRect.insetBy(dx: 8, dy: 3), options: [.usesLineFragmentOrigin], context: nil)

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
        guard let pip = pipController, pip.isPictureInPictureActive else { return }
        pip.stopPictureInPicture()
    }

    func renderAndEnqueueFrame() {
        if sampleView.displayLayer.status == .failed {
            sampleView.displayLayer.flush()
        }
        guard let pb = contentVC.renderPixelBuffer() else { return }
        // Keep PTS near middle of [0..3600s] so both ↺15 and ↻15 skip buttons stay enabled!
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
