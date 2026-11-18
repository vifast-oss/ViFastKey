#!/usr/bin/env bash
# ViFastKey — cài nhanh cho Linux bằng một lệnh.
#
#   curl -fsSLo /tmp/vifk.sh https://key.vifast.org/install.sh
#   less /tmp/vifk.sh          # nên xem qua trước khi chạy
#   bash /tmp/vifk.sh          # tự nhận desktop: IBus / Fcitx5 / Wayland
#
# Tùy chọn:
#   --adapter=ibus|fcitx5|wayland|settings   chọn tay (mặc định: auto)
#   --version=0.1.2                          cài đúng bản (mặc định: bản mới nhất)
#   --base-url=<url>                         dùng mirror khác key.vifast.org
#   --uninstall                              gỡ adapter đã cài cho user hiện tại
#   --deps                                   cài luôn gói hệ thống (pacman/apt/dnf/zypper)
#   --dry-run                                tải + kiểm SHA256 nhưng không ghi gì
#   --yes                                    không hỏi lại (vẫn cần TTY cho sudo)
#   --help
#
# Nguyên tắc:
#   - Không chạy bằng root; cài vào $HOME cho user hiện tại.
#   - Luôn đối chiếu sha256sums.txt của bản phát hành trước khi cài.
#   - Không tự chạy sudo khi không có TTY (pipe `curl | sh` không có stdin để
#     nhập mật khẩu). Trường hợp đó script in đúng lệnh cần chạy.
#
# Server (deploy/vifastkey_web/app.py) thay @VIFK_VERSION@ / @VIFK_BASE_URL@ khi
# trả file; nếu chạy bản trong repo thì hai giá trị dưới đây là mặc định.

if [ -z "${BASH_VERSION:-}" ]; then
  echo "ViFastKey: script này cần bash. Chạy lại: bash /tmp/vifk.sh" >&2
  exit 1
fi
set -euo pipefail

DEFAULT_VERSION='@VIFK_VERSION@'
case "$DEFAULT_VERSION" in
  *'@'*) DEFAULT_VERSION='0.1.2' ;;
esac
DEFAULT_BASE_URL='@VIFK_BASE_URL@'
case "$DEFAULT_BASE_URL" in
  *'@'*) DEFAULT_BASE_URL='https://key.vifast.org' ;;
esac

BASE_URL="${VIFK_BASE_URL:-$DEFAULT_BASE_URL}"
BASE_URL="${BASE_URL%/}"
ADAPTER=auto
VERSION="$DEFAULT_VERSION"
ACTION=install
ASSUME_YES=0
DRY_RUN=0
INSTALL_DEPS=0
ASSUME_TTY="${VIFK_ASSUME_TTY:-0}"

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_RESET=$'\033[0m'; C_DIM=$'\033[2m'; C_OK=$'\033[32m'
  C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_BOLD=$'\033[1m'
else
  C_RESET=''; C_DIM=''; C_OK=''; C_WARN=''; C_ERR=''; C_BOLD=''
fi

info() { printf '%s\n' "$*"; }
step() { printf '\n%s==>%s %s\n' "$C_BOLD" "$C_RESET" "$*"; }
warn() { printf '%sCảnh báo:%s %s\n' "$C_WARN" "$C_RESET" "$*" >&2; }
die() {
  printf '%sLỗi:%s %s\n' "$C_ERR" "$C_RESET" "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
ViFastKey cho Linux — cài bằng một lệnh.

  bash install.sh [--adapter=<ibus|fcitx5|wayland|settings>] [--version=<x.y.z>]
                  [--base-url=<url>] [--deps] [--uninstall] [--dry-run] [--yes]

Mặc định --adapter=auto: nhận desktop GNOME → ibus, KDE → fcitx5,
Sway/Hyprland/niri → wayland. Không nhận ra thì script dừng và in lựa chọn
(không đoán bừa, vì cài hai adapter cùng lúc sẽ gõ đôi).

--deps: cài luôn gói hệ thống cần thiết (ibus, fcitx5, PyGObject, python-pip…)
        bằng trình quản lý gói của distro — pacman (Arch/Manjaro), apt
        (Ubuntu/Debian), dnf (Fedora), zypper (openSUSE). Hỏi sudo một lần.

Ví dụ:
  bash install.sh                        # tự nhận
  bash install.sh --adapter=ibus         # GNOME/IBus
  bash install.sh --adapter=wayland      # Sway/Hyprland/niri
  bash install.sh --adapter=settings     # chỉ UI cấu hình (egui)
  bash install.sh --adapter=fcitx5 --deps   # Arch/KDE: cài luôn gói phụ thuộc
  bash install.sh --uninstall --adapter=ibus
  bash install.sh --dry-run              # tải + kiểm SHA256, không ghi gì

Gỡ bằng tay nếu cần: xoá ~/.local/bin/vifastkey-*, ~/.local/share/vifastkey,
~/.config/systemd/user/vifastkey-wayland.service (chi tiết trong README).
EOF
}

