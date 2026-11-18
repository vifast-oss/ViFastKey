# Windows components

Bản phát hành hiện tại là **một file portable**: `ViFastKey.exe` = UI cấu hình
(egui) + tray + OSD + keyboard hook. Build từ `cargo build --release -p
vifastkey-settings`; đóng gói bằng `packaging/package-windows.ps1`. Không cần cài
đặt, không cần Administrator, không cần input source English (US).

- `tsf/` — text service TSF preedit (C++ COM + C ABI): **legacy/reference**, không
  đóng gói trong bản phát hành mới.
- `installer/` — `install.ps1`/`uninstall.ps1` per-user: chỉ dùng khi muốn cài vào
  `%LOCALAPPDATA%\ViFastKey` + shortcut Start Menu (không nằm trong ZIP phát hành).
- Hook Replace cũ `vifastkey-replace.exe` nằm tại
  [`../rust/apps/vfk-windows-replace`](../rust/apps/vfk-windows-replace); hook hiện
  tại chạy bằng chính binary Settings (`--hook`).

Crate Rust không đặt trực tiếp trong thư mục này vì workspace root là `rust/` và
Cargo yêu cầu member phải nằm dưới workspace root. Tách workspace riêng sẽ làm
`cargo test/clippy --workspace`, CI và release phức tạp hơn mà không đổi binary.

Xem:

- [`tsf/README.md`](tsf/README.md)
- [`../rust/apps/vfk-windows-replace/README.md`](../rust/apps/vfk-windows-replace/README.md)
- [`../packaging/windows/README.md`](../packaging/windows/README.md)
