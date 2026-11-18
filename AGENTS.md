# ViFastKey — hướng dẫn cho agent

> Bộ gõ tiếng Việt: Python là oracle, Rust là bản port; adapter cho desktop/mobile/web/UEFI.
> Đọc file này trước khi sửa code hoặc deploy.

## 1. Quy ước chung

- Python (oracle): `python/` — sửa hành vi ở đây trước, sinh conformance.
- Rust (port): `rust/` — phải qua 100% `conformance/*.jsonl`.
- UEFI demo: `uefi/` — workspace riêng, dùng lại `vfk-core`; không fork engine.
- Web + deploy: `web/` (static) và `deploy/vifastkey_web/` (FastAPI).
- Ảnh/promo: `docs/promo/`.
- Tài khoản GitHub của chủ dự án đang bị khoá; khi mở khoá sẽ public theo MIT hoặc Apache-2.0.
  Không tự tạo release GitHub mới nếu chưa được yêu cầu.

## 2. Kiểm tra trước khi báo xong

```bash
# Python
cd python && python3 -m pytest -q && python3 -m ruff check .

# Rust
cd rust && cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace

# UEFI demo
make uefi-test          # self-test 15 case + UI smoke QEMU
```

- Không commit binary trong `dist/`, `deploy/vifastkey_web/downloads/`, `uefi/build/`, `uefi/target/`.
- Giữ tên asset UEFI là `vifastkey-uefi-x86_64.zip`; version nằm ở thư mục
  `/downloads/<version>/`, không thêm hậu tố version vào tên file.

## 3. Deploy web lên `jp`

Web production chạy **trực tiếp bằng Docker trên host `jp`** (không còn qua LXD):
`root@jp` → `/opt/vifastkey` → Docker Compose → Traefik của Coolify → `https://key.vifast.org/`.
Container join network ngoài tên `coolify`; domain/TLS khai báo bằng label trong
`deploy/vifastkey_web/docker-compose.yml`.

### Cách nhanh: dùng script

```bash
./deploy/vifastkey_web/deploy-jp.sh
```

Script sẽ:

1. build UEFI + đóng gói `dist/vifastkey-uefi-x86_64.zip`;
2. sync asset vào `deploy/vifastkey_web/downloads/0.1.3/` và sinh `sha256sums.txt`;
3. stage `web/` + `python/` + `downloads/` vào `/tmp/vifastkey-stage`;
4. backup `/opt/vifastkey` trên jp (bỏ `data/`, `downloads/`);
5. rsync stage → `root@jp:/opt/vifastkey/` (giữ `data/`, `downloads/`, `.env`);
6. `docker compose up -d --build`;
7. kiểm tra `/healthz`, trang chủ có UEFI, file UEFI tải được và SHA khớp local.

Có thể override:

```bash
JP_HOST=root@jp VERSION=0.1.3 ./deploy/vifastkey_web/deploy-jp.sh
```

### Cách thủ công (khi script lỗi)

```bash
# 1) Build + stage
./uefi/package.sh
./deploy/vifastkey_web/sync-downloads.sh 0.1.3
./deploy/vifastkey_web/stage.sh /tmp/vifastkey-stage

# 2) Đưa sang jp, giữ data/.env
rsync -a --delete --exclude data --exclude downloads --exclude .env \
  /tmp/vifastkey-stage/ root@jp:/opt/vifastkey/

# 3) Build + restart
ssh root@jp 'cd /opt/vifastkey && docker compose up -d --build'
```

### Kiểm tra bắt buộc sau deploy

```bash
curl -fsS https://key.vifast.org/healthz
curl -fsS https://key.vifast.org/api/meta
curl -fsS https://key.vifast.org/ | grep -F 'vifastkey-uefi-x86_64.zip'
curl -fsS https://key.vifast.org/install.sh | bash -n
curl -fsS https://key.vifast.org/install.sh | grep -c '@VIFK_'   # phải = 0
curl -fsS -o /dev/null -w '%{http_code} %{size_download}\n' \
  https://key.vifast.org/downloads/0.1.3/vifastkey-uefi-x86_64.zip
ssh root@jp 'cd /opt/vifastkey && docker compose logs --tail=80'
```

Không được chỉ nói “đã deploy” nếu chưa kiểm tra các URL trên. Nếu lỗi, xem log
container và khôi phục bản backup `deploy-jp.sh` đã tạo (nếu có).

### Lưu ý an toàn

- **Không** `--delete` khi chưa loại trừ `data/`, `downloads/`, `.env`.
- Giữ nguyên `/opt/vifastkey/data` (SQLite thống kê) và `.env`.
- `downloads` mount read-only; asset phải có trong stage.
- UID ghi `data/` là `10001` (user `app` trong container).
- Asset trong `downloads/` phải đọc được bởi UID `10001`; script sync/deploy đã
  `chmod 644` — nếu thêm file thủ công, kiểm tra lại quyền.
- Deploy có downtime ngắn trong lúc `docker compose up -d --build`.
- Container cũ trong LXD `hoctuthien-vps` chỉ còn là bản rollback; đừng deploy vào đó.

