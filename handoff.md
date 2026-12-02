# Project Handoff
- **Mục tiêu (Goal):** Duy trì và phát triển `HelloTalkLiveCaption-iOS` (iPhone 14 Plus + Soundcore R50i NC).
- **Trạng thái & Thay đổi (Status & Changes):**
  - Bản phát hành **`v1.2.4-ios`** (commit `e9feea3`, GitHub Actions run `46806493407`) đã được người dùng kiểm chứng hoạt động **rất tốt** ngoài thực tế trên iPhone 14 Plus + tai nghe Bluetooth.
  - Tính năng ổn định hiện tại: cầu nối Broadcast 3 tầng (App Group / TCP `:49211` / UDP `:49210`), `AVAudioConverter` PCM, watchdog `28s`/`8s` chống khựng, giao diện HelloTalk Voice Room (`CC`), PiP trong suốt `0%–100%` xếp tới 4 câu + `🎙 Nói Việt`, chống trôi khi kéo xem lại.
  - File cài đặt đã lưu tại [HelloTalkLiveCaption.ipa](file:///E:/Downloads/HelloTalkLiveCaption.ipa).
- **Bước tiếp theo (Next Steps):**
  1. Gia hạn lại app mỗi 7 ngày qua Sideloadly (hoặc dùng SideStore) khi chứng chỉ Apple ID miễn phí hết hạn.
  2. Nếu cần bổ sung tính năng mới (ví dụ hỗ trợ thêm ngôn ngữ hoặc tinh chỉnh giao diện), tiếp tục từ tag `v1.2.4-ios` / nhánh `main`.
