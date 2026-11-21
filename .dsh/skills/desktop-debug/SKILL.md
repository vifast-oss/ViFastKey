---
name: desktop-debug
description: Use when debugging ViFastKey by actually driving the GUI on this Mac — reproducing an input-method bug in Notes/TextEdit/Chrome/Google Docs/Facebook, checking whether preedit shows an underline, verifying that a rebuilt adapter behaves, or automating a browser page. Covers agent-desktop (native accessibility tree, any app), agent-browser (Chrome via CDP), the headless Mac Mini display/lock traps, and the ViFastKey-specific recipe for typing through the IME and reading its log.
---

# Debug bằng GUI thật (agent-desktop + agent-browser)

Hai CLI đã cài sẵn trên máy này. Dùng chúng thay vì tự viết `CGEventPost`/`osascript` —
cách tự chế đã gây ra click nhầm thành chuột phải và gõ chữ không qua bộ gõ.

| Công cụ | Dùng khi |
|---|---|
| `agent-desktop` | App native (Notes, TextEdit, System Settings, Finder, Terminal), hoặc cần đọc accessibility tree của **bất kỳ** app nào kể cả Chrome |
| `agent-browser` | Trang web trong Chrome: mở URL, đọc text, click/fill theo `@eN`, chụp ảnh trang |

Cả hai in **một JSON envelope** (`ok`, `data` hoặc `error`). Vòng lặp là: quan sát → hành động → quan sát lại.

## 0. Kiểm tra trước khi làm gì

```bash
agent-desktop status
```

Phải thấy `accessibility: granted` và `screen_recording: granted`. Thiếu thì nhờ người dùng cấp
trong System Settings → Privacy & Security (quyền gắn với tiến trình `node` đang chạy `dsh web`).

Đọc skill đi kèm **trước khi** đoán cờ:

```bash
agent-desktop skills get desktop          # core: snapshot/ref loop, retry, headless vs headed
agent-desktop skills get platform         # khác biệt theo OS (macOS)
agent-desktop <command> --help            # cờ của từng lệnh
agent-browser skills get core             # core của agent-browser
```

## 1. agent-desktop — app native

```bash
agent-desktop snapshot -i --compact                 # cây rút gọn, chỉ node tương tác
agent-desktop snapshot --skeleton --app "Notes" -i  # bản đồ nông, children_count ở nhánh bị cắt
agent-desktop snapshot --root @s1abc:e3 -i          # khoan vào một vùng
agent-desktop find --role button --name "Chia sẻ"   # tìm theo role/tên
agent-desktop get @s1abc:e12 --property value       # đọc text/value
agent-desktop click @s1abc:e12                      # click theo ref
agent-desktop type @s1abc:e12 "xin chào"            # gõ vào element
agent-desktop screenshot --app "Notes" --out /tmp/notes.png
```

- Ref có dạng `@<snapshot_id>:eN`, **chỉ sống trong một snapshot**. UI đổi thì snapshot lại.
- `STALE_REF` = element đã mất; `AMBIGUOUS_TARGET` = có element trùng; cả hai đều phải snapshot lại,
  đừng lặp lại ref cũ.
- Mặc định là **headless** (gọi accessibility, không lấy focus, không gõ phím thật). Chỉ thêm
  `--headed` khi thật sự cần chuột/di chuột/kéo, và chỉ khi người dùng đồng ý.
- Retry chỉ khi `disposition.retry == "safe"` (tức `not_delivered`). Các trường hợp khác có thể đã
  tác động rồi — đọc lại state trước khi làm lại.

## 2. agent-browser — trang web

```bash
export AGENT_BROWSER_SESSION="$(agent-browser session id --scope worktree --prefix vfk)"

agent-browser open https://docs.google.com/document/d/<id>/edit
agent-browser snapshot -i                 # thấy @e1, @e2, ...
agent-browser click @e3
agent-browser fill @e5 "vieejt"
agent-browser keyboard type "hoafng"      # gõ phím thật, KHÔNG cần selector
agent-browser keyboard inserttext "..."   # chèn text, KHÔNG phát key event
agent-browser screenshot /tmp/page.png
agent-browser close
```

- **Luôn đặt session riêng** như trên: session mặc định dùng chung cho mọi agent trên máy và
  tồn tại qua các cuộc hội thoại, dễ giẫm chân nhau.
- `keyboard type` phát key event thật → **đi qua bộ gõ** (dùng khi test IME).
  `keyboard inserttext` và `fill` chèn thẳng text → **bỏ qua bộ gõ** (chỉ dùng để dựng cảnh, không
  dùng để test IME).

## 3. Máy Mac Mini headless — ba cái bẫy

Máy này **không cắm màn hình**. macOS tự dựng display ảo tên `Headless1366` (2732×1536), nên
framebuffer vẫn có — không cần HDMI dummy plug.

```bash
system_profiler SPDisplaysDataType | grep -A6 Headless   # thấy "Display Asleep: Yes" là đang ngủ
caffeinate -u -t 3                                       # đánh thức display (không cần quyền)
screencapture -x /tmp/s.png                              # ảnh đen = display ngủ, không phải lỗi quyền
```

Ba bẫy, theo thứ tự hay gặp:

