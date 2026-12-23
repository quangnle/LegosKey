import AppKit
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Cài đặt

enum Hotkey: Int, CaseIterable {
    case ctrlShift = 0, optionZ, none
    var title: String {
        switch self {
        case .ctrlShift: return "⌃⇧ (Control + Shift)"
        case .optionZ: return "⌥Z (Option + Z)"
        case .none: return "Không dùng"
        }
    }
}

enum Settings {
    private static let d = UserDefaults.standard
    static func register() {
        d.register(defaults: ["vietnamese": true, "restoreInvalid": true, "fixAutocomplete": true])
    }
    static var vietnamese: Bool {
        get { d.bool(forKey: "vietnamese") } set { d.set(newValue, forKey: "vietnamese") }
    }
    static var fixAutocomplete: Bool {
        get { d.bool(forKey: "fixAutocomplete") } set { d.set(newValue, forKey: "fixAutocomplete") }
    }
    static var hotkey: Hotkey {
        get { Hotkey(rawValue: d.integer(forKey: "hotkey")) ?? .ctrlShift }
        set { d.set(newValue.rawValue, forKey: "hotkey") }
    }
    static var engine: EngineOptions {
        get {
            EngineOptions(method: InputMethod(rawValue: d.integer(forKey: "method")) ?? .telex,
                          modernTone: d.bool(forKey: "modernTone"),
                          restoreInvalid: d.bool(forKey: "restoreInvalid"))
        }
        set {
            d.set(newValue.method.rawValue, forKey: "method")
            d.set(newValue.modernTone, forKey: "modernTone")
            d.set(newValue.restoreInvalid, forKey: "restoreInvalid")
        }
    }
}

// MARK: - Bắt phím

