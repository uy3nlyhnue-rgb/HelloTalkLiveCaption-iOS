# Project Handoff
- **Mục tiêu (Goal):** Quay về nền sạch (loại bỏ commit lỗi `a01ce2a`), sửa cầu nối âm thanh Bluetooth + Broadcast Extension cho iPhone 14 Plus + Soundcore R50i NC (tránh xung đột VoIP HelloTalk), và thiết kế lại toàn bộ giao diện & PiP theo phong cách HelloTalk Voice Room (`CC` tối kính mờ).
- **Trạng thái & Thay đổi (Status & Changes):**
  - Đã đẩy commit `f012767` lên `main` (`uy3nlyhnue-rgb/HelloTalkLiveCaption-iOS`).
  - **Cầu nối Bluetooth & VoIP Coexistence:**
    - [AudioRingBridge.swift](file:///E:/Projects/HelloTalkLiveCaptionIOS/HelloTalkLiveCaption/Managers/AudioRingBridge.swift) + `.entitlements` cho phép App Group `group.com.hellotalk.livecaption` (AltStore/SideStore/Dev), tự động lùi về `NWConnection`/`NWListener` TCP (`:49211`) và UDP (`:49210`) nếu Sideloadly Free ID cắt App Groups.
    - Bổ sung `NSBonjourServices` (`_htcaption._tcp`, `_htcaption._udp`) cho cả app chính và Extension (`Info.plist`).
    - [SampleHandler.swift](file:///E:/Projects/HelloTalkLiveCaptionIOS/BroadcastAudioExtension/SampleHandler.swift) dùng bộ đệm cấp phát trước, bỏ qua hoàn toàn `.video` và `.audioMic`; [SpeechManager.swift](file:///E:/Projects/HelloTalkLiveCaptionIOS/HelloTalkLiveCaption/Managers/SpeechManager.swift) không còn tranh `AVAudioSession` khi `handleRouteChange` trong chế độ `Nội Bộ Bluetooth`, dùng `audioEngine.reset()` và port `.bluetoothHFP` / `.builtInMic` chuẩn Swift.
  - **Giao diện giống HelloTalk Voice Room (`CC`):**
    - [MainViewController.swift](file:///E:/Projects/HelloTalkLiveCaptionIOS/HelloTalkLiveCaption/UI/MainViewController.swift) + [PiPCaptionViewController.swift](file:///E:/Projects/HelloTalkLiveCaptionIOS/HelloTalkLiveCaption/PiP/PiPCaptionViewController.swift): Nền `#0F172A`, badge `CC` xanh `#1D9BF0`, 3 chế độ hiển thị `Song ngữ / Chỉ Việt / Chỉ gốc`, bong bóng hội thoại chạm tra từ & lưu sổ từ vựng, nút `⌨️ Dịch chữ nhanh`.
  - **CI Push Run `46673302563` ĐÃ PASS:** `8/8` Unit Tests (`** TEST SUCCEEDED **`) và `Verify Unsigned iOS Device Build` (`** BUILD SUCCEEDED **`).
- **Quyết định quan trọng (Key Decisions):**
  - Không tự ý kích hoạt `workflow_dispatch` đóng gói `.ipa` cho đến khi người dùng xác nhận (Pre-Packaging Gate).
  - Tuân thủ lưu ngoài `C:\` và sạch Desktop.
- **Bước tiếp theo (Next Steps):**
  1. Chờ người dùng xác nhận đồng ý đóng gói bản `.ipa` mới (`v1.2.2-ios`) từ commit `f012767`.
  2. Sau khi có xác nhận: chạy `workflow_dispatch`, tải `.ipa` về `E:\Downloads\HelloTalkLiveCaption.ipa`, gợi ý cài qua **SideStore / AltStore** (để có đầy đủ App Groups không bị `EPERM`) hoặc **Sideloadly**.
