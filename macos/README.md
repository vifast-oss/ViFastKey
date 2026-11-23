# ViFastKey cho macOS (IMK)

Adapter macOS **thật** cho ViFastKey: một Input Method Kit app chạy trong
`~/Library/Input Methods`, nhận phím qua `IMKInputController`, gọi engine Rust qua C ABI và
áp `Action` lên text client.

```
NSEvent ──► ViFastKeyInputController ──► VfkEngine (C ABI) ──► ActionApplier ──► NSTextInputClient
                    │                                    │
                    ├─ app id / focus                     ├─ marked text (preedit)
                    ├─ menu Telex/VNI/toggle              └─ insert/commit/backspace
                    └─ config JSON
```

Không có logic tiếng Việt trong Swift. Swift chỉ chuyển key, gọi engine và áp `Action`.

## Yêu cầu

- macOS 12+ (đã build/test trên macOS 27, Apple Silicon).
- Xcode Command Line Tools (`swiftc`), Rust 1.89+.
- Build mặc định theo kiến trúc hiện tại (`arm64` hoặc `x86_64`).

## Build

```bash
# từ repo root
./macos/build.sh
```

Kết quả:

- `macos/build/ViFastKey.app` — IMK app đã ký ad-hoc.
- `macos/build/vifastkey-selftest` — self-test headless.

Build gồm:

1. `cargo build --release -p vfk-ffi` → `libvifastkey.a`.
2. `swiftc` compile `Sources/*.swift`, link staticlib + `Cocoa` + `InputMethodKit`.
3. Copy `Info.plist`, icon `.icns` + TIFF/PNG vào bundle (`make_icns.sh`).
4. Chạy self-test.

## Đóng gói universal2 / phát hành

```bash
./macos/package.sh
# -> macos/build/ViFastKey-macos-universal.zip
```

ZIP tự chứa `ViFastKey.app` + `install.sh` + `uninstall.sh` + `README.md` để người
dùng cuối chỉ cần giải nén và chạy installer.

Build cả arm64 + x86_64, lipo app, ký ad-hoc. Ký/notarize bản phát hành:

```bash
SIGN_ID="Developer ID Application: ..." \
NOTARY_PROFILE="vifastkey-notary" \
./macos/package.sh
```

## Cài

```bash
./macos/install.sh
```

Script copy app vào `~/Library/Input Methods/ViFastKey.app` và đăng ký input source
bằng `TISRegisterInputSource`. Script **không** tự bật input source: trên macOS mới,
việc bật một input method bên thứ ba phải do người dùng làm trong System Settings
(hộp thoại Allow). Runtime cũng không gọi `TISEnableInputSource` mỗi lần khởi động.

Sau đó:

1. **Đăng xuất/đăng nhập một lần** để macOS làm mới danh sách input source.
2. **System Settings → Keyboard → Input Sources → chọn ViFastKey**.
3. Nếu chưa thấy, chạy lại:
   ```bash
   "$HOME/Library/Input Methods/ViFastKey.app/Contents/MacOS/ViFastKeyIM" --repair-input-source
   killall TextInputMenuAgent
   ```
4. Mở Preferences trực tiếp (kể cả khi chưa chọn input source):
   ```bash
   "$HOME/Library/Input Methods/ViFastKey.app/Contents/MacOS/ViFastKeyIM" --preferences
   ```

Kiểm tra:

```bash
./macos/doctor.sh

# Trạng thái thật theo TIS (entry trong prefs có thể sai lệch)
"$HOME/Library/Input Methods/ViFastKey.app/Contents/MacOS/ViFastKeyIM" --status
```

### Sự cố: macOS hỏi "Allow ViFastKey to enable ViFastKey?" nhiều lần

Đây là hộp thoại **của macOS** cho mọi input method bên thứ ba (Squirrel, GõViệt...
cũng gặp), không phải lỗi logic của engine. macOS hỏi khi input source được bật
lần đầu; câu trả lời được gắn với **danh tính chữ ký code** của app, không phải
tên app.

Hộp thoại lặp lại khi:

- app được build/cài lại — chữ ký ad-hoc có CDHash đổi mỗi lần build, macOS coi
  là app mới và hỏi lại;
