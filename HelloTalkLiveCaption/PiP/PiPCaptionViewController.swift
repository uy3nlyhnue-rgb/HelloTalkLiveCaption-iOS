import UIKit
import AVKit

final class PiPCaptionContentViewController: UIViewController {
    
    private let blurEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    
    private let stackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 6
        stack.alignment = .fill
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()
    
    private let englishLabel: UILabel = {
        let label = UILabel()
        label.textColor = .white
        label.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        label.numberOfLines = 2
        label.textAlignment = .left
        label.text = "HelloTalk Live Caption..."
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.75
        return label
    }()
    
    private let vietnameseLabel: UILabel = {
        let label = UILabel()
        label.textColor = UIColor(red: 77/255.0, green: 208/255.0, blue: 225/255.0, alpha: 1.0) // Soft Cyan (#4DD0E1)
        label.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        label.numberOfLines = 2
        label.textAlignment = .left
        label.text = "Sẵn sàng nhận diện..."
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.75
        return label
    }()
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        view.layer.cornerRadius = 16
        view.layer.masksToBounds = true
        
        blurEffectView.frame = view.bounds
        blurEffectView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(blurEffectView)
        
        stackView.addArrangedSubview(englishLabel)
        stackView.addArrangedSubview(vietnameseLabel)
        view.addSubview(stackView)
        
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            stackView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            stackView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            stackView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10)
        ])
    }
    
    func updateCaption(english: String, vietnamese: String) {
        DispatchQueue.main.async { [weak self] in
            if !english.isEmpty {
                self?.englishLabel.text = english
            }
            if !vietnamese.isEmpty {
                self?.vietnameseLabel.text = vietnamese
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
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            print("Thiết bị không hỗ trợ PiP")
            return
        }
        
        if #available(iOS 15.0, *) {
            let contentSource = AVPictureInPictureController.ContentSource(
                activeVideoCallSourceView: sourceView,
                contentViewController: contentVC
            )
            pipController = AVPictureInPictureController(contentSource: contentSource)
            pipController?.canStartPictureInPictureAutomaticallyFromInline = true
            pipController?.delegate = self
        }
    }
    
    func startPiP() {
        guard let pip = pipController, !pip.isPictureInPictureActive else { return }
        pip.startPictureInPicture()
    }
    
    func stopPiP() {
        guard let pip = pipController, pip.isPictureInPictureActive else { return }
        pip.stopPictureInPicture()
    }
    
    var isPiPActive: Bool {
        return pipController?.isPictureInPictureActive ?? false
    }
    
    // MARK: - AVPictureInPictureControllerDelegate
    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        onPiPStatusChanged?(true)
    }
    
    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        onPiPStatusChanged?(false)
    }
    
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        print("Lỗi khởi động PiP: \(error.localizedDescription)")
        onPiPStatusChanged?(false)
    }
}
