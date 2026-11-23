import Foundation

final class FakeTextClient: EngineTextClient {
    var committed = ""
    var preedit = ""
    var text: String { committed + preedit }

    func setMarkedText(_ text: String, selectedRange: NSRange, replacementRange: NSRange) {
        preedit = text
    }
    func insertText(_ text: String, replacementRange: NSRange) {
        committed += text
        preedit = ""
    }
    func replaceText(_ text: String, deleteBeforeUTF16 count: Int) {
        let chars = Array(committed)
        let n = min(count, chars.count)
        committed = String(chars.prefix(chars.count - n)) + text
        preedit = ""
    }

    func deleteLastUTF16() {
        guard !committed.isEmpty else { return }
        committed.removeLast()
    }
}

var failures = 0
func check(_ name: String, _ got: String, _ want: String) {
    if got == want {
        print("ok   \(name): \(got)")
    } else {
        failures += 1
        print("FAIL \(name): got \(got) want \(want)")
    }
}

func type(_ engine: VfkEngine, _ keys: String, _ client: FakeTextClient) {
    let applier = ActionApplier()
    for ch in keys {
        let action = engine.processKey(String(ch))
        _ = applier.apply(action, to: client)
    }
}

func finalize(_ engine: VfkEngine, _ client: FakeTextClient) {
    let action = engine.cursorMoved()
    _ = ActionApplier().apply(action, to: client)
}

func run(_ name: String, config: String?, keys: String, want: String) {
    let engine = VfkEngine(configJSON: config)
    let client = FakeTextClient()
    type(engine, keys, client)
    finalize(engine, client)
    check(name, client.text, want)
}

run("telex", config: nil, keys: "Tieengs Vieejt", want: "Tiếng Việt")
run("d-stroke", config: nil, keys: "vcdd ddc NDD", want: "vcđ đc NĐ")
run("english", config: nil, keys: "coffee cofffee banana", want: "cofee coffee banana")
run("open-uo", config: nil, keys: "duow thuow", want: "dươ thuơ")
run("shaped-vowel", config: nil, keys: "aw aws", want: "ă ắ")
run("vni", config: "{\"input_method\":\"vni\"}", keys: "Vie65t nam2024", want: "Việt nam2024")
run("macro", config: "{\"macros\":{\"ko\":\"không\"}}", keys: "ko ", want: "không ")
run("viqr", config: "{\"input_method\":\"viqr\"}", keys: "tie^ng'", want: "tiếng")

// Escape không được forward, text trả raw.
do {
    let engine = VfkEngine(configJSON: nil)
    let client = FakeTextClient()
    type(engine, "vieejt", client)
    let escape = engine.processKey("Escape")
    let result = ActionApplier().apply(escape, to: client)
    check("escape-text", client.text, "vieejt")
    if result.forwardKey { failures += 1; print("FAIL escape-forward: true") }
    else { print("ok   escape-forward: false") }
}

// Backspace xoá ký tự hiển thị, giữ dấu.
do {
    let engine = VfkEngine(configJSON: nil)
    let client = FakeTextClient()
    type(engine, "tieengs", client)
    let action = engine.processKey("Backspace")
    _ = ActionApplier().apply(action, to: client)
    finalize(engine, client)
    check("backspace", client.text, "tiến")
}

// App ID bundle -> preset profile
do {
    let e = VfkEngine(configJSON: nil)
    _ = e.focusChanged(appID: "com.google.Chrome")
    let p = e.appProfileJSON ?? ""
    if p.contains("\"wait_ack\":true") { print("ok   app-profile chrome") }
    else { failures += 1; print("FAIL app-profile chrome: \(p)") }
}