have() { command -v "$1" >/dev/null 2>&1; }

tty_ok() { [ -t 0 ] || [ "$ASSUME_TTY" = 1 ]; }

run() {
  if [ "$DRY_RUN" = 1 ]; then
    printf '  %s+%s' "$C_DIM" "$C_RESET"
    printf ' %q' "$@"
    printf '\n'
    return 0
  fi
  "$@"
}

confirm() {
  if [ "$ASSUME_YES" = 1 ]; then
    return 0
  fi
  if ! tty_ok; then
    return 1
  fi
  local answer
  printf '%s [y/N] ' "$1"
  read -r answer || return 1
  case "$answer" in
    y | Y | yes | YES) return 0 ;;
    *) return 1 ;;
  esac
}

# ---------------------------------------------------------------- tham số ----
while [ $# -gt 0 ]; do
  case "$1" in
    --adapter=*) ADAPTER="${1#*=}" ;;
    --adapter)
      shift
      ADAPTER="${1:-}"
      [ -n "$ADAPTER" ] || die "--adapter cần giá trị"
      ;;
    --version=*) VERSION="${1#*=}" ;;
    --version)
      shift
      VERSION="${1:-}"
      [ -n "$VERSION" ] || die "--version cần giá trị"
      ;;
    --base-url=*) BASE_URL="${1#*=}" ;;
    --base-url)
      shift
      BASE_URL="${1:-}"
      [ -n "$BASE_URL" ] || die "--base-url cần giá trị"
      ;;
    --uninstall) ACTION=uninstall ;;
    --deps | --with-deps) INSTALL_DEPS=1 ;;
    --dry-run | -n) DRY_RUN=1 ;;
    --yes | -y) ASSUME_YES=1 ;;
    --help | -h)
      usage
      exit 0
      ;;
    *)
      die "tham số không hiểu: $1 (xem --help)"
      ;;
  esac
  shift
done

BASE_URL="${BASE_URL%/}"
case "$ADAPTER" in
  auto | ibus | fcitx5 | wayland | settings) ;;
  *) die "--adapter phải là ibus, fcitx5, wayland hoặc settings (nhận '$ADAPTER')" ;;
esac
if ! [[ "$VERSION" =~ ^0\.[0-9]+\.[0-9]+$ ]]; then
  die "--version phải có dạng 0.x.y (nhận '$VERSION')"
fi

# ------------------------------------------------------------ môi trường ----
if [ "$(uname -s)" != Linux ] && [ "${VIFK_ALLOW_UNSUPPORTED_OS:-0}" != 1 ]; then
  die "Script này chỉ dành cho Linux (đang chạy trên $(uname -s)).
Windows: tải vifastkey-windows-hook-0.1.2.zip. macOS: tải vifastkey-macos-imk-universal.zip.
Xem https://key.vifast.org/#tai-ve"
fi
if [ "$(id -u)" = 0 ] && [ "${VIFK_ALLOW_ROOT:-0}" != 1 ]; then
  die "Đừng chạy bằng sudo/root: ViFastKey cài vào \$HOME cho user hiện tại.
Chạy lại bằng tài khoản thường (sudo sẽ được hỏi riêng khi cần)."
fi

[ -n "${HOME:-}" ] || die "HOME rỗng; không xác định được thư mục cài."
have tar || die "Thiếu tar."
have sha256sum || have shasum || have openssl || die "Thiếu sha256sum/shasum/openssl để kiểm tra gói."

# ------------------------------------------------------------- distro ------
# Đọc /etc/os-release trong subshell: file này định nghĩa VERSION, trùng tên với
# biến VERSION của ViFastKey — source thẳng vào shell chính sẽ làm sai version.
os_release_field() {
  local key="$1" file="${VIFK_OS_RELEASE:-/etc/os-release}"
  [ -r "$file" ] || return 0
  (
    # shellcheck disable=SC1090,SC1091
    . "$file" 2>/dev/null || exit 0
    eval "printf '%s' \"\${${key}:-}\""
  )
}

