# Project Handoff
- **Mục tiêu (Goal):** Nâng cấp UX cho `HelloTalkLiveCaption` (iOS): hiển thị câu đang nói dở (live) ngay trên cùng khung Transcript giống hệt khung preview/PiP (câu mới ở trên cùng, đẩy dần câu cũ xuống dưới) và tự động bật Live + mở sẵn bảng Truyền phát khi vào app.
- **Trạng thái & Thay đổi (Status & Changes):**
  - `v1.2.39-ios` (`27406c0`): Cập nhật `MainViewController.swift` (`onActiveClauseChanged`, `commitFinalSentence`, `clearActiveEnDraftTurn`, `activeEnTurnId`, `enDraftGeneration`) để stream câu đang nói dở (`isDraft = true`) tại index 0 của `transcriptStack` và finalize tại chỗ khi dứt câu.
  - `v1.2.40-ios` (`09146bb`): Cập nhật `MainViewController.swift` (`viewDidAppear`, `autoStartLiveAndBroadcastIfNeeded`, `triggerBroadcastPickerIfNeeded`, `startLiveSession`) để tự động bật `CC Bật Live (PiP)` khi mở app và tự động mở sẵn bảng hệ thống `RPSystemBroadcastPickerView` nếu đang ở chế độ `Nội Bộ Mọi App` (`.broadcastInternal`).
  - CI run `48956760582` passed (5m25s) và đã tải IPA về `E:\Downloads\HelloTalkLiveCaption.ipa` (501,325 bytes).
- **Quyết định quan trọng (Key Decisions):**
  - Apple ReplayKit bắt buộc 1 chạm xác nhận "Bắt đầu truyền phát" từ người dùng nên app tự động bật sẵn sheet hệ thống thay vì silent start.
  - Chỉ tự động mở bảng Truyền phát khi `inputMode == .broadcastInternal` và `!isBroadcastRunning`; các chế độ Mic ngoài chỉ tự bật Live (PiP).
- **Bước tiếp theo (Next Steps):**
  1. Sideload `E:\Downloads\HelloTalkLiveCaption.ipa` (`v1.2.40-ios`) lên iPhone và kiểm tra thứ tự live Transcript + luồng tự bật Live/Broadcast khi mở app.
