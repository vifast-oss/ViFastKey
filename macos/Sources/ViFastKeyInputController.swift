import Cocoa
import InputMethodKit
import Carbon
import ObjectiveC
import os

private let MAX_RAW = 24

/// Log chẩn đoán: chỉ loại action/mode/app, không ghi nội dung từ.
private let adapterLog = Logger(subsystem: ConfigFile.bundleID, category: "adapter")

/// Khoá associated object để nhớ **từng text client** (không phải cả app) là
/// client không xác minh được vùng xoá. Controller có thể bị IMK tạo lại khi
/// Chrome/Docs đổi input context; nhớ trên client giúp phiên mới **giữ Preedit**
/// thay vì quay lại Replace giữa phiên.
private enum ClientAssociation {
    static var unreliable: UInt8 = 0
}

/// IMK input controller thật: nhận NSEvent, gọi engine Rust, áp Action lên text client.
@objc(ViFastKeyInputController)
final class ViFastKeyInputController: IMKInputController {
    private var engine: VfkEngine?
    private let applier = ActionApplier()
    private var currentAppID: String?
    private var currentClient: AnyObject?
    private var configTimer: Timer?
    private var lastConfigMtime: Date?
    /// Mặc định toàn cục: 0 = PREEDIT, 1 = REPLACE (không gạch chân).
    private var globalOutputMode: UInt32 = 1
    /// Client hiện tại có cung cấp surrounding text không. Google Docs trả
    /// `selectedRange` = `NSNotFound`, nên `Replace` không xác minh được và
    /// planner fail-safe (phím đi thẳng → chữ không dấu). Xem `OutputModePolicy`.
    private var surroundingAvailable = true
    /// Có tự chuyển Preedit khi client không có surrounding không (config
    /// `preedit_when_no_surrounding`, mặc định bật).
    private var preeditFallback = true
    /// Client không giữ nổi cả từ đang soạn trong surrounding text. Google Docs
    /// trả `selectedRange` hợp lệ nhưng cửa sổ chỉ 1 ký tự, nên `check_replace`
    /// luôn mismatch và Replace fail-safe (chữ ra thô). Nhớ theo client (và bundle
    /// id làm gợi ý) để các lần quay lại giữ Preedit.
    private var clientWindowTooSmall = false
    /// Gợi ý theo app: Chrome từng chứa Docs. Chỉ dùng khi client mới cũng có
    /// selectedRange rất nhỏ, để không kéo Preedit sang ô nhập thường của Chrome.
    private static var smallWindowApps: Set<String> = []