- còn nhiều bản `ViFastKey.app` (repo `macos/build/`, `~/Downloads`, `/Applications`);
- chưa đăng xuất/đăng nhập sau khi cài — session đang chạy vẫn giữ đăng ký cũ;
- bản `install.sh` cũ ký lại sau khi copy và chạy đăng ký 3 lần mỗi lần cài;
- bản cũ gọi `TISRegisterInputSource` + `TISEnableInputSource` ở **mỗi lần app
  khởi động** — mỗi lần IMK khởi động lại app có thể là một lần macOS hỏi lại.

Cách xử lý một lần:

```bash
pkill -x ViFastKeyIM 2>/dev/null || true
rm -rf "$HOME/Library/Input Methods/ViFastKey.app"
```

1. Xoá ViFastKey khỏi **System Settings → Keyboard → Text Input → Edit** (nếu còn).
2. Cài lại đúng một lần: `./macos/install.sh`.
3. **Đăng xuất rồi đăng nhập** (hoặc restart). Đây là bước quyết định — macOS chỉ
   ghi nhận input source mới sau khi session được tạo lại.
4. Thêm ViFastKey trong Input Sources và bấm **Allow** đúng một lần.

Nếu vẫn lặp lại, kiểm tra app có crash không (crash → IMK khởi động lại app):

```bash
ls -t ~/Library/Logs/DiagnosticReports/ViFastKeyIM* 2>/dev/null | head
log show --last 30m --predicate 'process == "ViFastKeyIM"' --style compact
```

### Google Docs gõ ra chữ không dấu (Sheets vẫn đúng)

Google Docs vẽ tài liệu bằng canvas và giữ một editable ẩn. Trên Chrome,
`selectedRange` vẫn trả range hợp lệ nhưng cửa sổ surrounding chỉ **1 ký tự**,
nên `check_replace` không xác minh được vùng cần xoá; planner fail-safe và nhả
phím gốc — kết quả là `vieejt` thay vì `việt`. Google Sheets không bị vì ô nhập
là `<textarea>` thật, có surrounding đầy đủ.

Adapter không hard-code tên app: nó thăm dò khả năng của client
(`selectedRange` ở `activateServer` và ở mỗi ranh giới từ) rồi chuyển riêng
phiên đó sang **Preedit** (composition) — đường chuẩn của IMK, cũng là đường mọi
IME CJK dùng trong trình duyệt. Không cần đổi cấu hình. Kiểm tra bằng log:

```bash
log show --last 5m --predicate 'process == "ViFastKeyIM"' --style compact \
  | grep -E 'output mode|fail-safe'
# output mode=0 app=com.google.Chrome surrounding=false   ← Docs, Preedit
# output mode=1 app=com.google.Chrome surrounding=true    ← Sheets, Replace
```

Nếu log vẫn ghi `surrounding=true` khi gõ trong Docs thì client có trả range
nhưng nội dung không phải tài liệu — gửi kèm dòng `fail-safe` để biết nhánh nào
chạy. Ép `"output_mode": "preedit"` trong config là cách khoanh vùng nhanh:
preedit đúng mà replace sai nghĩa là client không xác minh được surrounding.

Muốn tắt hẳn Preedit (chấp nhận chữ thô ở app không xác minh được): bỏ tick
**menu input method → “Tự chuyển Preedit khi app không xác minh được vùng xoá”**,
hoặc đặt `"preedit_when_no_surrounding": false` trong config. Mặc định bật vì tắt
sẽ làm Google Docs quay lại lỗi cũ.

### Gạch chân của Preedit

Preedit **luôn có gạch chân**, và adapter không tắt được: cả AppKit (TextEdit,
Notes) lẫn Chrome đều tự vẽ gạch chân cho marked text và bỏ qua
`NSUnderlineColor`. Google Docs vẽ màu đen, Chrome vẽ màu xanh cho
contenteditable. Vì vậy adapter **không** gắn attribute gạch chân nào — nó chỉ
gây nhiễu.

Đây là lý do Preedit chỉ được bật cho client thật sự cần (không xác minh được
vùng xoá). Ô nhập thường, Google Sheets và Notes dùng Replace nên **không** có
gạch chân.

