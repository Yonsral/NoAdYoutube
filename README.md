# NoAdYou — App xem YouTube không quảng cáo, phát nền & tải offline cho iPhone

Dự án SwiftUI + XcodeGen tự động build file `.ipa` qua GitHub Actions (`macos-latest`) để cài lên iPhone cá nhân từ máy **Windows** (không cần máy Mac).

## Tính năng chính
1. **Chặn quảng cáo YouTube:** Chặn payload quảng cáo (`adPlacements`, `playerAds`), ẩn banner quảng cáo bằng CSS, và tự động tua nhanh/bấm Skip nếu có quảng cáo lọt qua.
2. **Phát nền (Background Playback) & Picture-in-Picture:** Tiếp tục nghe nhạc/video khi khóa màn hình hoặc chuyển sang app khác.
3. **Tải video & âm thanh offline trực tiếp trên iPhone:**
   - Bấm nút **Tải** ngay trên video đang xem (hoặc dán link YouTube bất kỳ).
   - Hỗ trợ tải MP4 (tự ghép Video + Audio trên máy bằng `AVAssetExportSession`) hoặc chỉ âm thanh **M4A**.
   - Xem offline bằng `AVPlayer` gốc (hỗ trợ điều khiển từ Lock Screen, PiP, lặp lại, lưu vào Ảnh hoặc Chia sẻ file).

---

## Hướng dẫn build `.ipa` và cài lên iPhone từ Windows

### Bước 1: Đưa code lên GitHub
Mở terminal tại thư mục `C:\Work\NoAdYou` và đẩy lên một repository GitHub của bạn:
```powershell
git init
git add .
git commit -m "Initial NoAdYou app"
git branch -M main
git remote add origin https://github.com/<ten-tai-khoan>/NoAdYou.git
git push -u origin main
```

### Bước 2: Tải file `.ipa` từ GitHub Actions
1. Vào tab **Actions** trên GitHub repo của bạn.
2. Chọn workflow **Build iOS IPA** đang chạy (hoặc bấm **Run workflow**).
3. Đợi khoảng 2–3 phút cho đến khi hoàn tất (dấu tích xanh).
4. Kéo xuống mục **Artifacts** và tải **NoAdYou-ipa** về máy Windows, giải nén để lấy file `NoAdYou.ipa`.

### Bước 3: Cài lên iPhone bằng Sideloadly (Windows)
1. Tải và cài **iTunes** (bản tải trực tiếp từ Apple, không dùng bản Microsoft Store) + **iCloud** trên Windows nếu chưa có.
2. Tải **Sideloadly** cho Windows (hoặc **AltStore / SideStore**).
3. Cắm iPhone vào máy tính bằng cáp USB (chọn *Tin cậy / Trust* trên iPhone).
4. Mở Sideloadly → kéo file `NoAdYou.ipa` vào → nhập Apple ID miễn phí → bấm **Start**.
5. Sau khi cài xong, trên iPhone vào **Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị** → chọn Apple ID của bạn → bấm **Tin cậy (Trust)**.

> **Lưu ý:** Nếu dùng Apple ID miễn phí, app tự cài cần được ký lại mỗi **7 ngày** (Sideloadly hỗ trợ gia hạn tự động qua Wi-Fi hoặc bạn có thể dùng SideStore để tự gia hạn trực tiếp trên iPhone).