DISTRO_ID="$(os_release_field ID)"
DISTRO_LIKE="$(os_release_field ID_LIKE)"
DISTRO_PRETTY="$(os_release_field PRETTY_NAME)"

# VIFK_DISTRO_FAMILY cho phép ép tay (test, hoặc distro con chưa nhận ra).
DISTRO_FAMILY="${VIFK_DISTRO_FAMILY:-}"
if [ -z "$DISTRO_FAMILY" ]; then
  case " ${DISTRO_ID} ${DISTRO_LIKE} " in
    *" arch "* | *" manjaro "* | *" endeavouros "* | *" garuda "* | *" cachyos "* | *" artix "*) DISTRO_FAMILY=arch ;;
    *" debian "* | *" ubuntu "* | *" linuxmint "* | *" pop "* | *" kali "* | *" raspbian "* | *" zorin "* | *" elementary "*) DISTRO_FAMILY=debian ;;
    *" fedora "* | *" rhel "* | *" centos "* | *" rocky "* | *" almalinux "*) DISTRO_FAMILY=fedora ;;
    *" suse "* | *" opensuse "* | *" sles "*) DISTRO_FAMILY=suse ;;
    *) DISTRO_FAMILY=unknown ;;
  esac
fi
DISTRO_LABEL="${DISTRO_PRETTY:-${DISTRO_ID:-không rõ distro}}"

# Gói hệ thống cho từng adapter, theo distro. In mỗi gói một dòng.
deps_packages() {
  local adapter="$1"
  case "$DISTRO_FAMILY:$adapter" in
    arch:ibus) printf '%s\n' ibus python-pip python-gobject ;;
    arch:fcitx5) printf '%s\n' fcitx5 fcitx5-gtk fcitx5-qt ;;
    arch:wayland) printf '%s\n' libxkbcommon ;;
    arch:settings) printf '%s\n' libxkbcommon libglvnd wayland libx11 ;;

    debian:ibus) printf '%s\n' ibus ibus-gtk3 ibus-gtk4 python3-gi gir1.2-ibus-1.0 python3-pip ;;
    debian:fcitx5) printf '%s\n' fcitx5 fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 fcitx5-frontend-qt5 ;;
    debian:wayland) printf '%s\n' libxkbcommon0 ;;
    debian:settings) printf '%s\n' libxkbcommon0 libgl1 libwayland-client0 libx11-6 ;;

    fedora:ibus) printf '%s\n' ibus python3-gobject python3-pip ;;
    fedora:fcitx5) printf '%s\n' fcitx5 fcitx5-gtk fcitx5-qt ;;
    fedora:wayland) printf '%s\n' libxkbcommon ;;
    fedora:settings) printf '%s\n' libxkbcommon mesa-libGL libwayland-client libX11 ;;

    suse:ibus) printf '%s\n' ibus python3-gobject python3-pip ;;
    suse:fcitx5) printf '%s\n' fcitx5 fcitx5-gtk fcitx5-qt ;;
    suse:wayland) printf '%s\n' libxkbcommon0 ;;
    suse:settings) printf '%s\n' libxkbcommon0 libGL1 libwayland-client0 libX11-6 ;;
  esac
}

# Lệnh cài gói phù hợp distro (rỗng nếu chưa nhận ra distro).
deps_command() {
  local adapter="$1" pkgs
  pkgs="$(deps_packages "$adapter" | tr '\n' ' ')"
  pkgs="${pkgs% }"
  [ -n "$pkgs" ] || return 0
  case "$DISTRO_FAMILY" in
    arch) printf 'sudo pacman -S --needed %s' "$pkgs" ;;
    debian) printf 'sudo apt install %s' "$pkgs" ;;
    fedora) printf 'sudo dnf install %s' "$pkgs" ;;
    suse) printf 'sudo zypper install %s' "$pkgs" ;;
  esac
}

# Câu gợi ý đầy đủ, luôn dùng được kể cả distro lạ.
deps_suggest() {
  local adapter="$1" cmd
  cmd="$(deps_command "$adapter")"
  if [ -n "$cmd" ]; then
    printf 'chạy: %s  (distro: %s)' "$cmd" "$DISTRO_LABEL"
  else
    printf 'cài ibus/fcitx5 + thư viện phát triển bằng trình quản lý gói của distro (%s)' "$DISTRO_LABEL"
  fi
}