// Output mode: Replace không tạo marked text (không gạch chân).
do {
    let engine = VfkEngine(configJSON: nil, mode: 1)
    let client = FakeTextClient()
    let applier = ActionApplier()
    for ch in "vieejt" {
        let action = engine.processKey(String(ch))
        let result = applier.apply(action, to: client)
        // PassThrough: app thật tự chèn ký tự; fake client phải mô phỏng.
        if !result.handled {
            client.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }
    check("replace-mode-preedit", client.preedit, "")
    finalize(engine, client)
    check("replace-mode-text", client.text, "việt")
}

// Preedit vẫn tạo marked text khi bật.
do {
    let engine = VfkEngine(configJSON: nil, mode: 0)
    let client = FakeTextClient()
    type(engine, "vieejt", client)
    check("preedit-mode-marked", client.preedit, "việt")
    finalize(engine, client)
    check("preedit-mode-text", client.text, "việt")
}

// Google Docs: client không có text input state (`selectedRange` = NSNotFound).
// REPLACE không xác minh được surrounding nên planner fail-safe và phím đi
// thẳng — chữ ra không dấu ("vieejt"). Google Sheets vẫn đúng vì ô nhập là
// textarea thật. Policy phải chọn PREEDIT cho client opaque.
do {
    // 1) Tái hiện lỗi trên client opaque ở chế độ REPLACE.
    let engine = VfkEngine(configJSON: nil, mode: 1)
    let client = FakeTextClient()
    let applier = ActionApplier()
    for ch in "vieejt" {
        let before = engine.displayText
        let action = engine.processKey(String(ch))
        let plan = engine.planAction(action, fieldKind: 0, beforeDisplay: before,
                                     surroundingText: nil, cursorUTF16: 0, anchorUTF16: 0,
                                     replaceFallback: 0)
        if plan.kind == .failSafe {
            engine.reset()
            client.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0))
            continue
        }
        let result = applier.apply(plan, to: client)
        // PassThrough: app thật tự chèn ký tự gốc.
        if !result.handled || result.forwardKey {
            client.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }
    check("docs-replace-opaque", client.text, "vieejt")

    // 2) Policy: opaque → PREEDIT; có surrounding → theo profile/global.
    check("policy-opaque",
          String(OutputModePolicy.mode(profile: 0, global: 1, surroundingAvailable: false)), "0")
    check("policy-opaque-beats-profile",
          String(OutputModePolicy.mode(profile: 2, global: 1, surroundingAvailable: false)), "0")
    check("policy-opaque-fallback-off",
          String(OutputModePolicy.mode(profile: 0, global: 1, surroundingAvailable: false,
                                      preeditFallback: false)), "1")
    check("policy-sheets",
          String(OutputModePolicy.mode(profile: 0, global: 1, surroundingAvailable: true)), "1")
    check("policy-profile-preedit",
          String(OutputModePolicy.mode(profile: 1, global: 1, surroundingAvailable: true)), "0")
    check("policy-profile-replace",
          String(OutputModePolicy.mode(profile: 2, global: 0, surroundingAvailable: true)), "1")

    // 2b) Client không giữ nổi cả từ (Google Docs: cửa sổ surrounding 1 ký tự).
    check("window-small-docs",
          String(OutputModePolicy.windowTooSmall(beforeDisplay: "vi", appBefore: "v")), "true")
    check("window-small-docs-long",
          String(OutputModePolicy.windowTooSmall(beforeDisplay: "vieejt", appBefore: "v")), "true")
    check("window-ok-normal",
          String(OutputModePolicy.windowTooSmall(beforeDisplay: "vi", appBefore: "xin chào vi")),
          "false")
    check("window-ok-empty-word",
          String(OutputModePolicy.windowTooSmall(beforeDisplay: "", appBefore: "")), "false")
    check("window-ok-equal",
          String(OutputModePolicy.windowTooSmall(beforeDisplay: "vi", appBefore: "vi")), "false")


    // 3) Với PREEDIT, cùng chuỗi phím ra đúng tiếng Việt.
    let mode = OutputModePolicy.mode(profile: 0, global: 1, surroundingAvailable: false)
    let preeditEngine = VfkEngine(configJSON: nil, mode: mode)
    let preeditClient = FakeTextClient()
    type(preeditEngine, "vieejt", preeditClient)
    finalize(preeditEngine, preeditClient)
    check("docs-preedit-text", preeditClient.text, "việt")
}

