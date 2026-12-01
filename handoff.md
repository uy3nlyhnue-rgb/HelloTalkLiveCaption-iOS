# Project Handoff
- **Mục tiêu (Goal):** Đóng gói và phát hành `HelloTalkLiveCaption-iOS` bản `v1.2.1-ios` cho **iPhone 14 Plus + tai nghe Soundcore R50i NC**.
- **Trạng thái & Thay đổi (Status & Changes):**
  - Toàn bộ code (`be3c43b`) đã lưu trên GitHub `uy3nlyhnue-rgb/HelloTalkLiveCaption-iOS` (`main`) và đóng gói Release `v1.2.1-ios` (Run `46633825655`).
  - Đã tải `HelloTalkLiveCaption.ipa` (`196,812 bytes`) về `E:\Downloads\HelloTalkLiveCaption.ipa`.
  - Bản `v1.2.1-ios` gồm: xóa sạch phần YouTube; bật alpha trong suốt `20%–100%` trong PiP (`SampleBufferContainerView` + giữ 3 nút bấm `↻15` 🎙 Nói Việt / `▶/⏸` Dừng / `↺15` Làm mới Mic); sửa quyền Mạng cục bộ (`NSBonjourServices` + `NWBrowser`) để hết lỗi chặn UDP `EPERM`; chuẩn đoán Broadcast Extension thời gian thực; 4 ngôn ngữ nguồn (`EN/ZH/JA/KO`); tự làm mới 55s.
- **Quyết định quan trọng (Key Decisions):**
  - Tuân thủ nghiêm không lưu trữ trên `C:\` và sạch Desktop.
- **Bước tiếp theo (Next Steps):**
  1. Cài đè `E:\Downloads\HelloTalkLiveCaption.ipa` lên iPhone 14 Plus bằng **Sideloadly**.
  2. Trên iPhone: chọn `Nội Bộ Bluetooth` → bấm `Cho phép` khi iOS hỏi **Mạng cục bộ** → `Bắt Đầu Live (PiP)` → `📡 Bật Truyền Phát` → mở HelloTalk.