**Hạn chế đã biết**: tín hiệu “client không giữ nổi cả từ” chỉ xuất hiện từ phím
thứ 3 của từ đầu tiên, nên **2 ký tự đầu** của từ đầu tiên trong một phiên Docs
**hoàn toàn mới** vẫn có thể ra thô. Adapter nhớ client/app bằng associated object
+ gợi ý theo bundle id và không tự quay lại Replace giữa phiên, nên khi Docs tạo
lại input context (click, đổi tab, autosave) phiên mới giữ Preedit; các từ sau và
các lần quay lại đều đúng. Nếu vẫn mất dấu sau 7–8 dòng, gửi kèm:

```bash
log show --last 10m --predicate 'process == "ViFastKeyIM"' --style compact   | grep -E 'output mode|fail-safe|plan=' | tail -80
```

cùng phiên bản macOS, Chrome và ViFastKey (`--status`).

### Một app không hiện chữ khi gõ

- Kiểm tra input source đang chọn đúng ViFastKey trong app đó; bật
  **Automatically switch to a document's input source** có thể làm macOS đổi
  input source theo cửa sổ.
- App rich text (Notes, NSTextView) cần buffer preedit dạng `NSAttributedString`;
  truyền `String` làm buffer bị nuốt ở một số client. `ImkTextClient` đã chuyển
  sang attributed string.
- App Electron (OpenCode, VS Code, Claude Desktop…) có lỗi composition riêng của
  Electron trên macOS. Thử click ra ngoài rồi vào lại ô nhập, hoặc kiểm tra IME
  trong Terminal/iTerm để phân biệt lỗi app với lỗi bộ gõ.
- Gửi kèm log khi báo lỗi:
  ```bash
  log show --last 10m --predicate 'process == "ViFastKeyIM"' --style compact
  ```

Khi phát triển (build lại liên tục), ký bằng **một identity cố định** thay vì
ad-hoc để macOS giữ quyền qua các lần build:

```bash
security find-identity -v -p codesigning          # xem identity có sẵn
VFK_CODESIGN_IDENTITY="Apple Development: Tên (TEAMID)" ./macos/build.sh
```

`build.sh` tự dùng Apple Development/Developer ID nếu máy có; ad-hoc chỉ là
fallback. Bản phát hành vẫn phải ký Developer ID + notarize (`package.sh`).

## Dùng

- Gõ Telex/Simple Telex/VNI như engine.
- **Alt+,**: bật/tắt tiếng Việt (lưu theo app).
- Menu input method:
  - Bật/tắt tiếng Việt.
  - Chọn Telex / Simple Telex / VNI / VIQR.
  - Mở Preferences, file JSON, nạp lại cấu hình.
  - Clipboard: bỏ dấu, NFC, VIQR ↔ Unicode, TCVN3 → Unicode.
  - Mở Input Sources.
- Escape trả raw và **không** forward Esc.
- Backspace xoá ký tự hiển thị, giữ dấu.
- Mặc định **Replace** (không gạch chân) giống Android/Windows; đổi trong
  **Cấu hình → Chữ đang gõ** hoặc `"output_mode": "replace" | "preedit"` trong
  file JSON.
- Replace commit thẳng bằng `insertText(replacementRange:)` (một range UTF-16),
  không tạo marked text.
- Preedit (gạch chân) là opt-in, dùng khi app xử lý replace range không ổn định.
  Terminal/iTerm, Electron (VS Code, Slack, Discord, Notion) và Firefox mặc định
  Preedit; có thể override từng app bằng `app_profiles`.
- Client không cung cấp surrounding text (`selectedRange` = `NSNotFound`, ví dụ
  Google Docs) tự chuyển sang Preedit cho phiên đó: Replace không xác minh được
  vùng xoá nên planner fail-safe và nhả phím thô — chữ ra không dấu. Google
  Sheets vẫn dùng Replace vì ô nhập là textarea thật. Cùng bundle id Chrome nên
  việc chọn mode làm theo khả năng thật của client, không theo app profile.
- Backspace qua từ gõ sai: xoá hết từ mới + dấu cách sẽ khôi phục từ trước để
  sửa tiếp (cả Replace và Preedit).
- Preedit (khi bật) được IMK vẽ gạch chân; Enter/dấu cách/click/focus commit đúng.
- Secure input/password: reset preedit và pass-through, không commit chữ vào field mật khẩu.