// Soft reset: surrounding text còn stale sau khi app xoá dấu cách.
do {
    let engine = VfkEngine(configJSON: nil, mode: 1)
    let client = FakeTextClient()
    let applier = ActionApplier()
    func apply(_ key: String) {
        let action = engine.processKey(key)
        let result = applier.apply(action, to: client)
        if !result.handled {
            if key == "Backspace" { client.deleteLastUTF16() }
            else { client.insertText(key, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        }
    }
    for ch in "cung " { apply(String(ch)) }
    apply("Backspace")                       // xoá dấu cách, engine khôi phục "cung"
    let action = engine.processKey("x")
    let strict = engine.planAction(action, fieldKind: 0, beforeDisplay: "cung",
                                   surroundingText: "cung ", cursorUTF16: 5, anchorUTF16: 5)
    check("soft-reset-strict", String(describing: strict.kind), "failSafe")
    let fallback = engine.planAction(action, fieldKind: 0, beforeDisplay: "cung",
                                     surroundingText: "cung ", cursorUTF16: 5, anchorUTF16: 5,
                                     replaceFallback: 1)
    check("soft-reset-fallback", String(describing: fallback.kind), "replace")

    // Docs Preedit: vùng surrounding 1 ký tự + beforeDisplay dài thì phải
    // fail-safe, tuyệt đối không thay mù (đã từng làm hỏng chữ thật).
    let docsAction = VfkEngineAction(kind: .replace, deleteBeforeUTF16: 5,
                                     insert: "việt", cursorUTF16: 0, passKey: false)
    let docsPlan = engine.planAction(docsAction, fieldKind: 0, beforeDisplay: "tieen",
                                     surroundingText: "v", cursorUTF16: 1, anchorUTF16: 1)
    check("docs-preedit-strict-failsafe", String(describing: docsPlan.kind), "failSafe")
}

// Replace committed text (preedit edit-previous-word).
do {
    let client = FakeTextClient()
    client.committed = "tiêng"
    let action = VfkEngineAction(kind: .replace, deleteBeforeUTF16: 3, insert: "ếng",
                                 cursorUTF16: 0, passKey: false)
    _ = ActionApplier().apply(action, to: client)
    check("replace-committed", client.text, "tiếng")
}

// Charset clipboard helpers
do {
    let e = VfkEngine(configJSON: nil)
    check("charset-encode-viqr", e.encodeCharset("tiếng", charset: "viqr") ?? "nil", "tie^'ng")
    check("charset-decode-viqr", e.decodeCharset("tie^'ng", charset: "viqr") ?? "nil", "tiếng")
}

// Shift+Left/Right trong Chrome (người dùng giữ Shift để quét khối): phím điều
// hướng chỉ được chốt từ đang gõ rồi chuyển tiếp cho app; không được xoá chữ,
// không được nuốt phím — nếu không vùng chọn/câu đang gõ bị "reset".
do {
    for (mode, label) in [(UInt32(1), "replace"), (UInt32(0), "preedit")] {
        let engine = VfkEngine(configJSON: nil, mode: mode)
        let client = FakeTextClient()
        let applier = ActionApplier()
        func press(_ key: String) -> ApplyResult {
            let action = engine.processKey(key)
            let result = applier.apply(action, to: client)
            // PassThrough (hoặc pass_key) nghĩa là app tự chèn ký tự gốc.
            if key.count == 1 && (!result.handled || result.forwardKey) {
                client.insertText(key, replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            return result
        }
        for ch in "Tieengs Vieejt" { _ = press(String(ch)) }
        let typed = client.text

        for navKey in ["Left", "Right"] {
            let beforeDisplay = engine.displayText
            let snapshot = client.text
            let action = engine.processKey(navKey)
            let plan = engine.planAction(action, fieldKind: 0, beforeDisplay: beforeDisplay,
                                         surroundingText: snapshot,
                                         cursorUTF16: UInt32((snapshot as NSString).length),
                                         anchorUTF16: UInt32((snapshot as NSString).length),
                                         replaceFallback: 1)
            let result = applier.apply(plan, to: client)
            check("\(label)-shift-\(navKey)-text", client.text, typed)
            check("\(label)-shift-\(navKey)-sentence", client.text, "Tiếng Việt")
            if result.handled && !result.forwardKey {
                failures += 1
                print("FAIL \(label)-shift-\(navKey)-forward: phím điều hướng bị nuốt")
            } else {
                print("ok   \(label)-shift-\(navKey)-forward")
            }
        }
    }
}

// Key mapping
check("key-backspace", KeyMapper.name(for: 51) ?? "nil", "Backspace")
check("key-enter", KeyMapper.name(for: 36) ?? "nil", "Enter")
check("key-escape", KeyMapper.name(for: 53) ?? "nil", "Escape")
check("key-left", KeyMapper.name(for: 123) ?? "nil", "Left")
check("key-none", KeyMapper.name(for: 0) ?? "nil", "nil")

if failures > 0 {
    print("\(failures) FAILED")
    exit(1)
}
print("all adapter self-tests passed")
