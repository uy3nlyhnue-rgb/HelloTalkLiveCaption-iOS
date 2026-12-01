import UIKit
import AVKit

/// Floating Picture-in-Picture content controller for iPhone 14 Plus (iOS 15+).
final class PiPCaptionContentViewController: AVPictureInPictureVideoCallViewController {

    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))

    private let mainStack: UIStackView = {
        let s = UIStackView()
        s.axis = .vertical
        s.spacing = 4
        s.alignment = .fill
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let statusHeaderLabel: UILabel = {
        let l = UILabel()
        l.textColor = UIColor(white: 0.65, alpha: 1.0)
        l.font = UIFont.systemFont(ofSize: 10, weight: .semibold)
        l.text = "🎧 Sẵn sàng"
        l.numberOfLines = 1
        return l
    }()

    private let prevEnLabel: UILabel = {
        let l = UILabel()
        l.textColor = UIColor(white: 0.72, alpha: 1.0)
        l.font = UIFont.systemFont(ofSize: 13, weight: .regular)
        l.numberOfLines = 1
        l.lineBreakMode = .byTruncatingTail
        l.isHidden = true
        return l
    }()

    private let prevViLabel: UILabel = {
        let l = UILabel()
        l.textColor = UIColor(red: 128/255, green: 222/255, blue: 234/255, alpha: 0.85)
        l.font = UIFont.systemFont(ofSize: 12, weight: .regular)
        l.numberOfLines = 1
        l.lineBreakMode = .byTruncatingTail
        l.isHidden = true
        return l
    }()

    private let activeEnLabel: UILabel = {
        let l = UILabel()
        l.textColor = .white
        l.font = UIFont.systemFont(ofSize: 18, weight: .bold)
        l.numberOfLines = 2
        l.text = "HelloTalk Live Caption"
        l.adjustsFontSizeToFitWidth = true
        l.minimumScaleFactor = 0.72
        return l
    }()

    private let activeViLabel: UILabel = {
        let l = UILabel()
        l.textColor = UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)
        l.font = UIFont.systemFont(ofSize: 16, weight: .medium)
        l.numberOfLines = 2
        l.text = "Sẵn sàng nghe & dịch tiếng Việt..."
        l.adjustsFontSizeToFitWidth = true
        l.minimumScaleFactor = 0.72
        return l
    }()

    private let quickReplyBanner: UILabel = {
        let l = UILabel()
        l.textColor = UIColor(red: 255/255, green: 224/255, blue: 130/255, alpha: 1.0)
        l.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        l.numberOfLines = 1
        l.lineBreakMode = .byTruncatingTail
        l.isHidden = true
        return l
    }()

    private var isTranslateVisible = true
    private var hasPrevVi = false

    override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = CGSize(width: 440, height: 208)
        view.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        view.layer.cornerRadius = 16
        view.layer.masksToBounds = true

        blurView.frame = view.bounds
        blurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(blurView)

        [statusHeaderLabel, prevEnLabel, prevViLabel, activeEnLabel, activeViLabel, quickReplyBanner].forEach {
            mainStack.addArrangedSubview($0)
        }
        view.addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            mainStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            mainStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            mainStack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -8)
        ])
    }

    func applyTheme(_ themeIndex: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            switch themeIndex % 4 {
            case 1: // Netflix Style (Yellow EN)
                self.view.backgroundColor = UIColor.black.withAlphaComponent(0.88)
                self.blurView.alpha = 0.4
                self.activeEnLabel.textColor = UIColor(red: 255/255, green: 224/255, blue: 130/255, alpha: 1.0)
            case 2: // Cinema Translucent 45%
                self.view.backgroundColor = UIColor.black.withAlphaComponent(0.42)
                self.blurView.alpha = 0.8
                self.activeEnLabel.textColor = .white
            case 3: // High Contrast Solid Dark
                self.view.backgroundColor = UIColor(red: 14/255, green: 14/255, blue: 14/255, alpha: 0.96)
                self.blurView.alpha = 0.1
                self.activeEnLabel.textColor = .white
            default: // Default Dark Blur 75%
                self.view.backgroundColor = UIColor.black.withAlphaComponent(0.75)
                self.blurView.alpha = 1.0
                self.activeEnLabel.textColor = .white
            }
        }
    }

    func setTranslateVisible(_ visible: Bool) {
        isTranslateVisible = visible
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.activeViLabel.isHidden = !visible
            self.prevViLabel.isHidden = !(visible && self.hasPrevVi)
        }
    }

    func updateRouteBadge(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.statusHeaderLabel.text = text
        }
    }

    func applyFontSize(_ sizePt: CGFloat) {
        let clamped = min(max(sizePt, 14), 28)
        DispatchQueue.main.async { [weak self] in
            self?.activeEnLabel.font = UIFont.systemFont(ofSize: clamped, weight: .bold)
            self?.activeViLabel.font = UIFont.systemFont(ofSize: max(clamped - 2, 12), weight: .medium)
            self?.prevEnLabel.font = UIFont.systemFont(ofSize: max(clamped - 5, 11), weight: .regular)
            self?.prevViLabel.font = UIFont.systemFont(ofSize: max(clamped - 6, 10), weight: .regular)
        }
    }

    func updateActiveCaption(english: String, vietnamese: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if !english.isEmpty { self.activeEnLabel.text = english }
            if !vietnamese.isEmpty { self.activeViLabel.text = vietnamese }
        }
    }

    func pushCommittedSentence(english: String, vietnamese: String, previousEn: String?, previousVi: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let pEn = previousEn, !pEn.isEmpty {
                self.prevEnLabel.text = pEn
                self.prevEnLabel.isHidden = false
                let pVi = previousVi ?? ""
                self.hasPrevVi = !pVi.isEmpty
                self.prevViLabel.text = pVi
                self.prevViLabel.isHidden = !(self.isTranslateVisible && self.hasPrevVi)
            }
            self.activeEnLabel.text = english
            self.activeViLabel.text = vietnamese
        }
    }

    func resetDisplay() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.hasPrevVi = false
            self.prevEnLabel.isHidden = true
            self.prevViLabel.isHidden = true
            self.activeEnLabel.text = "Đang lắng nghe..."
            self.activeViLabel.text = "Bản dịch tiếng Việt sẽ hiện ở đây"
            self.quickReplyBanner.isHidden = true
        }
    }

    func updateQuickReplyHint(_ reply: QuickReply?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let r = reply {
                self.quickReplyBanner.text = "💡 \"\(r.english)\" • \(r.vietnamese)"
                self.quickReplyBanner.isHidden = false
            } else {
                self.quickReplyBanner.isHidden = true
            }
        }
    }
}

final class PiPManager: NSObject, AVPictureInPictureControllerDelegate {
    static let shared = PiPManager()

    private var pipController: AVPictureInPictureController?
    let contentVC = PiPCaptionContentViewController()
    var onPiPStatusChanged: ((Bool) -> Void)?

    private override init() {
        super.init()
    }

    func setupPiP(with sourceView: UIView) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: sourceView,
            contentViewController: contentVC
        )
        pipController = AVPictureInPictureController(contentSource: source)
        pipController?.canStartPictureInPictureAutomaticallyFromInline = true
        pipController?.delegate = self
    }

    func startPiP() {
        guard let pip = pipController, !pip.isPictureInPictureActive else { return }
        pip.startPictureInPicture()
    }

    func stopPiP() {
        guard let pip = pipController, pip.isPictureInPictureActive else { return }
        pip.stopPictureInPicture()
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        onPiPStatusChanged?(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        onPiPStatusChanged?(false)
    }
}