run_pkg_install() {
  local -a pkgs=("$@")
  case "$DISTRO_FAMILY" in
    arch) run sudo pacman -S --needed --noconfirm "${pkgs[@]}" ;;
    debian) run sudo apt-get install -y "${pkgs[@]}" ;;
    fedora) run sudo dnf install -y "${pkgs[@]}" ;;
    suse) run sudo zypper --non-interactive install "${pkgs[@]}" ;;
  esac
}

install_system_deps() {
  local adapter="$1" pkg
  local -a pkgs=()
  while IFS= read -r pkg; do
    [ -n "$pkg" ] && pkgs+=("$pkg")
  done < <(deps_packages "$adapter")

  step "Cài gói hệ thống cho ${adapter} (${DISTRO_LABEL})"
  if [ "${#pkgs[@]}" -eq 0 ]; then
    die "Chưa nhận ra distro để tự cài gói cho ${adapter}.
Cài tay các gói cần thiết (ibus/fcitx5/libxkbcommon…) rồi chạy lại không kèm --deps.
Đặt VIFK_DISTRO_FAMILY=arch|debian|fedora|suse nếu distro của bạn thuộc nhóm đó."
  fi

  info "  ${C_DIM}cần: ${pkgs[*]}${C_RESET}"
  info "  ${C_DIM}lệnh: $(deps_command "$adapter")${C_RESET}"

  if [ "$DRY_RUN" = 1 ]; then
    run_pkg_install "${pkgs[@]}"
    return 0
  fi
  if ! tty_ok; then
    die "Cần TTY để nhập mật khẩu sudo cho --deps.
Chạy lại theo cách khác:
  curl -fsSLo /tmp/vifk.sh ${BASE_URL}/install.sh
  bash /tmp/vifk.sh --adapter=${adapter} --deps"
  fi
  if ! confirm "Cài ${#pkgs[@]} gói hệ thống bằng sudo?"; then
    info "Bỏ qua --deps. Cài tay: $(deps_command "$adapter")"
    return 0
  fi

  run_pkg_install "${pkgs[@]}" || warn "Trình quản lý gói trả lỗi — cài tay rồi chạy lại."
  info "  ${C_OK}✔${C_RESET} xong bước gói hệ thống"
}

fetch() {
  local url="$1" out="$2"
  if have curl; then
    curl -fsSL --retry 2 --connect-timeout 15 -o "$out" "$url"
  elif have wget; then
    wget -q -O "$out" "$url"
  else
    die "Cần curl hoặc wget để tải gói."
  fi
}

fetch_opt() {
  # Tải file phụ (icon, README): lỗi không làm hỏng cài đặt.
  local url="$1" out="$2"
  if have curl; then
    curl -fsSL --retry 1 --connect-timeout 10 -o "$out" "$url" 2>/dev/null
  elif have wget; then
    wget -q -O "$out" "$url" 2>/dev/null
  else
    return 1
  fi
}

sha256_of() {
  local file="$1"
  if have sha256sum; then
    sha256sum "$file" | awk '{print $1}'
  elif have shasum; then
    shasum -a 256 "$file" | awk '{print $1}'
  else
    openssl dgst -sha256 -r "$file" | awk '{print $1}'
  fi
}

# ------------------------------------------------------------- nhận diện ----
detect_adapter() {
  local desktop session
  desktop="${XDG_CURRENT_DESKTOP:-}:${DESKTOP_SESSION:-}:${XDG_SESSION_DESKTOP:-}"
  session="${XDG_SESSION_TYPE:-}"
  case "$desktop" in
    *GNOME* | *gnome* | *Cinnamon* | *MATE* | *Budgie* | *Unity*) echo ibus; return 0 ;;
    *KDE* | *Plasma* | *plasma*) echo fcitx5; return 0 ;;
    *sway* | *Sway* | *Hyprland* | *hyprland* | *niri* | *river*) echo wayland; return 0 ;;
  esac
  # Không có biến môi trường: dò process đang chạy.
  if [ -n "${SWAYSOCK:-}" ] || [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || [ -n "${NIRI_SOCKET:-}" ]; then
    echo wayland
    return 0
  fi
  if have pgrep; then
    if pgrep -x fcitx5 >/dev/null 2>&1; then echo fcitx5; return 0; fi
    if pgrep -x ibus-daemon >/dev/null 2>&1; then echo ibus; return 0; fi
  fi
  # Wayland thuần không có IBus/Fcitx5: dùng adapter standalone.
  if [ "$session" = wayland ] && ! have ibus-daemon && ! have fcitx5; then
    echo wayland
    return 0
  fi
  return 1
}

