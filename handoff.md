# Project Handoff
- **Mục tiêu (Goal):** Phát hành `v1.2.5-ios` sửa triệt để lỗi PiP che chữ/khoảng đen, sửa lỗi TCP header, và thêm Nói Việt → Anh tự động dịch sau `1.8s` im lặng trên PiP kèm cách phát âm dễ đọc.
- **Trạng thái & Thay đổi (Status & Changes):**
  - Đã đóng gói & phát hành GitHub Release **`v1.2.5-ios`** (Workflow Run `46921367824`, commit `3a163d3`).
  - Đã tải `HelloTalkLiveCaption.ipa` (`249,001` bytes) về [HelloTalkLiveCaption.ipa](file:///E:/Downloads/HelloTalkLiveCaption.ipa).
  - Đã pass `14/14` Unit Tests trên Simulator + `Verify Unsigned iOS Device Build`.
- **Bước tiếp theo (Next Steps):**
  1. Kéo `E:\Downloads\HelloTalkLiveCaption.ipa` vào **Sideloadly** để cài lên iPhone 14 Plus.
  2. Trên màn hình HelloTalk: chạm **`↻15`** trên PiP để nói Việt (ngừng `1.8s` tự dịch hoặc chạm lần 2) → đọc **`💬 ĐỌC:`** kèm **`🗣 Đọc:`** phiên âm tiếng Việt (bật **`🔊 Mẫu`** trong app nếu muốn tự đọc nhỏ vào tai nghe).
