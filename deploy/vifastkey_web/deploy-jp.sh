#!/usr/bin/env bash
# Deploy ViFastKey web lên host jp (chạy trực tiếp trên docker của jp,
# KHÔNG còn dùng LXD container như trước).
#
#   ./deploy/vifastkey_web/deploy-jp.sh
#   JP_HOST=root@jp VERSION=0.1.2 ./deploy/vifastkey_web/deploy-jp.sh
#
# Yêu cầu trên host jp:
#   - docker + docker compose plugin
#   - network ngoài tên `coolify` (do Coolify tạo) để Traefik nhận label
#   - /opt/vifastkey đã tồn tại với data/ + downloads/ (state giữ nguyên)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
VERSION="${VERSION:-$(sed -n 's/^version = "\([^"]*\)"/\1/p' "$ROOT/rust/Cargo.toml" | head -1)}"
JP_HOST="${JP_HOST:-root@jp}"
REMOTE_APP="${REMOTE_APP:-/opt/vifastkey}"
LOCAL_STAGE="${LOCAL_STAGE:-/tmp/vifastkey-stage}"
SITE="${SITE:-https://key.vifast.org}"
STAMP="$(date +%Y%m%d-%H%M%S)"

echo "==> Build UEFI + stage web ($VERSION)"
"$ROOT/uefi/package.sh"
"$ROOT/deploy/vifastkey_web/sync-downloads.sh" "$VERSION"
"$ROOT/deploy/vifastkey_web/stage.sh" "$LOCAL_STAGE"

echo "==> Backup $REMOTE_APP trên $JP_HOST (bỏ data/downloads)"
ssh "$JP_HOST" "cd /opt && tar --exclude=vifastkey/data --exclude=vifastkey/downloads \
  -czf /tmp/vifastkey-before-$STAMP.tgz vifastkey"

echo "==> Rsync stage -> $JP_HOST:$REMOTE_APP"
rsync -a --delete --exclude data --exclude downloads --exclude .env \
  "$LOCAL_STAGE/" "$JP_HOST:$REMOTE_APP/"

echo "==> Rsync asset tải (downloads/) -> $JP_HOST:$REMOTE_APP/downloads"
# rsync ở trên cố ý bỏ qua downloads/ để giữ state; asset phải sync riêng,
# nếu không trang sẽ tiếp tục phục vụ bản ZIP cũ.
rsync -a "$ROOT/deploy/vifastkey_web/downloads/" "$JP_HOST:$REMOTE_APP/downloads/"
ssh "$JP_HOST" "chown -R root:root $REMOTE_APP/downloads/ 2>/dev/null || true"

echo "==> Rebuild + restart container"
ssh "$JP_HOST" "cd $REMOTE_APP && docker compose up -d --build"

echo "==> Verify $SITE"
# Container vừa recreate: Traefik có thể trả 503 vài giây trong lúc uvicorn khởi
# động, nên chờ /healthz trả 200 trước khi kiểm nội dung (tránh deploy "lỗi" oan).
READY=0
for _ in $(seq 1 30); do
  if curl -fsS --max-time 5 "$SITE/healthz" >/dev/null 2>&1; then
    READY=1
    break
  fi
  sleep 2
done
if [ "$READY" != 1 ]; then
  echo "Site chưa healthy sau 60s: $SITE/healthz" >&2
  exit 1
fi
curl -fsS "$SITE/" | grep -F 'panel-uefi' >/dev/null

# Script cài một lệnh cho Linux: phải thay hết placeholder và đúng cú pháp bash.
TMP_INSTALL="$(mktemp -t vifastkey-install-remote).sh"
TMP_ZIP="$(mktemp -t vifastkey-uefi-remote).zip"
trap 'rm -f "$TMP_INSTALL" "$TMP_ZIP"' EXIT
curl -fsSL "$SITE/install.sh" -o "$TMP_INSTALL"
if grep -qF '@VIFK_' "$TMP_INSTALL"; then
  echo "install.sh còn placeholder @VIFK_*" >&2
  exit 1
fi
bash -n "$TMP_INSTALL"
grep -qF 'ViFastKey' "$TMP_INSTALL"
echo "install.sh OK: $(wc -c < "$TMP_INSTALL") bytes"

curl -fsSL "$SITE/downloads/$VERSION/vifastkey-uefi-x86_64.zip" -o "$TMP_ZIP"

LOCAL_ZIP="$ROOT/dist/vifastkey-uefi-x86_64.zip"
if command -v sha256sum >/dev/null 2>&1; then
  LOCAL_SHA="$(sha256sum "$LOCAL_ZIP" | awk '{print $1}')"
  REMOTE_SHA="$(sha256sum "$TMP_ZIP" | awk '{print $1}')"
else
  LOCAL_SHA="$(shasum -a 256 "$LOCAL_ZIP" | awk '{print $1}')"
  REMOTE_SHA="$(shasum -a 256 "$TMP_ZIP" | awk '{print $1}')"
fi
test "$LOCAL_SHA" = "$REMOTE_SHA"
echo "UEFI asset OK: $(wc -c < "$TMP_ZIP") bytes, sha256=$REMOTE_SHA"

echo "==> Deploy xong. Backup: /tmp/vifastkey-before-$STAMP.tgz (trên $JP_HOST)"