if [ "$ADAPTER" = auto ]; then
  if detected="$(detect_adapter)"; then
    ADAPTER="$detected"
    info "Nhận ra desktop: ${C_BOLD}${ADAPTER}${C_RESET}${C_DIM} (đổi bằng --adapter=... nếu sai)${C_RESET}"
  else
    die "Không đoán được adapter cho desktop này (XDG_CURRENT_DESKTOP='${XDG_CURRENT_DESKTOP:-}').
Chạy lại và chọn đúng MỘT:
  --adapter=ibus       GNOME/XFCE/… dùng IBus
  --adapter=fcitx5     KDE Plasma/Xfce dùng Fcitx5
  --adapter=wayland    Sway/Hyprland/niri (zwp_input_method_v2)
  --adapter=settings   chỉ UI cấu hình (không phải bộ gõ)"
  fi
fi

case "$ADAPTER" in
  ibus) ASSET="vifastkey-ibus-linux.tar.gz" ;;
  fcitx5) ASSET="vifastkey-fcitx5-linux-x86_64.tar.gz" ;;
  wayland) ASSET="vifastkey-wayland-linux-x86_64.tar.gz" ;;
  settings) ASSET="vifastkey-settings-linux-x86_64.tar.gz" ;;
esac

ARCH="${VIFK_FORCE_ARCH:-$(uname -m)}"
if [ "$ADAPTER" != ibus ] && [ "$ARCH" != x86_64 ] && [ "$ARCH" != amd64 ]; then
  die "Gói ${ADAPTER} hiện chỉ có bản x86_64 (máy này: ${ARCH}).
Build từ source: git clone … && cd rust && cargo build --release -p vifastkey-${ADAPTER}"
fi

BIN_DIR="$HOME/.local/bin"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"
# IBus 1.5.29 (Ubuntu) chỉ quét /usr/share/ibus/component; bản khác hỗ trợ
# thư mục user nên cho phép override như install.sh của gói IBus.
IBUS_COMPONENT_DIR="${IBUS_COMPONENT_DIR:-/usr/share/ibus/component}"

archive_url() { printf '%s/downloads/%s/%s' "$BASE_URL" "$VERSION" "$1"; }

# ------------------------------------------------------------ tải + kiểm ----
WORK=""
cleanup() {
  if [ -n "$WORK" ] && [ -d "$WORK" ]; then
    rm -rf "$WORK"
  fi
}
trap cleanup EXIT

fetch_verified() {
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/vifk-install.XXXXXX")"
  local sums="$WORK/sha256sums.txt" tgz="$WORK/$ASSET"
  step "Tải ViFastKey ${VERSION} (${ADAPTER})"
  info "  ${C_DIM}$(archive_url "$ASSET")${C_RESET}"
  fetch "$(archive_url sha256sums.txt)" "$sums" ||
    die "Không tải được danh sách checksum từ ${BASE_URL}. Kiểm tra mạng hoặc dùng --version khác."
  fetch "$(archive_url "$ASSET")" "$tgz" ||
    die "Không tải được $ASSET (bản ${VERSION} chưa có trên mirror?)."

  local expected actual
  expected="$(awk -v name="$ASSET" '{ f=$2; sub(/^\*/, "", f); if (f==name) { print $1; exit } }' "$sums")"
  [ -n "$expected" ] || die "sha256sums.txt không có dòng cho $ASSET."
  actual="$(sha256_of "$tgz")"
  if [ "$expected" != "$actual" ]; then
    die "SHA256 không khớp cho $ASSET (mong đợi ${expected}, nhận ${actual}). Đã dừng."
  fi
  info "  ${C_OK}✔${C_RESET} SHA256 khớp ${C_DIM}${actual}${C_RESET}"

  step "Giải nén"
  tar -xzf "$tgz" -C "$WORK"
  TGZ="$tgz"
}

# ------------------------------------------------------------- cài đặt ----
require_pkg_installer() {
  local name="$1"
  local dir
  dir="$(find "$WORK" -maxdepth 3 -type f -name install.sh -print -quit)"
  [ -n "$dir" ] || die "Gói $name không có install.sh (gói lỗi?)."
  PKG_DIR="$(dirname "$dir")"
}

install_settings() {
  require_pkg_installer "Settings"
  step "Cài ViFastKey Settings (UI cấu hình) vào ~/.local"
  if [ "$DRY_RUN" = 1 ]; then
    info "  (dry-run) sẽ chạy: bash $PKG_DIR/install.sh"
    return 0
  fi
  (cd "$PKG_DIR" && bash ./install.sh) ||
    die "Installer của gói Settings trả lỗi — xem thông báo phía trên."
  info ""
  info "Mở bằng: ${C_BOLD}vifastkey-settings${C_RESET} hoặc menu ứng dụng → ViFastKey."
  info "${C_DIM}Gói này chỉ là UI cấu hình; bộ gõ cài bằng --adapter=ibus|fcitx5|wayland.${C_RESET}"
}

