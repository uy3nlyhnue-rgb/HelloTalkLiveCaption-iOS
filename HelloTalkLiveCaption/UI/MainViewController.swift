import UIKit
import AVKit

final class MainViewController: UIViewController {
    
    private let titleLabel: UILabel = {
        let label = UILabel()
        label.text = "HelloTalk Live Caption"
        label.textColor = .white
        label.font = UIFont.systemFont(ofSize: 24, weight: .bold)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()
    
    private let subtitleLabel: UILabel = {
        let label = UILabel()
        label.text = "Phụ đề nổi & Dịch trực tiếp song ngữ (PiP)"
        label.textColor = UIColor(white: 0.7, alpha: 1.0)
        label.font = UIFont.systemFont(ofSize: 14, weight: .regular)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()
    
    // In-app Caption Preview Container (Also acts as PiP Source View)
    private let previewContainer: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor(white: 0.12, alpha: 1.0)
        view.layer.cornerRadius = 16
        view.layer.borderWidth = 1
        view.layer.borderColor = UIColor(white: 0.25, alpha: 1.0).cgColor
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    
    private let statusCard: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()
    
    private let toggleButton: UIButton = {
        let btn = UIButton(type: .system)
        btn.setTitle("Bắt Đầu Live Caption (PiP)", for: .normal)
        btn.setTitleColor(.white, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .bold)
        btn.backgroundColor = UIColor(red: 33/255.0, green: 150/255.0, blue: 243/255.0, alpha: 1.0) // Primary Blue
        btn.layer.cornerRadius = 14
        btn.translatesAutoresizingMaskIntoConstraints = false
        return btn
    }()
    
    private let instructionLabel: UILabel = {
        let label = UILabel()
        label.text = "💡 Khi bấm Bắt Đầu, hãy vuốt về màn hình chính hoặc mở HelloTalk Voice Room. Khung phụ đề PiP sẽ tự động nổi lên đè trên HelloTalk!"
        label.textColor = UIColor(white: 0.6, alpha: 1.0)
        label.font = UIFont.systemFont(ofSize: 13, weight: .regular)
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()
    
    private var isRunning = false
    private var currentEnText = ""
    private var currentViText = ""
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 18/255.0, green: 18/255.0, blue: 18/255.0, alpha: 1.0) // #121212
        
        setupLayout()
        setupPiPAndSpeech()
        setupListeners()
    }
    
    private func setupLayout() {
        view.addSubview(titleLabel)
        view.addSubview(subtitleLabel)
        view.addSubview(previewContainer)
        view.addSubview(statusCard)
        view.addSubview(toggleButton)
        view.addSubview(instructionLabel)
        
        // Add contentVC view into previewContainer
        let contentVC = PiPManager.shared.contentVC
        addChild(contentVC)
        previewContainer.addSubview(contentVC.view)
        contentVC.view.frame = previewContainer.bounds
        contentVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentVC.didMove(toParent: self)
        
        // Setup status pills
        statusCard.addArrangedSubview(createPill(title: "Apple STT", status: "On-Device"))
        statusCard.addArrangedSubview(createPill(title: "Dịch NMT", status: "Siêu tốc"))
        statusCard.addArrangedSubview(createPill(title: "Cửa sổ nổi", status: "PiP VideoCall"))
        
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            subtitleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            subtitleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            
            previewContainer.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 24),
            previewContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            previewContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            previewContainer.heightAnchor.constraint(equalToConstant: 120),
            
            statusCard.topAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: 20),
            statusCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            statusCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            statusCard.heightAnchor.constraint(equalToConstant: 46),
            
            toggleButton.topAnchor.constraint(equalTo: statusCard.bottomAnchor, constant: 24),
            toggleButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            toggleButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            toggleButton.heightAnchor.constraint(equalToConstant: 54),
            
