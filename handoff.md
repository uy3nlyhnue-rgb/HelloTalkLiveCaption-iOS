# Project Handoff
- **Mục tiêu (Goal):** Sửa lỗi `0 gói` khi dùng Broadcast Extension (`Nội Bộ Bluetooth`) trên iPhone 14 Plus + Soundcore R50i NC (`v1.2.1-ios` đang chờ xác nhận đóng gói `.ipa`).
- **Trạng thái & Thay đổi (Status & Changes):**
  - Commit `f0e9e52` trên `main` (`HelloTalkLiveCaption-iOS`); Run `46627234241` pass Unit Tests (`8/8`) & `Verify Unsigned iOS Device Build (iphoneos + BroadcastExtension)`.
  - Đã thêm `NSBonjourServices` (`_htcaption._udp`) trong [Info.plist](file:///E:/Projects/HelloTalkLiveCaptionIOS/HelloTalkLiveCaption/Info.plist) + `requestLocalNetworkAuthorization()` (`NWBrowser` trong [SpeechManager.swift](file:///E:/Projects/HelloTalkLiveCaptionIOS/HelloTalkLiveCaption/Managers/SpeechManager.swift)) để kích hoạt hộp thoại cấp quyền **Mạng cục bộ** (hết lỗi chặn `EPERM` gửi gói UDP `127.0.0.1:49210` từ `BroadcastAudioExtension`).
  - Đã thêm chuẩn đoán Darwin thời gian thực trong [SampleHandler.swift](file:///E:/Projects/HelloTalkLiveCaptionIOS/BroadcastAudioExtension/SampleHandler.swift) (`udp.ok` / `udp.eperm` / `audio.active` / `audio.silent`) và `PiPManager.startPiP()` retry trong [PiPCaptionViewController.swift](file:///E:/Projects/HelloTalkLiveCaptionIOS/HelloTalkLiveCaption/PiP/PiPCaptionViewController.swift).
- **Quyết định quan trọng (Key Decisions):**
  - Tuân thủ **Pre-Packaging Gate** (`GEMINI.md`): đã xác minh CI pass, dừng chờ người dùng xác nhận trước khi đóng gói `.ipa` `v1.2.1-ios`.
- **Bước tiếp theo (Next Steps):**
  1. Nếu người dùng đồng ý: chạy `gh workflow run build_ios.yml -R uy3nlyhnue-rgb/HelloTalkLiveCaption-iOS -f release_tag=v1.2.1-ios`, tải `HelloTalkLiveCaption.ipa` về `E:\Downloads\` để cài qua Sideloadly.