install_wayland() {
  local bin="$WORK/vifastkey-wayland" unit="$WORK/vifastkey-wayland.service"
  [ -f "$bin" ] || die "Gói Wayland thiếu binary vifastkey-wayland."
  step "Cài ViFastKey Wayland standalone vào ~/.local"
  run mkdir -p "$BIN_DIR" "$CONF_DIR/systemd/user"
  run install -m 755 "$bin" "$BIN_DIR/vifastkey-wayland"
  if [ -f "$unit" ]; then
    run install -m 644 "$unit" "$CONF_DIR/systemd/user/vifastkey-wayland.service"
  else
    warn "Gói không kèm unit systemd; chạy tay: vifastkey-wayland"
  fi
  if have systemctl; then
    run systemctl --user daemon-reload || true
    if [ "$DRY_RUN" != 1 ]; then
      if systemctl --user enable --now vifastkey-wayland.service >/dev/null 2>&1; then
        info "  ${C_OK}✔${C_RESET} systemd user service đã bật"
      else
        warn "Chưa bật được systemd user service (không có phiên systemd?). Bật sau bằng:
  systemctl --user enable --now vifastkey-wayland.service"
      fi
    fi
  fi
  if [ "$DRY_RUN" != 1 ] && [ -x "$BIN_DIR/vifastkey-wayland" ] && [ "$(uname -s)" = Linux ]; then
    step "Kiểm tra compositor"
    "$BIN_DIR/vifastkey-wayland" --probe || warn "Adapter chưa chạy được: compositor có thể thiếu zwp_input_method_v2 (GNOME/KDE nên dùng IBus/Fcitx5)."
  fi
}

install_ibus() {
  require_pkg_installer "IBus"
  step "Kiểm tra phụ thuộc IBus"
  have ibus || warn "Chưa thấy ibus — $(deps_suggest ibus)"
  if ! python3 -c 'import gi' >/dev/null 2>&1; then
    warn "Thiếu PyGObject (module 'gi') hoặc typelib của IBus.
Cài đủ gói hệ thống: bash /tmp/vfk.sh --adapter=ibus --deps
Hoặc $(deps_suggest ibus)"
  fi
  if ! python3 -m pip --version >/dev/null 2>&1; then
    die "Thiếu pip cho python3 (gói IBus cài engine bằng pip --user).
Cài đủ gói hệ thống: bash /tmp/vfk.sh --adapter=ibus --deps
Hoặc $(deps_suggest ibus)"
  fi
  # Ubuntu 24.04+/Debian 12 (PEP 668): pip từ chối --user nếu không có cờ này.
  local managed
  managed="$(python3 -c 'import os, sysconfig; print(int(os.path.exists(os.path.join(sysconfig.get_path("stdlib"), "EXTERNALLY-MANAGED"))))' 2>/dev/null || echo 0)"
  if [ "$managed" = 1 ]; then
    export PIP_BREAK_SYSTEM_PACKAGES=1
    info "  ${C_DIM}Python 'externally managed' → đặt PIP_BREAK_SYSTEM_PACKAGES=1 cho pip --user${C_RESET}"
  fi
  # Component XML phải nằm trong /usr/share/ibus/component trên IBus 1.5.29.
  if [ ! -w "$IBUS_COMPONENT_DIR" ] && [ "$DRY_RUN" != 1 ] && ! tty_ok; then
    die "IBus cần sudo để ghi ${IBUS_COMPONENT_DIR}/vifastkey.xml, nhưng không có TTY
(khi pipe 'curl | sh', stdin là chính script nên không nhập được mật khẩu).
Chạy lại theo cách khác:
  curl -fsSLo /tmp/vifk.sh ${BASE_URL}/install.sh
  bash /tmp/vifk.sh --adapter=ibus"
  fi
  step "Cài ViFastKey IBus"
  if [ "$DRY_RUN" = 1 ]; then
    info "  (dry-run) sẽ chạy: sudo bash $PKG_DIR/install.sh"
    return 0
  fi
  (cd "$PKG_DIR" && bash ./install.sh) ||
    die "Installer của gói IBus trả lỗi — xem thông báo phía trên."
  # Icon cho panel IBus (gói release không kèm sẵn).
  local icon_dir="$DATA_DIR/icons/hicolor/192x192/apps"
  if fetch_opt "$BASE_URL/brand/vifastkey-icon-192.png" "$WORK/vifastkey.png"; then
    mkdir -p "$icon_dir"
    install -m 644 "$WORK/vifastkey.png" "$icon_dir/vifastkey.png"
    have gtk-update-icon-cache && gtk-update-icon-cache -f -t "$DATA_DIR/icons/hicolor" >/dev/null 2>&1 || true
  fi
  info ""
  info "Bước tiếp theo:"
  info "  1. Đăng xuất/đăng nhập (để IBus nạp engine + biến môi trường)."
  info "  2. Settings → Keyboard → Input Sources → + → Vietnamese → ViFastKey."
  info "  3. Gõ thử: Tieengs Vieejt → Tiếng Việt."
}

