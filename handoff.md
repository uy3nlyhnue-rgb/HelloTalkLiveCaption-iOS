# Project Handoff
- **Mục tiêu (Goal):** Quay về nền sạch, sửa cầu nối âm thanh Bluetooth + Broadcast Extension cho iPhone 14 Plus + Soundcore R50i NC, thiết kế lại giao diện HelloTalk Voice Room (`CC`), chạy thử & phát hành `.ipa` `v1.2.2-ios`.
- **Trạng thái & Thay đổi (Status & Changes):**
  - Đã hoàn tất đóng gói và phát hành GitHub Release **`v1.2.2-ios`** (Workflow Run `46783798205`, từ commit `4d25677`).
  - Đã tải `HelloTalkLiveCaption.ipa` (`223,926` bytes) về [HelloTalkLiveCaption.ipa](file:///E:/Downloads/HelloTalkLiveCaption.ipa), kiểm tra xác nhận có đủ `Payload/HelloTalkLiveCaption.app/PlugIns/BroadcastAudioExtension.appex`.
  - Đã đạt `11/11` Unit Tests trên iPhone Simulator (bao gồm layout `428×926`, render PiP 36 tổ hợp, `AudioRingBridge`, phát hiện `.appex`) và `** BUILD SUCCEEDED **` cho `iphoneos`.
- **Quyết định quan trọng (Key Decisions):**
  - Hỗ trợ 3 kênh truyền Broadcast: `App Group` (`AudioRingBridge` — tương thích SideStore/AltStore/Dev) → `TCP :49211` (auto-retry 15 lần) → `UDP :49210` (kèm chẩn đoán `EPERM` nếu Sideloadly Free ID chặn).
  - Giao diện HelloTalk Voice Room tối (`#0F172A`, badge `CC` `#1D9BF0`, `Song ngữ / Chỉ Việt / Chỉ gốc`, tra từ + sổ từ, `⌨️ Dịch chữ nhanh`).
- **Bước tiếp theo (Next Steps):**
  1. Kéo `E:\Downloads\HelloTalkLiveCaption.ipa` vào **Sideloadly** (hoặc dùng **SideStore / AltStore** nếu Sideloadly Free ID vẫn báo `EPERM` do thiếu App Groups) để cài lên iPhone 14 Plus.
  2. Test nghe trên HelloTalk khi đeo Soundcore R50i NC và phản hồi dòng trạng thái hiển thị trên màn hình nếu cần tinh chỉnh thêm.
