# HelloTalk Live Caption & Translation cho iPhone (iOS)

Ứng dụng Native iOS viết bằng **Swift**, hiển thị phụ đề nổi real-time và dịch song ngữ Anh - Việt dạng **Picture-in-Picture (PiP)** đè lên HelloTalk Voice Rooms.

## 1. Tính năng nổi bật
* **Cửa sổ nổi PiP (Picture-in-Picture):** Tận dụng `AVPictureInPictureVideoCallViewController` của iOS 15+ để hiển thị khung chữ nổi đè lên trên HelloTalk mà không bị hệ thống chặn.
* **Nhận dạng giọng nói On-Device (Apple Neural Engine):** Dùng `SFSpeechRecognizer` tích hợp sẵn trong iPhone, tự ngắt câu dấu câu, độ trễ 0ms, không tốn pin.
* **Bộ dịch Hybrid NMT siêu tốc:** Dùng Google Neural NMT (~100ms) + Từ điển thành ngữ HelloTalk + Cache RAM 0ms.
* **Giao diện kính mờ tối (Dark Frosted Glass):** Dòng 1 tiếng Anh trắng sáng, Dòng 2 tiếng Việt xanh ngọc dịu mắt (`#4DD0E1`).

## 2. Cách Build file .IPA từ máy tính Windows (Không cần máy Mac)
Dự án đã tích hợp sẵn **GitHub Actions** (`.github/workflows/build_ios.yml`):

1. **Đưa mã nguồn lên GitHub:**
   - Tạo một repository mới trên [github.com](https://github.com) (để Private hoặc Public).
   - Trong thư mục `E:\Projects\HelloTalkLiveCaptionIOS`, chạy các lệnh git:
     ```bash
     git init
     git add .
     git commit -m "Init HelloTalk Live Caption iOS"
     git branch -M main
     git remote add origin https://github.com/<tai-khoan-cua-ban>/<ten-repo>.git
     git push -u origin main
     ```
2. **Tải file `.ipa` từ GitHub Actions:**
   - Vào tab **Actions** trên GitHub repository của bạn.
   - Nhấn vào build vừa chạy xong, cuộn xuống mục **Artifacts** và tải về file `HelloTalkLiveCaption-iOS-IPA.zip`.
   - Giải nén sẽ nhận được file `HelloTalkLiveCaption.ipa`.

## 3. Cài đặt vào iPhone bằng Sideloadly (trên Windows)
1. Tải và cài đặt phần mềm **Sideloadly** trên máy tính Windows (tải miễn phí tại `sideloadly.io`).
2. Mở Sideloadly và cắm cáp kết nối iPhone với máy tính (chọn *Tin cậy máy tính này / Trust this computer* trên iPhone).
3. Kéo thả file `HelloTalkLiveCaption.ipa` vào Sideloadly.
4. Nhập tài khoản **Apple ID** của bạn (dùng chứng chỉ miễn phí của Apple) rồi bấm **Start**.
5. Sau khi cài xong, trên iPhone vào:
   * **Cài đặt (Settings) -> Cài đặt chung (General) -> Quản lý VPN & Thiết bị (VPN & Device Management)**.
   * Chọn Apple ID của bạn và bấm **Tin cậy (Trust)**.
6. Mở app **HT LiveCaption** trên iPhone, cấp quyền Micro và bấm **Bắt Đầu Live Caption** -> sau đó mở HelloTalk để trải nghiệm!