## Cấu hình

`~/Library/Application Support/ViFastKey/config.json`

File mẫu được tạo lần chạy đầu. Các trường giống
[`../docs/CONFIG.md`](../docs/CONFIG.md), gồm `input_method`, `tone_style`, `spell_check`,
`allow_coda_k`, `macro_digits`, `macro_undo`, `macros`, `unicode_form`, `app_profiles`...

IMK poll mtime 1 giây và tự nạp lại khi file đổi; **Nạp lại cấu hình** trong menu
vẫn dùng được để ép reload. Không cần khởi động lại app.

## Test

### Headless

```bash
./macos/build/vifastkey-selftest
```

Các ca hiện có:

```
telex, d-stroke (vcdd/ddc/NDD), english (coffee/banana),
open-uo (duow/thuow), shaped-vowel (aw/aws), vni (Vie65t/nam2024),
macro, escape pass-key, backspace, key mapping, app profile chrome,
charset VIQR encode/decode, replace committed text
```

### Thủ công trên app thật

| App | Việc cần thử |
|---|---|
| TextEdit | `Tieengs Vieejt`, Backspace, dấu cách, Enter, Esc |
| Chrome/Edge | ô địa chỉ + contenteditable; kiểm tra không lặp từ |
| Terminal | gõ lệnh, Enter, Ctrl+C; preedit không làm mất ký tự |
| VS Code/Slack/Discord | gõ nhanh, backspace, chuyển focus |
| Password field | phải pass-through hoàn toàn |
| Minecraft/game | thêm vào `excluded_apps` hoặc profile `vietnamese=false` |
| NFD config | `unicode_form=NFD`, kiểm tra dấu và backspace |

### Log

```bash
log stream --predicate 'process == "ViFastKeyIM"' --level debug
```

## Đóng gói / phát hành

- Bundle ID: `app.vifastkey.inputmethod.ViFastKey`.
- Input source ID: `app.vifastkey.inputmethod.ViFastKey`.
- Connection: `app.vifastkey.inputmethod.ViFastKey_Connection`.
- Controller: `ViFastKeyInputController`.
- Hiện ký **ad-hoc** để chạy local. Muốn phát hành:
  1. Ký `Developer ID Application` + hardened runtime.
  2. Notarize bằng `notarytool`, staple.
  3. Build universal2 (cần thêm target Rust `x86_64-apple-darwin`).
  4. Đóng gói `.pkg` hoặc `.dmg`, hướng dẫn cài vào `~/Library/Input Methods`.
- Ad-hoc signature có thể làm macOS không lưu trạng thái enable sau khi logout; dùng
  Developer ID để TCC/input-source ổn định.

## Giới hạn hiện tại

- Chưa có event-tap fallback cho app không hỗ trợ IMK; ưu tiên IMK vì đây là API chuẩn.
- Chưa có candidate window/suggestion bar (không cần cho Telex/VNI cơ bản).
- App id lấy từ `NSWorkspace.frontmostApplication`; một số app đặc biệt có thể trả id
  không ổn định — dùng `app_profiles` với bundle id/alias.
- Chưa có auto-update; preferences AppKit có kiểu gõ/dấu, Unicode NFC/NFD, chính tả,
  macro, auto-restore English, app loại trừ, default Việt/Anh, restore sau dấu cách.
  App profile/charset nâng cao vẫn dùng file JSON; Windows/Linux có `vifastkey-settings`
  đầy đủ hơn.
- Chưa ký Developer ID/notarize; xem mục trên.
- Lần đầu cần logout/login để macOS refresh input source.

## Gỡ

```bash
./macos/uninstall.sh
```

Cấu hình vẫn giữ tại `~/Library/Application Support/ViFastKey/`; xoá thủ công nếu muốn.

## Học từ ViFastTts

- Tách engine thuần, adapter mỏng; test headless trước khi test app thật.
- Config typed/versioned, ghi atomic, có backup; lỗi config fallback default.
- Ưu tiên IMK trước event tap; không đánh đổi quyền Accessibility nếu không cần.
- Stable signing/bundle id quan trọng với TCC; không dùng ad-hoc cho bản phát hành.
- Doctor/self-test và hướng dẫn cài rõ ràng; không log nội dung từ.
