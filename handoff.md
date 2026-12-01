# Project Handoff
- **Mục tiêu (Goal):** Khắc phục triệt để lỗi không dịch được khi kết nối tai nghe Bluetooth (Soundcore R50i NC) trên `HelloTalkLiveCaption-iOS` (iPhone 14 Plus).
- **Trạng thái & Thay đổi (Status & Changes):**
  - Đã cập nhật `SpeechManager.swift`:
    - Bổ sung tuỳ chọn `.allowBluetooth` và `.allowBluetoothA2DP` vào toàn bộ các chế độ Audio Session (`.playback`, `.speakerA2DP`, `.bluetoothHfpMic`) để tai nghe Bluetooth Soundcore R50i NC giữ nguyên A2DP Stereo chất lượng cao mà không bị xung đột luồng âm thanh.
    - Mở rộng nhận diện thiết bị đầu vào Bluetooth linh hoạt hơn (`.bluetoothHFP`, `.bluetoothSCO`, hoặc bất kỳ port Bluetooth nào).
    - Thêm lệnh `audioEngine.reset()` trước mỗi lần khởi động `audioEngine` để phục hồi tự động ngay khi iOS chuyển đổi route (khi cắm/rút hoặc kết nối tai nghe Bluetooth).
  - Code đã sẵn sàng để kiểm tra và đóng gói bản `v1.2.2-ios`.
- **Bước tiếp theo (Next Steps):**
  1. Xác nhận với người dùng trước khi đóng gói `.ipa` (tuân thủ Pre-Packaging Gate).
  2. Đóng gói IPA và cài đặt lên iPhone 14 Plus.