## 4. Sau khi đổi nội dung web

- Nếu sửa `web/index.html`/`style.css`/`server-demo.js`, bump query `?v=...`
  trong `web/index.html` để tránh cache.
- Nếu thêm asset, cập nhật `DOWNLOAD_PLATFORMS`/`DOWNLOAD_LABELS` trong
  `deploy/vifastkey_web/app.py` và chạy `sync-downloads.sh`.
- Nếu có thay đổi UEFI, cập nhật `uefi/docs/screenshot-*.png` và kiểm tra QR.
- Sửa `CHANGELOG.md` thì chạy `python3 web/tools/gen-changelog.py` (deploy cũng tự
  chạy) để cập nhật `web/changelog.json` — khối "Lịch sử thay đổi" theo nền tảng.
- Góp ý đã xử lý: admin nhập **Phản hồi** ở `/admin` (POST
  `/admin/feedback/{id}/reply`); có phản hồi → `status=resolved` → hiện công khai ở
  `/api/feedback/handled` và khối "Đã xử lý" trên trang chủ (mặc định đóng).

## 5. Build gói Windows trên `psvn` (Tailscale)

Máy build/kiểm tra Windows là **`psvn`** trong tailnet: Windows 11 Home, user `ps`,
Rust stable `x86_64-pc-windows-msvc`, Visual Studio 2022 (MSVC linker), `tar.exe`
có sẵn. SSH đã cấu hình trong `~/.ssh/config` (`Host psvn`, key
`~/.ssh/psvn_ed25519`) — không cần mật khẩu, không cần mở port.

```bash
./packaging/build-windows-on-psvn.sh            # build + test + đóng gói + tải ZIP về dist/
./packaging/build-windows-on-psvn.sh --no-test  # bỏ bước cargo test
```

Script làm tuần tự:

1. `tar` nguồn (`rust/ resources/ packaging/ windows/ LICENSE
   THIRD_PARTY_NOTICES.md`, bỏ `rust/target`) → `ssh psvn "tar.exe -xzf -"` vào
   `C:/Users/ps/vifastkey`;
2. `cargo build --release -p vifastkey-settings`;
3. `cargo test -p vifastkey-settings` (crate này có code `cfg(windows)` nên chỉ
   chạy đủ test trên psvn);
4. smoke test `--check` và `--self-test`;
5. `powershell -NoProfile -ExecutionPolicy Bypass -File packaging\package-windows.ps1
   -OutDir dist` → `dist/vifastkey-windows-hook-<version>.zip`;
6. `scp` ZIP về `dist/` và so SHA256 hai bên.

Làm tay khi script lỗi:

```bash
tar -czf - --exclude='rust/target' rust resources packaging windows \
  LICENSE THIRD_PARTY_NOTICES.md | ssh psvn "cd C:/Users/ps/vifastkey; tar.exe -xzf -"
ssh psvn "cd C:/Users/ps/vifastkey/rust; cargo build --release -p vifastkey-settings"
ssh psvn "cd C:/Users/ps/vifastkey; powershell -NoProfile -ExecutionPolicy Bypass -File packaging\package-windows.ps1 -OutDir dist"
scp psvn:C:/Users/ps/vifastkey/dist/vifastkey-windows-hook-0.1.3.zip dist/
```

Lưu ý:

- Shell mặc định trên `psvn` là **PowerShell 5.1**: không có `&&`, dùng `;` và
  kiểm tra `$LASTEXITCODE`; trong lệnh gửi qua `ssh` phải escape `\$`.
- `C:/Users/ps/vifastkey/rust/target` là cache build — **đừng xoá**, build
  incremental chỉ ~1 phút thay vì ~10 phút.
- `hook.rs`/`toast.rs` chỉ biên dịch trên Windows; sau khi sửa, luôn chạy build
  trên psvn (hoặc để CI job `windows-tsf-adapter` bắt lỗi).
- **Không** chạy `ViFastKey.exe` (không cờ) qua SSH: phiên SSH là session 0, cửa
  sổ/OSD không hiện trên desktop người dùng nhưng hook và autostart vẫn bật thật.
  Chỉ dùng `--check`, `--self-test`.
- OSD giữa màn hình: kiểm tra không cần desktop bằng `--osd-dump <png>` (vẽ ra
  PNG, xem được ngay trên macOS); `--osd-preview "Tiếng Việt"` hiện popup thật ~1,6 s.
  Test đầu-cuối (gõ Notepad, `Alt+,`, OSD, clipboard): `packaging/windows/session-test.ps1`.
- `agent-desktop` chỉ thấy desktop của session 1 khi user đã đăng nhập **và mở khoá**;
  session khoá thì `SendKeys`/`CopyFromScreen` trả "Access is denied" — dùng
  `--osd-dump` thay vì chụp màn hình.
- Gói phát hành là **một file** `ViFastKey.exe` (+ README/LICENSE); không còn
  `install.ps1` trong ZIP.
