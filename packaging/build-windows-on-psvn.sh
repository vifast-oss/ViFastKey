#!/usr/bin/env bash
# Build gói Windows trên máy `psvn` (Windows 11, Tailscale) từ macOS/Linux.
#
#   ./packaging/build-windows-on-psvn.sh              # build + test + đóng gói, tải ZIP về dist/
#   ./packaging/build-windows-on-psvn.sh --no-test    # bỏ bước cargo test
#   VFK_WIN_HOST=psvn VFK_WIN_DIR='C:/Users/ps/vifastkey' VERSION=0.1.3 ...
#
# Yêu cầu trên psvn: Rust (stable, x86_64-pc-windows-msvc), Visual Studio 2022
# (MSVC linker), tar.exe (có sẵn trong Windows 10/11). Không cần rsync/pwsh.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HOST="${VFK_WIN_HOST:-psvn}"
REMOTE_DIR="${VFK_WIN_DIR:-C:/Users/ps/vifastkey}"
VERSION="${VERSION:-0.1.3}"
ZIP_NAME="vifastkey-windows-hook-${VERSION}.zip"
RUN_TEST=1
for arg in "$@"; do
  case "$arg" in
    --no-test) RUN_TEST=0 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "Tham số lạ: $arg" >&2; exit 2 ;;
  esac
done

ssh_run() { ssh -o ConnectTimeout=15 -o BatchMode=yes "$HOST" "$@"; }

echo "==> Đồng bộ nguồn sang $HOST:$REMOTE_DIR"
# Chỉ gửi phần cần để build/đóng gói; giữ nguyên rust/target trên psvn để cache.
tar -czf - -C "$ROOT" \
  --exclude='rust/target' \
  --exclude='*/node_modules' \
  rust resources packaging windows LICENSE THIRD_PARTY_NOTICES.md \
  | ssh_run "cd $REMOTE_DIR; tar.exe -xzf -; if (\$LASTEXITCODE -ne 0) { exit \$LASTEXITCODE }"

# tar giữ mtime của macOS; nếu mtime nguồn cũ hơn artifact, cargo tưởng không
# đổi và bỏ qua build. Chạm lại mtime toàn bộ nguồn Rust sau khi giải nén.
echo "==> Cập nhật mtime nguồn Rust trên $HOST"
ssh_run "cd $REMOTE_DIR; Get-ChildItem -Path rust -Recurse -File -Include *.rs,*.toml,Cargo.lock | ForEach-Object { \$_.LastWriteTime = Get-Date }; if (\$LASTEXITCODE -ne 0) { exit \$LASTEXITCODE }"

echo "==> Build release (x86_64-pc-windows-msvc)"
ssh_run "cd $REMOTE_DIR/rust; cargo build --release -p vifastkey-settings; if (\$LASTEXITCODE -ne 0) { exit \$LASTEXITCODE }"

if [ "$RUN_TEST" = 1 ]; then
  echo "==> Test crate settings (chỉ chạy được code Windows ở đây)"
  ssh_run "cd $REMOTE_DIR/rust; cargo test -p vifastkey-settings; if (\$LASTEXITCODE -ne 0) { exit \$LASTEXITCODE }"
fi

echo "==> Smoke test: --check và --self-test"
ssh_run "cd $REMOTE_DIR; .\\rust\\target\\release\\vifastkey-settings.exe --check; if (\$LASTEXITCODE -ne 0) { exit \$LASTEXITCODE }; .\\rust\\target\\release\\vifastkey-settings.exe --self-test; if (\$LASTEXITCODE -ne 0) { exit \$LASTEXITCODE }"

echo "==> Đóng gói $ZIP_NAME"
ssh_run "cd $REMOTE_DIR; powershell -NoProfile -ExecutionPolicy Bypass -File packaging\\package-windows.ps1 -OutDir dist -Version $VERSION; if (\$LASTEXITCODE -ne 0) { exit \$LASTEXITCODE }"

echo "==> Tải ZIP về $ROOT/dist/"
mkdir -p "$ROOT/dist"
scp -q "$HOST:$REMOTE_DIR/dist/$ZIP_NAME" "$ROOT/dist/$ZIP_NAME"
unzip -l "$ROOT/dist/$ZIP_NAME"

if command -v sha256sum >/dev/null 2>&1; then
  LOCAL_SHA="$(sha256sum "$ROOT/dist/$ZIP_NAME" | awk '{print $1}')"
else
  LOCAL_SHA="$(shasum -a 256 "$ROOT/dist/$ZIP_NAME" | awk '{print $1}')"
fi
REMOTE_SHA="$(ssh_run "(Get-FileHash '$REMOTE_DIR/dist/$ZIP_NAME' -Algorithm SHA256).Hash" | tr -d '\r' | tr 'A-F' 'a-f')"
if [ "$LOCAL_SHA" != "$REMOTE_SHA" ]; then
  echo "SHA256 lệch: local=$LOCAL_SHA remote=$REMOTE_SHA" >&2
  exit 1
fi
echo "OK  sha256=$LOCAL_SHA"
echo "Xong: dist/$ZIP_NAME"
