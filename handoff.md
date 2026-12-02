# Project Handoff
- **Mục tiêu (Goal):** Phát hành `v1.2.3-ios` sửa lỗi giải mã PCM Broadcast Extension (`CMSampleBufferCopyPCMDataIntoAudioBufferList` + `AVAudioConverter`) và thêm chẩn đoán `noaudioapp`/`audioapp.seen`/`formaterr` khi đeo tai nghe Bluetooth Soundcore R50i NC.
- **Trạng thái & Thay đổi (Status & Changes):**
  - Đã đóng gói & phát hành GitHub Release **`v1.2.3-ios`** (Workflow Run `46799942263`, commit `ed5ac62`).
  - Đã tải `HelloTalkLiveCaption.ipa` (`227,843` bytes) về [HelloTalkLiveCaption.ipa](file:///E:/Downloads/HelloTalkLiveCaption.ipa).
  - Đã pass `11/11` Simulator tests + `Verify Unsigned iOS Device Build`.
- **Bước tiếp theo (Next Steps):**
  1. Kéo `E:\Downloads\HelloTalkLiveCaption.ipa` vào **Sideloadly** để cài lên iPhone 14 Plus.
  2. Thử phát Safari/YouTube và HelloTalk khi đeo tai nghe Bluetooth; nếu chưa lên chữ, gửi lại đúng dòng chẩn đoán mới hiển thị trên màn hình (`📡 iOS đã gửi...`, `⚠ Extension TCP OK nhưng iOS KHÔNG gửi âm app...`, hoặc `📡 Thu nội bộ (X gói)`).