1. **Display ngủ** → `screencapture` ra ảnh đen vài chục KB. Gọi `caffeinate -u -t 3` rồi chụp lại.
   Ảnh thật nặng vài MB.
2. **Màn hình khoá** → `CGEventPost`, `osascript`, `agent-desktop --headed` đều bị secure input chặn.
   Kiểm tra: `ioreg -n Root -d1 -a | grep -A1 CGSSessionScreenIsLocked`.
   **Không tự unlock được** kể cả khi biết mật khẩu — phải có người gõ thật hoặc VNC.
   `agent-desktop` headless (semantic) vẫn đọc được cây AX khi khoá, nhưng không thao tác được.
3. **Display ngủ lại sau 10 phút** (`pmset -g` → `displaysleep 10`). Chụp lại thì `caffeinate -u` trước.

Muốn agent tự chủ hoàn toàn trên máy này: người dùng phải tắt khoá màn hình
(System Settings → Lock Screen → Require password = Never) và `sudo pmset -a displaysleep 0`.

## 4. Test bộ gõ ViFastKey — công thức

### 4.1 Chọn đúng input source

```bash
"$HOME/Library/Input Methods/ViFastKey.app/Contents/MacOS/ViFastKeyIM" --status
# app.vifastkey.inputmethod.ViFastKey: enabled=true selected=true
```

Nếu `enabled=false` hoặc không thấy: `--repair-input-source`. Nếu menu cờ bàn phím chưa có
ViFastKey thì phải logout/login một lần.

### 4.2 Gõ **qua** bộ gõ

Điều bắt buộc: phát **virtual keycode**, không phát unicode string.

- ✅ `agent-browser keyboard type "hoafng"` — key event thật, đi qua IME.
- ✅ `agent-desktop type <ref> "hoafng"` — như trên.
- ❌ `keyboard inserttext`, `fill`, `CGEventKeyboardSetUnicodeString`, `osascript keystroke "..."` —
  chèn thẳng text, **bỏ qua bộ gõ**, test sẽ "pass" giả.

Chuỗi test chuẩn của dự án: `hoafng anh vox vux` → phải ra `Hoàng anh võ vũ`;
`vieejt nam` → `việt nam`; `tieengs vieejt` → `tiếng việt`.

### 4.3 Đọc log của adapter

```bash
log stream --level debug --style compact \
  --predicate 'subsystem == "app.vifastkey.inputmethod.ViFastKey"' > /tmp/vfk.log 2>&1 &
```

Mỗi phím in một dòng (mức `debug`, **không chứa nội dung người dùng**):

```
plan=3 reason=replace-verified app=com.apple.Notes mode=replace snap=true \
  beforeLen=3 appLen=3 appHasDisplay=true
```

Đọc nhanh:

| Dấu hiệu | Nghĩa |
|---|---|
| `reason=replace-verified` | Replace chạy đúng, không gạch chân |
| `reason=engine-pass` | Phím đi thẳng vào app (bình thường với chữ không dấu) |
| `reason=preedit` | Đang composition (có gạch chân) |
| `reason=replace-surrounding-mismatch` + `fail-safe` | App không xác minh được vùng xoá → **nhả phím thô** |
| `appLen` không tăng theo `beforeLen` | Client không giữ được cả từ → Replace không thể chạy |
| `snap=false` | Client không có surrounding text (canvas, Docs) |

`fail-safe` được ghi ở mức `notice` nên vẫn còn trong `log show --last 10m` sau khi tắt stream.

### 4.4 Chụp bằng chứng có gạch chân hay không

Gạch chân composition rất mảnh, ảnh toàn màn hình không thấy. Chụp vùng rồi phóng:

```bash
screencapture -x -R 380,360,320,60 /tmp/zoom.png    # -R x,y,w,h theo point (logical)
sips -Z 1280 /tmp/zoom.png --out /tmp/zoom-big.png
```

`-R` dùng toạ độ **point** (màn hình 1366×768), còn ảnh chụp ra là pixel Retina (2732×1536) —
đừng nhầm hệ toạ độ.

## 5. Những gì đã học được (đừng lặp lại)

- **Google Docs không trả `selectedRange` = `NSNotFound`** như tài liệu cũ trong repo ghi. Nó trả
  một range hợp lệ nhưng cửa sổ surrounding chỉ **1 ký tự**, nên `check_replace` luôn mismatch và
  Replace fail-safe. Docs **chỉ chạy được ở Preedit**.
- **Gạch chân trong Preedit**: Chrome tôn trọng `NSUnderlineColor = clear` cho ô nhập thường, nhưng
  **Google Docs tự vẽ gạch chân đen** cho composition — không có attribute nào tắt được.
- `osascript`/System Events cần quyền Accessibility **cho chính `osascript`**, không chỉ cho `node`;
  nó có thể chạy lúc được lúc không. `agent-desktop` ổn định hơn.
- Click tự chế bằng `CGEventPost` trên máy này hay bị hiểu thành chuột phải (mở menu ngữ cảnh).
  Dùng `agent-desktop click` / `agent-browser click` thay vì tự post mouse event.
- `open "$HOME/Library/Input Methods/ViFastKey.app"` là cách khởi động IMK server; sau `pkill` mà
  không `open` thì macOS không tự chạy lại và mọi phím đi thẳng vào app.