final class KeyTap {
    /// Đánh dấu sự kiện do chính app tạo ra để không xử lý lại.
    private static let magic: Int64 = 0x4C45474F
    /// App có gợi ý tự điền ngay trong ô nhập, làm phím xoá đầu tiên bị "nuốt".
    private static let autocompleteApps: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser",
        "company.thebrowser.dia", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
        "org.chromium.Chromium", "com.microsoft.Excel", "com.apple.Spotlight",
    ]

    var onToggle: () -> Void = {}
    /// false khi nguồn nhập của macOS là một bộ gõ khác (Telex của Apple, tiếng Nhật…).
    var plainLayout = true { didSet { session.reset() } }
    private(set) var session = TypingSession()

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let eventSource = CGEventSource(stateID: .privateState)
    private var modifierArmed = false
    private var modifierSpoiled = false

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func apply(_ options: EngineOptions) { session.options = options }
    func reset() { session.reset() }

    @discardableResult
    func start() -> Bool {
        stop()
        let types: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, info in
                Unmanaged<KeyTap>.fromOpaque(info!).takeUnretainedValue()
                    .handle(proxy, type, event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        tap = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func stop() {
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        if let t = tap { CFMachPortInvalidate(t) }
        tap = nil
        source = nil
        session.reset()
    }

    /// macOS đôi khi tự tắt event tap (máy bận, vừa ngủ dậy); bật lại ngay.
    func reviveIfNeeded() {
        guard let t = tap, !CGEvent.tapIsEnabled(tap: t) else { return }
        CGEvent.tapEnable(tap: t, enable: true)
        session.reset()
    }

    /// Trả về true nếu chặn phím gốc.
    private func handle(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            reviveIfNeeded()
            return false
        case .flagsChanged:
            trackModifierHotkey(event.flags)
            return false
        case .keyDown:
            if event.getIntegerValueField(.eventSourceUserData) == Self.magic { return false }
            modifierSpoiled = true
            return keyDown(proxy, event)
        default: // bấm chuột: con trỏ có thể đã đổi chỗ
            modifierSpoiled = true
            session.reset()
            return false
        }
    }

    private func trackModifierHotkey(_ flags: CGEventFlags) {
        let held = flags.intersection([.maskControl, .maskShift, .maskCommand, .maskAlternate])
        if held.isEmpty {
            let fire = modifierArmed && !modifierSpoiled && Settings.hotkey == .ctrlShift
            modifierArmed = false
            modifierSpoiled = false
            if fire { onToggle() }
        } else if held == [.maskControl, .maskShift] {
            modifierArmed = true
        } else if held.contains(.maskCommand) || held.contains(.maskAlternate) {
            modifierSpoiled = true
        }
    }

    private func keyDown(_ proxy: CGEventTapProxy, _ event: CGEvent) -> Bool {
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let mods = event.flags.intersection([.maskControl, .maskCommand, .maskAlternate, .maskShift])

        if Settings.hotkey == .optionZ, code == kVK_ANSI_Z, mods == .maskAlternate {
            onToggle()
            return true
        }
        guard Settings.vietnamese, plainLayout else { return false }
        guard mods.subtracting(.maskShift).isEmpty else { session.reset(); return false }

        switch code {
        case kVK_Delete:
            session.backspace()
            return false
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab:
            send(session.separator(), proxy, event)
            session.reset()
            return false
        default: break
        }

        var length = 0
        var units = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &units)
        let text = String(utf16CodeUnits: units, count: length)
        guard text.count == 1, let ch = text.first, let ascii = ch.asciiValue, (32..<127).contains(ascii)
        else { session.reset(); return false } // mũi tên, Esc, phím chức năng…

        if ch.isLetter || ch.isNumber {
            guard let edit = session.type(ch) else { return false }
            return carry(edit.insert, deleting: edit.deletes, proxy, event)
        }
        guard let edit = session.separator() else { return false }
        return carry(edit.insert + String(ch), deleting: edit.deletes, proxy, event)
    }

    /// Cho chính phím người dùng vừa bấm mang chữ mới. Không tạo phím giả cho phần chữ, vì phím giả
    /// trùng mã với một phím thật đang được giữ (vd phím A, mã 0) có thể bị ứng dụng bỏ qua.
    private func carry(_ text: String, deleting count: Int, _ proxy: CGEventTapProxy, _ event: CGEvent) -> Bool {
        delete(count, proxy, event)
        let units = Array(text.utf16)
        guard !units.isEmpty else { return true }
        // Mỗi sự kiện chỉ mang được 20 đơn vị UTF-16: phần đầu gửi riêng, phần cuối đi theo phím thật.
        let head = (units.count - 1) / Self.maxUnits * Self.maxUnits
        if head > 0 { insert(Array(units[..<head]), proxy) }
        let tail = Array(units[head...])
        event.keyboardSetUnicodeString(stringLength: tail.count, unicodeString: tail)
        return false
    }

    /// Dùng khi phím gốc không mang chữ được (Enter, Tab).
    /// Các sự kiện gửi qua proxy đến ứng dụng trước phím đang xử lý, nên không bị đảo thứ tự.
    private func send(_ edit: Edit?, _ proxy: CGEventTapProxy, _ event: CGEvent) {
        guard let edit else { return }
        delete(edit.deletes, proxy, event)
        insert(Array(edit.insert.utf16), proxy)
    }

    private func delete(_ count: Int, _ proxy: CGEventTapProxy, _ event: CGEvent) {
        guard count > 0 else { return }
        var count = count
        // Lần xoá đầu tiên chỉ xoá phần gợi ý đang bôi đen, nên cần thêm một lần.
        if Settings.fixAutocomplete, hasInlineSuggestion(event) { count += 1 }
        for _ in 0..<count {
            for down in [true, false] {
                post(CGEvent(keyboardEventSource: eventSource, virtualKey: CGKeyCode(kVK_Delete), keyDown: down), proxy)
            }
        }
    }

    private static let maxUnits = 20

    private func insert(_ units: [UniChar], _ proxy: CGEventTapProxy) {
        for start in stride(from: 0, to: units.count, by: Self.maxUnits) {
            let chunk = Array(units[start..<min(start + Self.maxUnits, units.count)])
            for down in [true, false] {
                // Mã phím Q: hiếm khi đang được giữ lúc bấm Enter hay phím dấu.
                let e = CGEvent(keyboardEventSource: eventSource, virtualKey: CGKeyCode(kVK_ANSI_Q), keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                post(e, proxy)
            }
        }
    }

    private func post(_ event: CGEvent?, _ proxy: CGEventTapProxy) {
        guard let event else { return }
        event.flags = .maskNonCoalesced
        event.setIntegerValueField(.eventSourceUserData, value: Self.magic)
        event.tapPostEvent(proxy)
    }

    /// Chỉ đúng khi ô nhập đang thật sự có phần bôi đen. Không đọc nội dung ô nhập.
    private func hasInlineSuggestion(_ event: CGEvent) -> Bool {
        let pid = pid_t(event.getIntegerValueField(.eventTargetUnixProcessID))
        let app = (pid > 0 ? NSRunningApplication(processIdentifier: pid) : nil)
            ?? NSWorkspace.shared.frontmostApplication
        guard let app, let id = app.bundleIdentifier, Self.autocompleteApps.contains(id) else { return false }

        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.05)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let field = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.05)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) && range.length > 0
    }
}