    /// Trình duyệt: cửa sổ soạn thảo web (Docs, contenteditable) thường không
    /// xác minh được vùng xoá. Vì không đọc được tiêu đề tab từ tiến trình IME
    /// (TCC chặn `kCGWindowName`), adapter cho **từ đầu tiên** đi Preedit rồi
    /// mới hạ xuống Replace khi thấy surrounding đủ dài — nhờ vậy tab Docs
    /// không còn 2 ký tự thô đầu, còn ô nhập thường chỉ gạch chân từ đầu.
    private static let browserBundleIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "com.apple.Safari", "com.apple.SafariTechnologyPreview",
        "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser",
        "company.thebrowser.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
    ]
    /// Đang Preedit tạm cho từ đầu tiên của một client trình duyệt chưa rõ
    /// (Docs hay ô nhập thường). Hết từ, nếu surrounding đủ dài thì hạ Replace.
    private var provisionalPreedit = false
    /// Độ dài lớn nhất của từ đang gõ, dùng để phân biệt từ 1 ký tự với từ
    /// thật khi quyết định có đánh dấu client là Docs hay không.
    private var lastWordMaxLen = 0

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        super.init(server: server, delegate: delegate, client: inputClient)
        ConfigFile.ensureExists()
        currentClient = inputClient as AnyObject?
        currentAppID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        globalOutputMode = Self.modeValue(ConfigFile.outputMode)
        preeditFallback = ConfigFile.preeditWhenNoSurrounding
        engine = VfkEngine(configJSON: ConfigFile.load(), mode: globalOutputMode)
        if let app = currentAppID {
            _ = engine?.focusChanged(appID: app)
        }
        NotificationCenter.default.addObserver(forName: .viFastKeyConfigChanged,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.reloadConfig(nil)
        }
        startConfigWatcher()
    }

    deinit {
        configTimer?.invalidate()
    }

    /// UI cấu hình chạy ở process khác, nên NotificationCenter không đủ.
    /// Poll mtime 1 giây; Fcitx5 cũng dùng cùng pattern.
    private func startConfigWatcher() {
        lastConfigMtime = ConfigFile.modificationDate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.pollConfigFile()
        }
        RunLoop.main.add(timer, forMode: .common)
        configTimer = timer
    }

    private func pollConfigFile() {
        let date = ConfigFile.modificationDate()
        if date == lastConfigMtime {
            return
        }
        lastConfigMtime = date
        reloadConfig(nil)
    }

    // MARK: - IMK lifecycle

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        ConfigFile.ensureExists()
        currentClient = sender as AnyObject?
        currentAppID = appID(for: sender)
        if engine == nil {
            engine = VfkEngine(configJSON: ConfigFile.load())
        }
        _ = engine?.focusChanged(appID: currentAppID)
        // Preedit cũ không được tồn tại khi vừa chuyển context.
        _ = engine?.cursorMoved()
        // Nhớ trên client là chính xác nhất (Docs và ô nhập thường cùng bundle
        // id). Gợi ý theo app chỉ dùng khi client mới cũng có range rất nhỏ;
        // nếu không, một lần Docs sẽ làm mọi ô nhập Chrome thành Preedit.
        let clientMarked = currentClient.map { Self.isClientMarkedUnreliable($0) } ?? false
        let appMarked = currentAppID.map { Self.smallWindowApps.contains($0) } ?? false
        let tinyRange = appMarked && clientLooksUnverifiable(sender)
        let browser = Self.browserBundleIDs.contains(currentAppID ?? "")
        let before = currentClient.flatMap { ImkTextClient($0).beforeCursor(2) } ?? ""
        // Client mới hoàn toàn (chưa bị đánh dấu) trong trình duyệt mà vùng
        // trước con trỏ rỗng/1 ký tự: có thể là tab Docs vừa chuyển tới. Đi
        // Preedit tạm cho từ đầu; hết từ sẽ tự hạ Replace nếu surrounding dài
        // ra (ô nhập thường), còn Docs thì ở lại Preedit.
        provisionalPreedit = browser && !clientMarked && !tinyRange && before.utf16.count <= 1
        clientWindowTooSmall = clientMarked || tinyRange || provisionalPreedit
        surroundingAvailable = clientProvidesSurrounding(sender) && !clientWindowTooSmall
        applyOutputMode(for: sender)
    }

    override func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
        super.deactivateServer(sender)
        currentClient = nil
        // Client kế tiếp được thăm dò lại ở `activateServer`/`handle`.
        surroundingAvailable = true
        clientWindowTooSmall = false
        provisionalPreedit = false
        lastWordMaxLen = 0
    }

    override func commitComposition(_ sender: Any!) {
        guard let engine else { return }
        let action = engine.cursorMoved()
        if action.kind != .pass, let client = clientObject(sender) {
            _ = applier.apply(action, to: ImkTextClient(client))
        }
    }

    // MARK: - Phím

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        guard let engine else { return false }
        currentClient = sender as AnyObject?
        currentAppID = appID(for: sender) ?? currentAppID

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let ctrl = flags.contains(.control)
        let shift = flags.contains(.shift)
        let alt = flags.contains(.option)
        let meta = flags.contains(.command)

        // Password/secure fields: không được đưa nội dung vào preedit/logic.
        if IsSecureEventInputEnabled() {
            // Không commit preedit vào secure field: xoá marked text và bỏ state.
            engine.reset()
            if let client = clientObject(sender) {
                ImkTextClient(client).setMarkedText(
                    "", selectedRange: NSRange(location: 0, length: 0),
                    replacementRange: NSRange(location: NSNotFound, length: 0)
                )
            }
            return false
        }

        // Alt+,: toggle Việt/Anh ngay trong app; không cho engine xử lý phím này.
        if alt && !ctrl && !shift && !meta && event.keyCode == kVK_ANSI_Comma {
            toggleVietnamese(nil)
            return true
        }

        var beforeDisplay = engine.displayText
        lastWordMaxLen = max(lastWordMaxLen, beforeDisplay.utf16.count)
        // Bảo đảm engine thực sự ở Preedit trước phím đầu của từ. Có trường hợp
        // cờ clientWindowTooSmall đã bật nhưng mode engine còn Replace (controller
        // mới/activateServer không chạy), khiến phím đầu vẫn ra thô.
        if beforeDisplay.isEmpty, clientWindowTooSmall {
            // Docs chỉ trả 1–2 ký tự surrounding; nếu để engine "adopt previous
            // word" nó sẽ nạp nhầm ký tự cuối của từ trước rồi trả Replace thay
            // vì Preedit — đúng ca "Tôi" → "Tooi". cursorMoved tắt adopt và
            // flush state cũ trước phím đầu.
            _ = engine.cursorMoved()
            applyOutputMode(for: sender)
        }
        var snapshot: (text: String, cursorUTF16: UInt32, anchorUTF16: UInt32)?
        var beforeCursorText: String?
        if let client = clientObject(sender) {
            let textClient = ImkTextClient(client)
            snapshot = textClient.surroundingSnapshot(maxLength: MAX_RAW + 1)
            beforeCursorText = textClient.beforeCursor(MAX_RAW + 1)
            engine.setSurroundingText(beforeCursorText)
        }

        // Hết từ đầu tiên của client trình duyệt: nếu surrounding đã đủ dài
        // (ô nhập thường) thì hạ xuống Replace; nếu vẫn ngắn và từ vừa rồi
        // không phải 1 ký tự (Docs) thì giữ Preedit và đánh dấu client.
        if beforeDisplay.isEmpty, provisionalPreedit {
            let appLen = beforeCursorText?.utf16.count ?? 0
            if appLen >= 8 {
                provisionalPreedit = false
                clientWindowTooSmall = false
                surroundingAvailable = true
                applyOutputMode(for: sender)
            } else if appLen <= 4, lastWordMaxLen >= 3 {
                clientWindowTooSmall = true
                surroundingAvailable = false
                if let app = currentAppID { Self.smallWindowApps.insert(app) }
                if let client = clientObject(sender) { Self.markClientUnreliable(client) }
                applyOutputMode(for: sender)
            }
            lastWordMaxLen = 0
        }

        // Đầu từ trong trình duyệt mà vùng trước con trỏ vẫn 0–1 ký tự: rất có
        // thể là tab Docs vừa chuyển tới (input context tái dùng, không có
        // `activateServer` mới). Đi Preedit tạm cho từ này; hết từ sẽ hạ Replace
        // nếu surrounding dài ra.
        if beforeDisplay.isEmpty, !clientWindowTooSmall, !provisionalPreedit,
           Self.browserBundleIDs.contains(currentAppID ?? ""),
           (beforeCursorText?.utf16.count ?? 0) <= 1 {
            provisionalPreedit = true
            clientWindowTooSmall = true
            surroundingAvailable = false
            applyOutputMode(for: sender)
        }

        // Client không giữ nổi cả từ trong surrounding text (Google Docs: cửa
        // sổ 1 ký tự) thì Replace không thể xác minh vùng xoá và sẽ fail-safe.
        // Chuyển ngay sang Preedit: app đã tự chèn các ký tự trước đó vào tài
        // liệu, nên chỉ cần bỏ state của engine và để phím hiện tại mở từ mới —
        // phần còn lại của từ sẽ đi bằng composition, ra đúng dấu.
        if let appBefore = beforeCursorText,
           OutputModePolicy.windowTooSmall(beforeDisplay: beforeDisplay, appBefore: appBefore) {
            clientWindowTooSmall = true
            if let app = currentAppID { Self.smallWindowApps.insert(app) }
            if let client = clientObject(sender) { Self.markClientUnreliable(client) }
            if surroundingAvailable {
                // App đã tự chèn các ký tự trước đó vào tài liệu, nên chỉ cần bỏ
                // state engine và để phím hiện tại mở từ mới bằng composition.
                engine.reset()
                beforeDisplay = ""
                surroundingAvailable = false
                applyOutputMode(for: sender)
            }
        }

        // Client đổi khả năng surrounding (Google Docs ↔ ô nhập thường, cùng
        // bundle id Chrome): chọn lại chế độ ở ranh giới từ.
        if beforeDisplay.isEmpty {
            // Client đã đánh dấu "quá nhỏ" thì giữ Preedit; ngược lại bám theo
            // khả năng surrounding hiện tại. Docs có lúc trả snapshot (khi mới
            // click) nhưng vùng xoá vẫn không xác minh được — không được quay
            // lại Replace giữa phiên, nếu không từ đầu tiên lại rơi vào fail-safe.
            let available = snapshot != nil && !clientWindowTooSmall
            if available != surroundingAvailable && (!available || !clientWindowTooSmall) {
                surroundingAvailable = available
                applyOutputMode(for: sender)
            }
        }

        let keyName = KeyMapper.name(for: event.keyCode)
        let action: VfkEngineAction
        if let keyName {
            action = engine.processKey(keyName, ctrl: ctrl, alt: alt, meta: meta)
        } else if !ctrl && !alt && !meta,
                  let chars = event.characters,
                  chars.unicodeScalars.count == 1,
                  let scalar = chars.unicodeScalars.first,
                  !CharacterSet.controlCharacters.contains(scalar) {
            action = engine.processKey(chars)
        } else {
            // Phím không phải text / shortcut: chốt từ rồi để app xử lý.
            let boundary = engine.processKey("", ctrl: ctrl, alt: alt, meta: meta)
            if boundary.kind != .pass, let client = clientObject(sender) {
                _ = applier.apply(boundary, to: ImkTextClient(client))
            }
            return false
        }

        guard let client = clientObject(sender) else { return false }
        let textClient = ImkTextClient(client)
        // App có thể chưa cập nhật surrounding text kịp sau khi Backspace xoá
        // dấu cách (soft-reset). Adapter-core tự thử lại với beforeDisplay khi
        // có snapshot; Swift chỉ khai báo mức tin cậy. Không bao giờ thay trực
        // tiếp khi chưa xác minh: với Google Docs vùng xoá không khớp, thay mù
        // sẽ làm hỏng chữ (đã thấy thực tế), thà nhả phím thô.
        let plan = engine.planAction(
            action,
            fieldKind: 0,
            beforeDisplay: beforeDisplay,
            surroundingText: snapshot?.text,
            cursorUTF16: snapshot?.cursorUTF16 ?? 0,
            anchorUTF16: snapshot?.anchorUTF16 ?? 0,
            allowUnverifiedReplace: false,
            replaceFallback: snapshot != nil ? 1 : 0
        )
        // Chẩn đoán mức debug, không ghi nội dung người dùng: chỉ độ dài và
        // quan hệ giữa display của engine với text app trả về. Bật bằng
        // `log stream --level debug`.
        let appBefore = beforeCursorText ?? ""
        adapterLog.debug("""
            plan=\(plan.kind.rawValue, privacy: .public) \
            reason=\(plan.reason, privacy: .public) \
            app=\(self.currentAppID ?? "-", privacy: .public) \
            mode=\(self.surroundingAvailable ? "replace" : "preedit", privacy: .public) \
            snap=\(snapshot != nil, privacy: .public) \
            beforeLen=\(beforeDisplay.utf16.count, privacy: .public) \
            appLen=\(appBefore.utf16.count, privacy: .public) \
            appHasDisplay=\(appBefore.hasSuffix(beforeDisplay), privacy: .public)
            """)
        if plan.kind == .failSafe {
            // Chẩn đoán: client không cho xác minh vùng xoá. Nếu lặp lại, adapter
            // đã chuyển phiên sang Preedit ở ranh giới từ kế tiếp.
            adapterLog.notice("""
                fail-safe app=\(self.currentAppID ?? "-", privacy: .public) \
                reason=\(plan.reason, privacy: .public) \
                surrounding=\(snapshot != nil, privacy: .public) \
                action=\(action.kind.rawValue, privacy: .public)
                """)
            engine.reset()
            textClient.setMarkedText("", selectedRange: NSRange(location: 0, length: 0),
                                     replacementRange: NSRange(location: NSNotFound, length: 0))
            return false
        }
        let result = applier.apply(plan, to: textClient)
        return result.handled && !result.forwardKey
    }

    private static func modeValue(_ name: String) -> UInt32 {
        name == "preedit" ? 0 : 1
    }

    /// App profile được ưu tiên; nếu app không có profile thì dùng mặc định
    /// toàn cục (Replace = không gạch chân). Client không cung cấp surrounding
    /// text thì luôn Preedit, kể cả khi profile đòi Replace.
    private func applyOutputMode(for sender: Any!) {
        guard let engine, let client = clientObject(sender) else { return }
        let target = OutputModePolicy.mode(profile: engine.profileOutputMode,
                                           global: globalOutputMode,
                                           surroundingAvailable: surroundingAvailable,
                                           preeditFallback: preeditFallback)
        let action = engine.setOutputMode(target)
        if action.kind != VfkActionKind.pass {
            _ = applier.apply(action, to: ImkTextClient(client))
        }
        adapterLog.notice("""
            output mode=\(target, privacy: .public) \
            app=\(self.currentAppID ?? "-", privacy: .public) \
            surrounding=\(self.surroundingAvailable, privacy: .public)
            """)
    }

    /// Client có text input state không. `surroundingSnapshot` trả nil đúng khi
    /// `selectedRange` = `NSNotFound`, nên đây là cùng một tín hiệu — dùng được
    /// mà không cần Accessibility hay window title (Docs và Sheets cùng bundle id).
    private func clientProvidesSurrounding(_ sender: Any!) -> Bool {
        guard let client = clientObject(sender) as? IMKTextInput else { return false }
        return client.selectedRange().location != NSNotFound
    }

    /// Client mới (controller bị tạo lại) có dấu hiệu giống Docs: selectedRange
    /// vẫn 0–2 dù tài liệu đã dài. Ô nhập thường có location tăng theo nội dung,
    /// nên chỉ dùng gợi ý này khi app đã từng bị đánh dấu.
    private func clientLooksUnverifiable(_ sender: Any!) -> Bool {
        guard let client = clientObject(sender) as? IMKTextInput else { return false }
        let selected = client.selectedRange()
        if selected.location == NSNotFound { return true }
        guard selected.length == 0, selected.location > 0, selected.location <= 2 else { return false }
        let length = min(2, selected.location)
        let start = selected.location - length
        let text = client.attributedSubstring(from: NSRange(location: start, length: length))?.string
        return !(text ?? "").isEmpty
    }

    private static func markClientUnreliable(_ client: AnyObject) {
        objc_setAssociatedObject(client, &ClientAssociation.unreliable, true,
                                 .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private static func isClientMarkedUnreliable(_ client: AnyObject) -> Bool {
        (objc_getAssociatedObject(client, &ClientAssociation.unreliable) as? Bool) ?? false
    }

    private func clientObject(_ sender: Any!) -> AnyObject? {
        if let c = sender as AnyObject? { return c }
        return currentClient
    }

    private func appID(for sender: Any!) -> String? {
        // IMK client thường không lộ bundleIdentifier qua protocol công khai.
        // Frontmost app tại thời điểm activate chính là app đích.
        if let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           app != ConfigFile.bundleID {
            return app
        }
        return currentAppID
    }

    // MARK: - Menu

    override func menu() -> NSMenu! {
        let menu = NSMenu(title: "ViFastKey")
        let enabled = engine?.isEnabled ?? true
        let toggle = NSMenuItem(title: enabled ? "Tắt tiếng Việt" : "Bật tiếng Việt",
                                action: #selector(toggleVietnamese(_:)), keyEquivalent: ",")
        toggle.keyEquivalentModifierMask = [.option]
        toggle.target = self
        menu.addItem(toggle)

        menu.addItem(.separator())
        let methodTitle = engine?.configJSON.flatMap(methodName) ?? "Telex"
        let methodItem = NSMenuItem(title: "Kiểu gõ: \(methodTitle)", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Kiểu gõ")
        for (name, label) in [("telex", "Telex"), ("simple_telex", "Simple Telex"), ("vni", "VNI"), ("viqr", "VIQR")] {
            let item = NSMenuItem(title: label, action: #selector(selectMethod(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.state = (name == currentMethod) ? .on : .off
            submenu.addItem(item)
        }
        methodItem.submenu = submenu
        menu.addItem(methodItem)

        // Client không xác minh được vùng xoá: hoặc không có surrounding text
        // (editor canvas), hoặc có nhưng cửa sổ quá ngắn (Google Docs chỉ trả 1
        // ký tự). Cả hai đều làm Replace fail-safe và nhả phím thô.
        let fallback = NSMenuItem(
            title: "Tự chuyển Preedit khi app không xác minh được vùng xoá",
            action: #selector(togglePreeditFallback(_:)), keyEquivalent: "")
        fallback.target = self
        fallback.state = preeditFallback ? .on : .off
        fallback.toolTip = "Bật: app không cung cấp đủ text quanh con trỏ để kiểm "
            + "tra vùng xoá (Google Docs, editor canvas) sẽ dùng Preedit để không "
            + "mất dấu — đổi lại có gạch chân lúc đang gõ. Tắt: luôn Replace, chữ "
            + "có thể ra thô ở Google Docs."
        menu.addItem(fallback)

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: "Cấu hình…", action: #selector(showPreferences(_:)),
                               keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)
        let openJSON = NSMenuItem(title: "Mở file JSON", action: #selector(openConfigFile(_:)),
                                  keyEquivalent: "")
        openJSON.target = self
        menu.addItem(openJSON)
        let reload = NSMenuItem(title: "Nạp lại cấu hình", action: #selector(reloadConfig(_:)),
                                keyEquivalent: "")
        reload.target = self
        menu.addItem(reload)

        let sources = NSMenuItem(title: "Mở Input Sources…",
                                 action: #selector(openInputSources(_:)), keyEquivalent: "")
        sources.target = self
        menu.addItem(sources)

        let clipboard = NSMenuItem(title: "Clipboard", action: nil, keyEquivalent: "")
        let clipboardMenu = NSMenu(title: "Clipboard")
        addClipboardItem(clipboardMenu, "Bỏ dấu", op: "strip")
        addClipboardItem(clipboardMenu, "Chuẩn hoá Unicode NFC", op: "nfc")
        addClipboardItem(clipboardMenu, "VIQR → Unicode", op: "decode", charset: "viqr")
        addClipboardItem(clipboardMenu, "Unicode → VIQR", op: "encode", charset: "viqr")
        clipboardMenu.addItem(.separator())
        addClipboardItem(clipboardMenu, "TCVN3 → Unicode", op: "decode", charset: "tcvn3")
        addClipboardItem(clipboardMenu, "Unicode → TCVN3 (UTF-8 thay thế)", op: "encode", charset: "tcvn3")
        clipboard.submenu = clipboardMenu
        menu.addItem(clipboard)
        return menu
    }

    private var currentMethod: String {
        guard let json = engine?.configJSON,
              let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = obj["input_method"] as? String else { return "telex" }
        return method
    }

    private func methodName(_ json: String) -> String {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = obj["input_method"] as? String else { return "Telex" }
        switch method {
        case "vni": return "VNI"
        case "simple_telex": return "Simple Telex"
        case "viqr": return "VIQR"
        default: return "Telex"
        }
    }

    @objc private func toggleVietnamese(_ sender: Any?) {
        guard let engine else { return }
        let action = engine.toggleVietnamese()
        if action.kind != .pass, let client = currentClient {
            _ = applier.apply(action, to: ImkTextClient(client))
        }
        persistEngineConfig()
    }

    /// Bật/tắt tự chuyển Preedit cho client không có surrounding text.
    @objc private func togglePreeditFallback(_ sender: Any?) {
        preeditFallback.toggle()
        ConfigFile.update { $0["preedit_when_no_surrounding"] = preeditFallback }
        lastConfigMtime = ConfigFile.modificationDate()
        applyOutputMode(for: currentClient)
    }

    @objc private func selectMethod(_ sender: NSMenuItem) {
        guard let method = sender.representedObject as? String else { return }
        if let client = currentClient, let action = engine?.cursorMoved(), action.kind != .pass {
            _ = applier.apply(action, to: ImkTextClient(client))
        }
        ConfigFile.update { $0["input_method"] = method }
        engine?.setConfigJSON("{\"input_method\":\"\(method)\"}")
        persistEngineConfig()
    }

    override func showPreferences(_ sender: Any?) {
        PreferencesWindowController.shared.show()
    }

    @objc private func openConfigFile(_ sender: Any?) {
        ConfigFile.ensureExists()
        NSWorkspace.shared.open(ConfigFile.path)
    }

    @objc private func openInputSources(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }

    private func addClipboardItem(_ menu: NSMenu, _ title: String, op: String, charset: String? = nil) {
        let item = NSMenuItem(title: title, action: #selector(transformClipboard(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = ["op": op, "charset": charset ?? ""]
        menu.addItem(item)
    }

    @objc private func transformClipboard(_ sender: NSMenuItem) {
        guard let spec = sender.representedObject as? [String: String],
              let op = spec["op"],
              let text = NSPasteboard.general.string(forType: .string) else {
            NSSound.beep()
            return
        }
        let charset = spec["charset"] ?? ""
        let output: String?
        switch op {
        case "strip":
            output = text.applyingTransform(.stripDiacritics, reverse: false)
        case "nfc":
            output = text.precomposedStringWithCanonicalMapping
        case "decode":
            output = engine?.decodeCharset(text, charset: charset)
        case "encode":
            output = engine?.encodeCharset(text, charset: charset)
        default:
            output = nil
        }
        guard let output else {
            NSSound.beep()
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output, forType: .string)
    }

    @objc private func reloadConfig(_ sender: Any?) {
        if let client = currentClient, let action = engine?.cursorMoved(), action.kind != .pass {
            _ = applier.apply(action, to: ImkTextClient(client))
        }
        globalOutputMode = Self.modeValue(ConfigFile.outputMode)
        preeditFallback = ConfigFile.preeditWhenNoSurrounding
        engine = VfkEngine(configJSON: ConfigFile.load(), mode: globalOutputMode)
        _ = engine?.focusChanged(appID: currentAppID)
        applyOutputMode(for: currentClient)
        lastConfigMtime = ConfigFile.modificationDate()
    }

    /// Chỉ ghi runtime state do adapter sở hữu (`app_modes`), không ghi toàn bộ
    /// engine config: bản đầy đủ sẽ materialize preset và xoá key lạ do UI/bản mới ghi.
    private func persistEngineConfig() {
        guard let json = engine?.configJSON,
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let appModes = object["app_modes"] else { return }
        ConfigFile.update { $0["app_modes"] = appModes }
        lastConfigMtime = ConfigFile.modificationDate()
    }
}
