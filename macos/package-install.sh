#!/usr/bin/env bash
# Installer nằm trong ZIP phát hành: copy ViFastKey.app vào ~/Library/Input Methods.
# Không ký lại app — ký ad-hoc lần nữa sẽ đổi CDHash và macOS sẽ hỏi lại quyền.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/ViFastKey.app"
DEST="$HOME/Library/Input Methods/ViFastKey.app"

if [ ! -d "$APP" ]; then
  echo "Không thấy ViFastKey.app cạnh install.sh." >&2
  exit 1
fi

# Process cũ vẫn giữ bundle đã bị xoá; IMK sẽ khởi động lại bản mới khi cần.
pkill -x ViFastKeyIM 2>/dev/null || true

mkdir -p "$HOME/Library/Input Methods"
rm -rf "$DEST"
cp -R "$APP" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

if ! codesign --verify --deep --strict "$DEST" >/dev/null 2>&1; then
  echo "Cảnh báo: chữ ký không hợp lệ; ký ad-hoc (macOS sẽ phải cấp lại quyền)."
  codesign --force --deep --sign - "$DEST" >/dev/null 2>&1 || true
fi

# Thứ tự quan trọng: mở app TRƯỚC rồi mới đăng ký input source.
# `open` khiến LaunchServices quét lại bundle vừa copy và xoá đăng ký TIS cũ;
# nếu đăng ký trước `open`, input source biến mất và phím đi thẳng vào app
# (người dùng thấy "gõ không ra dấu" dù app đã cài đúng).
open "$DEST" 2>/dev/null || true
sleep 2
"$DEST/Contents/MacOS/ViFastKeyIM" --repair-input-source >/dev/null 2>&1 || true

echo "Đã cài: $DEST"
echo
echo "Trạng thái input source:"
STATUS="$("$DEST/Contents/MacOS/ViFastKeyIM" --status 2>/dev/null || true)"
printf '%s\n' "$STATUS" | sed 's/^/  /'
echo
if ! printf '%s' "$STATUS" | grep -q 'enabled=true'; then
  echo "CẢNH BÁO: input source chưa bật — gõ sẽ ra chữ không dấu."
  echo "Chạy lại: \"$DEST/Contents/MacOS/ViFastKeyIM\" --repair-input-source"
  echo
fi
echo "Bước tiếp theo:"
echo "  1. Chuyển input source sang ViFastKey (menu cờ bàn phím ở thanh menu,"
echo "     hoặc Ctrl+Space). Nếu chưa thấy, đăng xuất/đăng nhập một lần."
echo "  2. Nếu macOS hỏi \"Allow ViFastKey to enable ViFastKey?\" → bấm Allow (một lần)."
echo "  3. Gõ thử: Tieengs Vieejt → Tiếng Việt."
echo
echo "Nếu vẫn ra chữ không dấu: kiểm tra input source đang là ViFastKey, không"
echo "phải ABC — phím đi thẳng vào app là dấu hiệu input method chưa bật."
echo
open "x-apple.systempreferences:com.apple.Keyboard-Settings.extension" 2>/dev/null || true