            instructionLabel.topAnchor.constraint(equalTo: toggleButton.bottomAnchor, constant: 18),
            instructionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            instructionLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        ])
    }
    
    private func createPill(title: String, status: String) -> UIView {
        let pill = UIView()
        pill.backgroundColor = UIColor(white: 0.15, alpha: 1.0)
        pill.layer.cornerRadius = 10
        pill.layer.borderWidth = 0.5
        pill.layer.borderColor = UIColor(white: 0.3, alpha: 1.0).cgColor
        
        let tLabel = UILabel()
        tLabel.text = title
        tLabel.textColor = UIColor(white: 0.6, alpha: 1.0)
        tLabel.font = UIFont.systemFont(ofSize: 11, weight: .regular)
        tLabel.textAlignment = .center
        tLabel.translatesAutoresizingMaskIntoConstraints = false
        
        let sLabel = UILabel()
        sLabel.text = "✓ " + status
        sLabel.textColor = UIColor(red: 0/255.0, green: 230/255.0, blue: 118/255.0, alpha: 1.0) // Status Green
        sLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        sLabel.textAlignment = .center
        sLabel.translatesAutoresizingMaskIntoConstraints = false
        
        pill.addSubview(tLabel)
        pill.addSubview(sLabel)
        
        NSLayoutConstraint.activate([
            tLabel.topAnchor.constraint(equalTo: pill.topAnchor, constant: 6),
            tLabel.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
            sLabel.topAnchor.constraint(equalTo: tLabel.bottomAnchor, constant: 2),
            sLabel.centerXAnchor.constraint(equalTo: pill.centerXAnchor)
        ])
        
        return pill
    }
    
    private func setupPiPAndSpeech() {
        PiPManager.shared.setupPiP(with: previewContainer)
        
        SpeechManager.shared.onPartialSpeech = { [weak self] partial in
            self?.currentEnText = partial
            PiPManager.shared.contentVC.updateCaption(english: partial, vietnamese: self?.currentViText ?? "")
            
            TranslationManager.shared.translatePartialDebounced(text: partial) { vi in
                self?.currentViText = vi
                PiPManager.shared.contentVC.updateCaption(english: partial, vietnamese: vi)
            }
        }
        
        SpeechManager.shared.onFinalSpeech = { [weak self] final in
            let formatted = final.prefix(1).uppercased() + final.dropFirst() + "."
            self?.currentEnText = formatted
            
            TranslationManager.shared.translateFinal(text: formatted) { vi in
                self?.currentViText = vi
                PiPManager.shared.contentVC.updateCaption(english: formatted, vietnamese: vi)
            }
        }
    }
    
    private func setupListeners() {
        toggleButton.addTarget(self, action: #selector(onToggleTapped), for: .touchUpInside)
    }
    
    @objc private func onToggleTapped() {
        if isRunning {
            stopLiveCaption()
        } else {
            startLiveCaption()
        }
    }
    
    private func startLiveCaption() {
        SpeechManager.shared.requestPermissions { [weak self] granted in
            guard let self = self else { return }
            if !granted {
                let alert = UIAlertController(
                    title: "Cần cấp quyền",
                    message: "Vui lòng cho phép quyền Microphone và Nhận dạng giọng nói trong Cài đặt iPhone để ứng dụng thu âm tiếng Anh.",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "Mở Cài đặt", style: .default) { _ in
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                })
                alert.addAction(UIAlertAction(title: "Hủy", style: .cancel))
                self.present(alert, animated: true)
                return
            }
            
            do {
                try SpeechManager.shared.startListening()
                PiPManager.shared.startPiP()
                self.isRunning = true
                self.updateButtonUI(active: true)
            } catch {
                print("Lỗi khởi động: \(error.localizedDescription)")
            }
        }
    }
    
    private func stopLiveCaption() {
        SpeechManager.shared.stopListening()
        PiPManager.shared.stopPiP()
        isRunning = false
        updateButtonUI(active: false)
    }
    
    private func updateButtonUI(active: Bool) {
        if active {
            toggleButton.setTitle("Dừng Live Caption", for: .normal)
            toggleButton.backgroundColor = UIColor(red: 255/255.0, green: 82/255.0, blue: 82/255.0, alpha: 1.0) // Red
        } else {
            toggleButton.setTitle("Bắt Đầu Live Caption (PiP)", for: .normal)
            toggleButton.backgroundColor = UIColor(red: 33/255.0, green: 150/255.0, blue: 243/255.0, alpha: 1.0) // Blue
        }
    }
}
