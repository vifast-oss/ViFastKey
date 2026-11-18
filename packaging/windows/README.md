# ViFastKey cho Windows

Một file duy nhất: **`ViFastKey.exe`**. Chạy là dùng, không cần cài đặt, không cần
Administrator, không cần cài thêm ngôn ngữ hay chọn English (US) trong Windows.

## Dùng

1. Giải nén ZIP ra thư mục bất kỳ (ví dụ `D:\ViFastKey`).
2. Chạy **`ViFastKey.exe`**. Lần đầu mở sẽ thấy cửa sổ cấu hình; hook, tray và tự
   khởi động cùng Windows đã bật.
3. Gõ thử `Tieengs Vieejt` → `Tiếng Việt` ở Notepad, Chrome, Zalo, Word…
4. Đóng cửa sổ (X) để thu xuống khay. Thoát hẳn: chuột phải biểu tượng khay → **Thoát**.

Nếu SmartScreen cảnh báo: **More info → Run anyway** (bản chưa ký Authenticode).

## Phím tắt

| Phím | Việc |
|---|---|
| `Alt+,` | Đổi Việt ↔ Anh |
| `Ctrl+Shift+,` | Mở cửa sổ cấu hình |
| Click trái khay | Đổi Việt ↔ Anh |
| Double-click khay | Mở cửa sổ cấu hình |
| Chuột phải khay | Menu: cấu hình, tải lại, thoát |

Mỗi lần đổi chế độ có **popup giữa màn hình** báo `Tiếng Việt` hoặc `English`.

## Icon khay

| Icon | Ý nghĩa |
|---|---|
| Logo ViFastKey | Đang gõ tiếng Việt |
| `E` | Đang English (phím đi qua nguyên văn) |

## Ngôn ngữ Windows và tránh gõ đôi

Hook xử lý trên **mọi layout bàn phím**; không phụ thuộc ngôn ngữ đã cài trong Windows.

- Chỉ dùng ViFastKey: không phải đổi gì trong Windows.
- Vẫn dùng Microsoft Vietnamese IME: tắt IME đó khi gõ bằng ViFastKey (hoặc `Alt+,`
  để chuyển ViFastKey sang English), nếu không sẽ bị gõ đôi.
- Không cần cài English (US); máy chỉ có Vietnamese/Japanese/UK… vẫn gõ được.

## Game

- Thêm game vào **Ứng dụng → loại trừ**, hoặc chuyển English trước khi chơi.
- Hook có thể bị anti-cheat chặn; không nên dùng trong game có anti-cheat nghiêm ngặt.

## Cấu hình và gỡ

```text
%APPDATA%\ViFastKey\config.json       engine/macro/app profile
%APPDATA%\ViFastKey\settings-ui.json  theme/tab/tray/close-to-tray
%APPDATA%\ViFastKey\hook-state.json   trạng thái hook (không chứa nội dung gõ)
```

- Gỡ: thoát ở menu khay, xoá `ViFastKey.exe` và thư mục `%APPDATA%\ViFastKey`.
- Tắt tự khởi động: Task Manager → **Startup** → tắt **ViFastKey**.

## Giới hạn

- Hook chèn chữ Unicode + Backspace, không có preedit/TSF như bộ gõ hệ thống.
- App chạy Administrator có thể cần chạy ViFastKey bằng Administrator.
- Chưa ký Authenticode: SmartScreen/antivirus có thể cảnh báo lần đầu.
