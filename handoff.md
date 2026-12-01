# Project Handoff
- **Mục tiêu (Goal):** Hoàn tất phát hành `HelloTalkLiveCaption-iOS` bản `v1.2.0-ios` cho **iPhone 14 Plus + tai nghe Soundcore R50i NC**.
- **Trạng thái & Thay đổi (Status & Changes):**
  - Toàn bộ mã nguồn (`d2114c2`) đã lưu trên GitHub `uy3nlyhnue-rgb/HelloTalkLiveCaption-iOS` (`main`).
  - GitHub Actions Run `46617287792` đã build xong Release `v1.2.0-ios` (`Package IPA` + `Publish Latest IPA Release` thành công).
  - Đã tải `HelloTalkLiveCaption.ipa` (`217,317 bytes`) về `E:\Downloads\HelloTalkLiveCaption.ipa`.
  - Tính năng nổi bật bản `v1.2.0-ios`: PiP dùng `AVSampleBufferDisplayLayer` có nút **🎙 Nói Việt (`↻15`)**, **⏸ Dừng/Tiếp (`▶/⏸`)**, **↻ Làm mới Mic (`↺15`)** ngay trên cửa sổ nổi PiP; 4 ngôn ngữ nguồn (`EN/ZH/JA/KO`); tự làm mới 55s vượt giới hạn 60s của Apple; tối ưu ReplayKit VoIP + keep-alive cho Voice Room HelloTalk; cỡ khung & độ sáng/tối PiP; checklist Soundcore R50i NC; YouTube song ngữ.
- **Quyết định quan trọng (Key Decisions):**
  - Tuân thủ **Pre-Packaging Gate** (`GEMINI.md`) và lưu mọi sản phẩm ngoài ổ `C:\`.
- **Bước tiếp theo (Next Steps):**
  1. Cài đè `E:\Downloads\HelloTalkLiveCaption.ipa` qua **Sideloadly** lên iPhone 14 Plus.
  2. Kiểm tra thực tế trong Voice Room HelloTalk với tai nghe Soundcore R50i NC (`Nội Bộ Bluetooth` -> `Bật Truyền Phát` -> `Chạm ↻15 trên PiP để Nói Việt`).