relocate_fcitx5_addon() {
  local so_rel target
  case "$DISTRO_FAMILY" in
    arch) target="usr/lib/fcitx5/libvifastkey.so" ;;
    fedora | suse) target="usr/lib64/fcitx5/libvifastkey.so" ;;
    *) return 0 ;;
  esac
  so_rel="$(tar -tzf "$TGZ" | sed 's|^\./||' |
    grep -m1 -E '^usr/(lib|lib64)(/[^/]+)?/fcitx5/libvifastkey\.so$')" || true
  [ -n "$so_rel" ] || return 0
  [ "$so_rel" = "$target" ] && return 0
  info "  ${C_DIM}addon: /${so_rel} → /${target} (chuẩn thư mục của distro)${C_RESET}"
  run sudo install -Dm755 "/${so_rel}" "/${target}"
  run sudo rm -f "/${so_rel}"
}

install_fcitx5() {
  step "Kiểm tra phụ thuộc Fcitx5"
  if ! have fcitx5; then
    warn "Chưa thấy fcitx5 — $(deps_suggest fcitx5)"
  fi
  info "Addon phải nằm trong /usr (gói release dùng prefix /usr)."
  if [ "$DRY_RUN" != 1 ] && ! tty_ok; then
    die "Cần sudo để chép addon vào /usr, nhưng không có TTY.
Chạy lại: curl -fsSLo /tmp/vifk.sh ${BASE_URL}/install.sh && bash /tmp/vifk.sh --adapter=fcitx5"
  fi
  if [ "$DRY_RUN" != 1 ] && ! confirm "Chép addon ViFastKey vào /usr bằng sudo?"; then
    info "Chưa cài (bạn từ chối). Cài bằng tay:"
    info "  sudo tar -xzf $(archive_url "$ASSET") -C /"
    return 0
  fi
  step "Cài addon Fcitx5"
  run sudo tar -xzf "$TGZ" -C /
  relocate_fcitx5_addon
  if [ "$DRY_RUN" != 1 ] && have fcitx5; then
    fcitx5 -r >/dev/null 2>&1 || fcitx5 -d --replace >/dev/null 2>&1 || true
  fi
  info ""
  info "Bước tiếp theo:"
  info "  1. Mở Fcitx5 Configuration → Input Method → + → ViFastKey."
  info "  2. Đăng xuất/đăng nhập nếu chưa thấy."
  info "  3. Gõ thử: Tieengs Vieejt → Tiếng Việt."
}

# -------------------------------------------------------------- gỡ cài ----
uninstall_settings() {
  step "Gỡ ViFastKey Settings"
  run rm -f "$BIN_DIR/vifastkey-settings"
  run rm -f "$DATA_DIR/applications/vifastkey-settings.desktop"
  run rm -f "$DATA_DIR/icons/hicolor/192x192/apps/vifastkey.png"
  run rm -f "$DATA_DIR/icons/hicolor/scalable/apps/vifastkey.svg"
  if [ "$DRY_RUN" != 1 ]; then
    have update-desktop-database && update-desktop-database "$DATA_DIR/applications" >/dev/null 2>&1 || true
    have gtk-update-icon-cache && gtk-update-icon-cache -f -t "$DATA_DIR/icons/hicolor" >/dev/null 2>&1 || true
  fi
}

uninstall_wayland() {
  step "Gỡ ViFastKey Wayland standalone"
  if have systemctl && [ "$DRY_RUN" != 1 ]; then
    systemctl --user disable --now vifastkey-wayland.service >/dev/null 2>&1 || true
  fi
  run rm -f "$BIN_DIR/vifastkey-wayland"
  run rm -f "$CONF_DIR/systemd/user/vifastkey-wayland.service"
  if have systemctl && [ "$DRY_RUN" != 1 ]; then
    systemctl --user daemon-reload >/dev/null 2>&1 || true
  fi
}

