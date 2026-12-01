import UIKit
import AVKit

/// Floating Picture-in-Picture content controller for iPhone 14 Plus (iOS 15+).
/// Subclasses AVPictureInPictureVideoCallViewController as required by AVKit.
final class PiPCaptionContentViewController: AVPictureInPictureVideoCallViewController {

    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))

    private let mainStack: UIStackView = {
        let s = UIStackView()
        s.axis = .vertical
        s.spacing = 5
        s.alignment = .fill
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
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

    override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = CGSize(width: 440, height: 196)
        view.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        view.layer.cornerRadius = 16
        view.layer.masksToBounds = true

        blurView.frame = view.bounds
        blurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(blurView)

        [prevEnLabel, prevViLabel, activeEnLabel, activeViLabel, quickReplyBanner].forEach {
            mainStack.addArrangedSubview($0)
        }
        view.addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            mainStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            mainStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            mainStack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -8)
        ])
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
            if !english.isEmpty { self?.activeEnLabel.text = english }
            if !vietnamese.isEmpty { self?.activeViLabel.text = vietnamese }
        }
    }

    func pushCommittedSentence(english: String, vietnamese: String, previousEn: String?, previousVi: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let pEn = previousEn, !pEn.isEmpty {
                self.prevEnLabel.text = pEn
                self.prevEnLabel.isHidden = false
                self.prevViLabel.text = previousVi ?? ""
                self.prevViLabel.isHidden = (previousVi ?? "").isEmpty
            }
            self.activeEnLabel.text = english
            self.activeViLabel.text = vietnamese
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
