# Packaging

Hướng dẫn và script đóng gói cho người dùng cuối:

| Gói | Nội dung | README |
|---|---|---|
| `vifastkey-windows-hook-<version>.zip` | `ViFastKey.exe` (UI + tray + hook + OSD), README, LICENSE | `packaging/windows/README.md` |
| `vifastkey-settings-windows-x64.zip` | Chỉ UI settings (CI) | `packaging/windows/settings-only-README.md` |
| `vifastkey-settings-linux-x86_64-<version>.tar.gz` | UI settings + desktop entry/icon + install script | `packaging/linux/README.md` |
| `vifastkey-uefi-x86_64.zip` | UEFI editor demo + `EFI/BOOT/BOOTX64.EFI` + install notes | `uefi/README.md` |

## Windows

```powershell
cargo build --release -p vifastkey-settings
.\packaging\package-windows.ps1
# -> dist\vifastkey-windows-hook-0.1.3.zip
```

Build trên máy Windows `psvn` qua Tailscale (từ macOS/Linux):

```bash
make windows        # = ./packaging/build-windows-on-psvn.sh
```

Script sync nguồn → build → test → đóng gói → tải ZIP về `dist/`, xem
`AGENTS.md` mục 5.

Gói **một file**: `ViFastKey.exe` (UI + tray + hook + OSD) cùng `README.md`,
`LICENSE-MIT`, `LICENSE-APACHE`, `THIRD_PARTY_NOTICES.md`. Không có `install.ps1`: chạy exe là hook tự
bật, tự thêm autostart; gỡ bằng menu khay + Task Manager → Startup.

## Linux

```bash
cargo build --release -p vifastkey-settings
./packaging/package-linux.sh
```

Gói có `README.md`, `DEVELOPER.md`, `install.sh`, `uninstall.sh`, desktop entry,
icon, `LICENSE-MIT`, `LICENSE-APACHE`, `THIRD_PARTY_NOTICES.md`.

Gói Linux **chỉ là UI cấu hình**; engine IBus/Fcitx5 cài theo `linux/ibus/` hoặc
`linux/fcitx5/`.

## UEFI

```bash
./uefi/package.sh
# dist/vifastkey-uefi-x86_64.zip
```

ZIP chứa `EFI/BOOT/BOOTX64.EFI`, `INSTALL.txt`, README và license; giải nén trực
tiếp vào USB FAT32. Đây là demo editor, không phải IME toàn hệ thống.