uninstall_ibus() {
  step "Gỡ ViFastKey IBus"
  run rm -rf "$DATA_DIR/vifastkey"
  run rm -f "$CONF_DIR/environment.d/00-vifastkey-ibus.conf"
  run rm -f "$DATA_DIR/ibus/component/vifastkey.xml"
  if have python3; then
    if [ "$DRY_RUN" = 1 ]; then
      info "  (dry-run) sẽ chạy: python3 -m pip uninstall -y vifastkey"
    else
      python3 -m pip uninstall -y vifastkey >/dev/null 2>&1 || true
    fi
  fi
  if [ -f "$IBUS_COMPONENT_DIR/vifastkey.xml" ]; then
    if [ "$DRY_RUN" = 1 ]; then
      info "  (dry-run) sẽ xoá $IBUS_COMPONENT_DIR/vifastkey.xml (sudo nếu cần)"
    elif [ -w "$IBUS_COMPONENT_DIR" ]; then
      rm -f "$IBUS_COMPONENT_DIR/vifastkey.xml"
    elif tty_ok; then
      sudo rm -f "$IBUS_COMPONENT_DIR/vifastkey.xml"
    else
      warn "Còn $IBUS_COMPONENT_DIR/vifastkey.xml; gỡ bằng:
  sudo rm -f $IBUS_COMPONENT_DIR/vifastkey.xml"
    fi
  fi
  if [ "$DRY_RUN" != 1 ] && have ibus; then
    ibus write-cache >/dev/null 2>&1 || true
    ibus restart >/dev/null 2>&1 || true
  fi
}

uninstall_fcitx5() {
  step "Gỡ addon Fcitx5 (cần sudo)"
  # Đường dẫn thư viện khác nhau giữa Debian/Fedora/Arch → dùng glob.
  local files=(
    /usr/lib/fcitx5/libvifastkey.so
    /usr/lib64/fcitx5/libvifastkey.so
    /usr/lib/*/fcitx5/libvifastkey.so
    /usr/share/fcitx5/addon/vifastkey.conf
    /usr/share/fcitx5/inputmethod/vifastkey.conf
    /usr/share/icons/hicolor/192x192/apps/vifastkey.png
    /usr/share/icons/hicolor/512x512/apps/vifastkey.png
    /usr/share/icons/hicolor/scalable/apps/vifastkey.svg
    /usr/share/icons/hicolor/scalable/apps/org.fcitx.Fcitx5.vifastkey.svg
  )
  if [ "$DRY_RUN" = 1 ]; then
    info "  (dry-run) sẽ chạy: sudo rm -f ${files[*]}"
  elif tty_ok; then
    sudo rm -f "${files[@]}"
    have fcitx5 && fcitx5 -r >/dev/null 2>&1 || true
  else
    warn "Cần TTY cho sudo. Chạy tay:
  sudo rm -f ${files[*]}"
  fi
}

# ----------------------------------------------------------------- main ----
case "$ACTION" in
  install)
    if [ "$INSTALL_DEPS" = 1 ]; then
      install_system_deps "$ADAPTER"
    fi
    fetch_verified
    case "$ADAPTER" in
      settings) install_settings ;;
      wayland) install_wayland ;;
      ibus) install_ibus ;;
      fcitx5) install_fcitx5 ;;
    esac
    ;;
  uninstall)
    info "Gỡ ViFastKey (${ADAPTER}) cho user $(id -un)…"
    case "$ADAPTER" in
      settings) uninstall_settings ;;
      wayland) uninstall_wayland ;;
      ibus) uninstall_ibus ;;
      fcitx5) uninstall_fcitx5 ;;
    esac
    ;;
esac

if [ "$DRY_RUN" = 1 ]; then
  printf '\n%s(dry-run) Không ghi gì vào hệ thống.%s\n' "$C_DIM" "$C_RESET"
  exit 0
fi

printf '\n%s✔ Xong.%s Cấu hình/macro của bạn được giữ trong ~/.config/vifastkey.\n' "$C_OK" "$C_RESET"
printf '%sTải gói khác: %s/#tai-ve · Gỡ: bash install.sh --uninstall --adapter=%s%s\n' \
  "$C_DIM" "$BASE_URL" "$ADAPTER" "$C_RESET"
