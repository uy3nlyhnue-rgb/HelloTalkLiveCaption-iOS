# Đề xuất Cải tiến Độ ổn định PiP & Âm thanh Bluetooth (`v1.2.31+`)

> **Nguồn phân tích:** Phối hợp giữa **Gemini Pro Web** (`ask_gemini_web.py`) và đối chiếu trực tiếp với mã nguồn thực tế trong `SpeechManager.swift` & `PiPCaptionViewController.swift` (`v1.2.30-ios`).  
> **Thiết bị mục tiêu:** iPhone 14 Plus + tai nghe Bluetooth Soundcore R50i NC.

---

## 1. Rủi ro tiềm ẩn hiện tại

1. **Khựng / mất tiếng A2DP khi chuyển `.playback` ↔ `.playAndRecord` liên tục:**
   - Khi chuyển đổi qua lại (bật/tắt PTT hoặc chuyển app như YouTube/TikTok/HelloTalk), CoreAudio phải cấu hình lại audio graph và route Bluetooth. Nếu gọi lặp lại hoặc không kiểm tra trạng thái hiện tại, tai nghe TWS như Soundcore R50i NC dễ khựng `0.5–2s` hoặc bị iOS ép về HFP nếu `builtInMic` tạm thời bị chiếm.
2. **Race condition giữa `routeChangeNotification`, `interruptionNotification` và nút PTT:**
   - Gọi `setCategory` / `setPreferredInput` từ nhiều luồng hoặc callback dễ gây lỗi audio session hoặc kẹt route cũ sau khi mở khóa màn hình / kết thúc cuộc gọi.
3. **PiP `AVSampleBufferDisplayLayer` bị stale buffer khi chuyển app hoặc Lock/Unlock:**
   - Khi rời YouTube/TikTok/HelloTalk hoặc mở khóa màn hình, `AVSampleBufferDisplayLayer` có thể rơi vào trạng thái cần flush (`requiresFlushToManageDecodedSampleBufferDisplayQueue`) nếu chưa flush trước khi `renderAndEnqueueFrame()`.
4. **Phục hồi sau `AVAudioSession.interruptionNotification`:**
   - Nếu có cuộc gọi, Siri hoặc voice room bên HelloTalk chen ngang, khi ngắt kết thúc (`.ended` với `.shouldResume`), `startSilentKeepAlive()` và `invalidatePlaybackState()` của PiP cần được kích hoạt đồng bộ lại để PiP không bị kẹt ở trạng thái paused.

---

## 2. Các cải tiến ưu tiên cho `v1.2.31+`

### Ưu tiên 1 — Gom toàn bộ `AVAudioSession` vào Serial Queue & tránh gọi trùng lặp
- Đưa mọi thao tác `setCategory`, `setPreferredInput`, `setActive(true)` trong `SpeechManager.swift` vào một `DispatchQueue` tuần tự (serial queue) duy nhất.
- Trước khi gọi `setCategory`, kiểm tra nếu `session.category == targetCategory && session.mode == targetMode && session.categoryOptions == targetOptions` và route input/output đã khớp mục tiêu thì **bỏ qua**, không cấu hình lại để tránh khựng âm thanh A2DP trên Soundcore R50i NC.
- Debounce `routeChangeNotification` (~`100–150ms`) để gom các sự kiện nhiễu khi vừa mở khóa màn hình hoặc đổi app.

### Ưu tiên 2 — Xử lý đầy đủ `AVAudioSession.interruptionNotification`
- Lắng nghe `AVAudioSession.interruptionNotification`:
  - Khi `.began`: tạm dừng keep-alive / audio engine an toàn.
  - Khi `.ended` (kiểm tra `InterruptionOptions.shouldResume`): khôi phục đúng `inputMode` (`broadcastInternal` / `speakerA2DP` / `bluetoothHfpMic`), bật lại `startSilentKeepAlive()` nếu đang chạy PiP và gọi `pipController?.invalidatePlaybackState()`.

### Ưu tiên 3 — Kiểm tra `requiresFlushToManageDecodedSampleBufferDisplayQueue` cho PiP
- Trong `PiPCaptionViewController.swift`, trước khi enqueue frame mới khi quay lại từ background/lock screen hoặc `didTransitionToRenderSize`, kiểm tra `sampleBufferDisplayLayer.requiresFlushToManageDecodedSampleBufferDisplayQueue` (hoặc trạng thái `.failed`) để gọi `flush()` kịp thời rồi đẩy ngay frame caption mới nhất.
- *(Ghi chú đối chiếu codebase: `ensureControlTimebase()` và các delegate `failedToStartPictureInPictureWithError`, `didStopPictureInPicture`, `restoreUserInterfaceForPictureInPictureStopWithCompletionHandler` đã có sẵn từ `v1.2.30-ios`.)*

### Ưu tiên 4 — Giữ ranh giới chặt chẽ giữa A2DP và HFP
- Chỉ kích hoạt `bluetoothHfpMic` (`.voiceChat` + `.allowBluetooth`) đúng lúc người dùng chủ động thu bằng mic tai nghe; ngay khi kết thúc lượt nói, trả ngay về `broadcastInternal` / `speakerA2DP` để Soundcore R50i NC luôn ưu tiên giữ kênh nghe HD A2DP Stereo.
