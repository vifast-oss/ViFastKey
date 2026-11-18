#!/usr/bin/env bash
# Cài IBus engine cho user hiện tại (mặc định ~/.local).
#
# IBus 1.5.29 trên Ubuntu chỉ quét /usr/share/ibus/component, nên component XML
# được cài system-wide; mã engine vẫn nằm trong PREFIX của user. Có thể override
# bằng IBUS_COMPONENT_DIR nếu bản IBus của bạn hỗ trợ đường dẫn khác.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PREFIX="${PREFIX:-$HOME/.local}"
COMP="${IBUS_COMPONENT_DIR:-/usr/share/ibus/component}"
DEST="$PREFIX/share/vifastkey/ibus"

# Bản phát hành đóng gói kèm wheel; cài wheel trước để engine import được.
WHEEL="$(find "$HERE" -maxdepth 1 -name 'vifastkey-*.whl' -print -quit 2>/dev/null || true)"
if [ -n "$WHEEL" ]; then
    # --force-reinstall: bản hotfix giữ nguyên version nhưng đổi code.
    python3 -m pip install --user --force-reinstall "$WHEEL"
fi

mkdir -p "$DEST"
install -m 0755 "$HERE/ibus_engine.py" "$DEST/ibus_engine.py"
python3 -m py_compile "$DEST/ibus_engine.py"

# Đảm bảo GTK/Qt/X11 dùng IBus sau lần đăng nhập kế tiếp. Nếu phiên GNOME cũ
# còn kế thừa GTK_IM_MODULE=fcitx, terminal/editor/Firefox sẽ không thấy IBus.
ENV_DIR="$HOME/.config/environment.d"
mkdir -p "$ENV_DIR"
cat > "$ENV_DIR/00-vifastkey-ibus.conf" <<'EOF'
GTK_IM_MODULE=ibus
QT_IM_MODULE=ibus
QT_IM_MODULES=wayland;ibus
XMODIFIERS=@im=ibus
SDL_IM_MODULE=ibus
EOF
echo "Đã đặt IBus làm IM cho GTK/Qt/X11 (có hiệu lực sau đăng xuất/đăng nhập)."

XML_TMP="$(mktemp)"
trap 'rm -f "$XML_TMP"' EXIT
sed "s|@PREFIX@|$PREFIX|g" "$HERE/vifastkey.xml.in" > "$XML_TMP"

if [ "$(id -u)" -eq 0 ] || [ -w "$COMP" ]; then
    mkdir -p "$COMP"
    install -m 0644 "$XML_TMP" "$COMP/vifastkey.xml"
else
    sudo mkdir -p "$COMP"
    sudo install -m 0644 "$XML_TMP" "$COMP/vifastkey.xml"
fi

# Icon for the IBus panel / input source picker.
ICON_DIR="$PREFIX/share/icons/hicolor/scalable/apps"
ICON_SRC="$HERE/../../resources/brand/vifastkey-icon.svg"
# Gói phát hành không có cây resources/: nhận icon nằm cạnh install.sh.
if [ ! -f "$ICON_SRC" ] && [ -f "$HERE/vifastkey.svg" ]; then
    ICON_SRC="$HERE/vifastkey.svg"
fi
if [ -f "$ICON_SRC" ]; then
    mkdir -p "$ICON_DIR"
    install -m 0644 "$ICON_SRC" "$ICON_DIR/vifastkey.svg"
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -f -t "$PREFIX/share/icons/hicolor" >/dev/null 2>&1 || true
    fi
fi

if command -v ibus >/dev/null 2>&1; then
    if [ "$(id -u)" -eq 0 ] || [ -w "$COMP" ]; then
        ibus write-cache --system >/dev/null 2>&1 || true
    else
        sudo ibus write-cache --system >/dev/null 2>&1 || true
    fi
    ibus write-cache >/dev/null 2>&1 || true
    ibus restart >/dev/null 2>&1 || true
fi

# Trên Wayland, ibus-daemon chỉ ghi address *-unix-wayland-*. File *-unix-0
# còn sót từ phiên X11 cũ có thể trỏ daemon đã chết; ứng dụng Xwayland đọc file
# đó sẽ không kết nối được IBus (gõ tiếng Việt không có dấu). Nếu daemon trong
# file X11 không còn sống, đồng bộ sang daemon Wayland đang chạy.
sync_legacy_ibus_address() {
    [ "${XDG_SESSION_TYPE:-}" = "wayland" ] || return 0
    local wayland_file x11_file pid
    wayland_file=$(find "$HOME/.config/ibus/bus" -maxdepth 1 -name '*-unix-wayland-*' -print -quit 2>/dev/null)
    x11_file=$(find "$HOME/.config/ibus/bus" -maxdepth 1 -name '*-unix-0' -print -quit 2>/dev/null)
    [ -n "$wayland_file" ] && [ -n "$x11_file" ] || return 0
    pid=$(sed -n 's/^IBUS_DAEMON_PID=//p' "$wayland_file" | head -1)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 0
    if [ "$(sed -n 's/^IBUS_DAEMON_PID=//p' "$x11_file" | head -1)" != "$pid" ]; then
        cp "$wayland_file" "$x11_file"
        chmod 600 "$x11_file" 2>/dev/null || true
        echo "Đã đồng bộ IBus address cho ứng dụng X11/Xwayland."
    fi
}
sync_legacy_ibus_address

echo "Đã cài engine: $DEST/ibus_engine.py"
echo "Đã cài component: $COMP/vifastkey.xml"
echo "Mở IBus Preferences → Input Method → Vietnamese → ViFastKey."