// MARK: - App thanh menu

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let keyTap = KeyTap()
    private let status = NSStatusBar.system.statusItem(withLength: 26)
    private var timer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        Settings.register()
        keyTap.apply(Settings.engine)
        keyTap.onToggle = { [weak self] in self?.toggle() }

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        status.menu = menu

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.keyTap.reset() }
        DistributedNotificationCenter.default().addObserver(
            forName: .init(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { [weak self] _ in self?.readInputSource() }
        readInputSource()

        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
    }

    /// Bật khi vừa được cấp quyền, tắt khi bị thu quyền, bật lại nếu macOS tự tắt.
    private func tick() {
        if !AXIsProcessTrusted() {
            keyTap.stop()
        } else if keyTap.isRunning {
            return
        } else {
            keyTap.start()
        }
        refreshIcon()
    }

    private func readInputSource() {
        let src = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        if let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceType) {
            let type = Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue()
            keyTap.plainLayout = type == kTISTypeKeyboardLayout
        }
        refreshIcon()
    }

    private func refreshIcon() {
        let active = keyTap.isRunning && keyTap.plainLayout
        status.button?.title = !active ? "–" : (Settings.vietnamese ? "V" : "E")
        status.button?.font = .systemFont(ofSize: 14, weight: .bold)
        status.button?.toolTip = "LegosKey"
    }

    private func toggle() {
        Settings.vietnamese.toggle()
        keyTap.reset()
        refreshIcon()
    }

    // MARK: Menu

    private var actions: [() -> Void] = []

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        actions = []
        let opt = Settings.engine

        func item(_ title: String, on: Bool = false, in m: NSMenu, _ action: (() -> Void)?) {
            let i = NSMenuItem(title: title, action: action == nil ? nil : #selector(run(_:)), keyEquivalent: "")
            i.target = self
            i.isEnabled = action != nil
            i.state = on ? .on : .off
            if let action { i.tag = actions.count; actions.append(action) }
            m.addItem(i)
        }
        func change(_ edit: @escaping (inout EngineOptions) -> Void) -> () -> Void {
            { [keyTap] in
                var o = Settings.engine
                edit(&o)
                Settings.engine = o
                keyTap.apply(o)
            }
        }

        if !AXIsProcessTrusted() {
            item("⚠️ Cần cấp quyền Trợ năng (bấm để mở)…", in: menu) {
                NSWorkspace.shared.open(URL(string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
            menu.addItem(.separator())
        }
        if !keyTap.plainLayout {
            item("⚠️ Hãy chọn bàn phím ABC của macOS để dùng LegosKey", in: menu, nil)
            menu.addItem(.separator())
        }
        if let other = NSWorkspace.shared.runningApplications.first(where: {
            let id = ($0.bundleIdentifier ?? "").lowercased()
            return id.contains("openkey") || id.contains("evkey")
        }) {
            item("⚠️ \(other.localizedName ?? "Bộ gõ khác") đang chạy, hãy thoát để tránh xung đột", in: menu, nil)
            menu.addItem(.separator())
        }

        item("Gõ tiếng Việt", on: Settings.vietnamese, in: menu) { [weak self] in self?.toggle() }
        menu.addItem(.separator())
        item("Telex", on: opt.method == .telex, in: menu, change { $0.method = .telex })
        item("VNI", on: opt.method == .vni, in: menu, change { $0.method = .vni })
        menu.addItem(.separator())
        item("Trả lại từ không phải tiếng Việt", on: opt.restoreInvalid, in: menu,
             change { $0.restoreInvalid.toggle() })
        item("Đặt dấu kiểu mới (hoà, thuý)", on: opt.modernTone, in: menu,
             change { $0.modernTone.toggle() })
        item("Sửa lỗi gợi ý của trình duyệt, Excel", on: Settings.fixAutocomplete, in: menu) {
            Settings.fixAutocomplete.toggle()
        }

        let sub = NSMenu()
        sub.autoenablesItems = false
        for h in Hotkey.allCases {
            item(h.title, on: Settings.hotkey == h, in: sub) { Settings.hotkey = h }
        }
        let parent = NSMenuItem(title: "Phím tắt bật/tắt", action: nil, keyEquivalent: "")
        parent.submenu = sub
        menu.addItem(parent)

        menu.addItem(.separator())
        let login = SMAppService.mainApp
        item("Khởi động cùng máy", on: login.status == .enabled, in: menu) {
            do {
                if login.status == .enabled { try login.unregister() } else { try login.register() }
            } catch {
                let a = NSAlert(error: error)
                NSApp.activate(ignoringOtherApps: true)
                a.runModal()
            }
        }
        item("Thoát LegosKey", in: menu) { NSApp.terminate(nil) }
    }

    @objc private func run(_ sender: NSMenuItem) { actions[sender.tag]() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
