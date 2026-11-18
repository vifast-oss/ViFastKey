#!/usr/bin/env bash
# Cài adapter Wayland standalone vào ~/.local và systemd user service.
#
# Dùng được cả hai nguồn:
#   - gói phát hành (có sẵn binary + unit cạnh script) → không cần cargo;
#   - source tree (linux/wayland/ trong repo) → build release bằng cargo.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." 2>/dev/null && pwd || printf '%s' "$HERE")"
PREFIX="${PREFIX:-$HOME/.local}"
BIN="$PREFIX/bin/vifastkey-wayland"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

if [ -x "$HERE/vifastkey-wayland" ]; then
    # Gói phát hành: binary đã build sẵn, không cần toolchain Rust.
    SRC_BIN="$HERE/vifastkey-wayland"
    SRC_UNIT="$HERE/vifastkey-wayland.service"
else
    if ! command -v cargo >/dev/null 2>&1; then
        echo "Cần cargo (rustup) để build, hoặc dùng gói phát hành có sẵn binary." >&2
        exit 1
    fi
    if ! pkg-config --exists xkbcommon 2>/dev/null; then
        echo "Cần libxkbcommon-dev (Ubuntu: sudo apt install libxkbcommon-dev)." >&2
        exit 1
    fi
    echo "== build release"
    cargo build --manifest-path "$ROOT/rust/Cargo.toml" --release -p vifastkey-wayland
    SRC_BIN="$ROOT/rust/target/release/vifastkey-wayland"
    SRC_UNIT="$ROOT/linux/wayland/vifastkey-wayland.service"
fi

echo "== cài binary: $BIN"
mkdir -p "$PREFIX/bin"
install -m 755 "$SRC_BIN" "$BIN"

echo "== cài systemd user service"
mkdir -p "$UNIT_DIR"
install -m 644 "$SRC_UNIT" "$UNIT_DIR/vifastkey-wayland.service"
# Thay %h/.local bằng PREFIX thật để service dùng đúng binary vừa cài.
# (sed -i khác nhau giữa GNU/BSD → ghi qua file tạm cho portable.)
UNIT_TMP="$(mktemp)"
sed "s|%h/.local|$PREFIX|g" "$UNIT_DIR/vifastkey-wayland.service" >"$UNIT_TMP"
chmod 0644 "$UNIT_TMP"
mv "$UNIT_TMP" "$UNIT_DIR/vifastkey-wayland.service"

systemctl --user daemon-reload || true

cat <<MSG

Đã cài. Kiểm tra compositor:
  $BIN --probe

Chạy thử (foreground):
  $BIN --debug

Bật service:
  systemctl --user enable --now vifastkey-wayland.service
  journalctl --user -u vifastkey-wayland -f

Lưu ý: cần compositor hỗ trợ zwp_input_method_v2 + zwp_virtual_keyboard_v1
(Sway/wlroots; Hyprland/niri nếu --probe có protocol). GNOME/KDE dùng
IBus/Fcitx5, không dùng adapter này.
MSG
