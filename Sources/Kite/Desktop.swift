import AppKit
import ScreenCaptureKit
import KiteCore

struct Snapshot {
    let id: CGWindowID
    let pid: pid_t
    let app: String
    let bounds: CGRect
    let jpeg: Data
    let image: CGImage
    let focus: AXUIElement?
    let isSecure: Bool

    func location(_ p: Proposal) -> CGPoint? {
        guard let x = p.x, let y = p.y else { return nil }
        return CGPoint(x: bounds.minX + bounds.width * Double(x) / 1000,
                       y: bounds.minY + bounds.height * Double(y) / 1000)
    }

    // Recheck what is under the marker, including when a confirmation was open.
    func patch(_ point: CGPoint) -> Data? {
        let scale = Double(image.width) / bounds.width
        let rect = CGRect(x: (point.x - bounds.minX) * scale - 26,
                          y: (point.y - bounds.minY) * scale - 14, width: 52, height: 28)
        guard let crop = image.cropping(to: rect), let data = crop.dataProvider?.data else { return nil }
        return data as Data
    }
}

enum Desktop {
    static let stamp: Int64 = 0x4B495445
    static let stale = Issue.hint("窗口已变化，已停止操作")
    @MainActor static func launch(_ bundleID: String) async throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw Issue.hint("未找到这个应用")
        }
        try Task.checkCancellation()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    @MainActor static func waitForWindow(_ bundleID: String) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            try Task.checkCancellation()
            if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundleID,
               frontWindow(app.processIdentifier) != nil { return }
            try await Task.sleep(for: .milliseconds(40))
        } while ContinuousClock.now < deadline
        throw Issue.hint("目标应用还没有可用窗口")
    }

    private static func frontInfo(_ pid: pid_t) -> [String:Any]? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        return windows?.first {
            $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 &&
            ($0[kCGWindowAlpha as String] as? Double ?? 0) > 0
        }
    }
    static func frontWindow(_ pid: pid_t) -> CGWindowID? {
        frontInfo(pid)?[kCGWindowNumber as String] as? CGWindowID
    }

    private static func secure(_ field: AXUIElement?) -> Bool {
        guard let field else { return false }
        var subrole: CFTypeRef?
        AXUIElementSetMessagingTimeout(field, 0.08)
        AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole)
        return subrole as? String == "AXSecureTextField"
    }

    private static func focus(_ pid: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func capture(pid: pid_t, encode: Bool = true) async throws -> Snapshot {
        guard CGPreflightScreenCaptureAccess() else { throw Issue.setup("允许录屏后才能查看窗口") }
        guard let id = frontWindow(pid) else { throw Issue.hint("请先切到要操作的窗口") }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let w = content.windows.first(where: {
            $0.windowID == id && $0.owningApplication?.processID == pid && $0.frame.width >= 120 && $0.frame.height >= 70
        }) else { throw Issue.hint("请先切到要操作的窗口") }
        let config = SCStreamConfiguration()
        let factor = min(1.5, 1440 / max(w.frame.width, w.frame.height))
        config.width = Int(w.frame.width * factor)
        config.height = Int(w.frame.height * factor)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.scalesToFit = true
        let filter = SCContentFilter(desktopIndependentWindow: w)
        try Task.checkCancellation()
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard let jpeg = encode ? NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.72]) : Data() else {
            throw Issue.hint("无法读取窗口画面")
        }
        let field = focus(pid)
        return Snapshot(id: w.windowID, pid: pid, app: w.owningApplication?.applicationName ?? "",
                        bounds: w.frame, jpeg: jpeg, image: image, focus: field, isSecure: secure(field))
    }

    private static func onTop(_ id: CGWindowID, at point: CGPoint) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowAlpha as String] as? Double ?? 0) > 0 {
            guard let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: dict), frame.contains(point) else { continue }
            if w[kCGWindowOwnerPID as String] as? pid_t == getpid(), w[kCGWindowName as String] as? String == "Kite Marker" { continue }
            return w[kCGWindowNumber as String] as? CGWindowID == id
        }
        return false
    }

    static let keys: [String: CGKeyCode] = ["return":36, "tab":48, "escape":53, "space":49,
        "down":125, "up":126, "left":123, "right":124, "find":3, "search":3, "selectAll":0, "copy":8]
    static func send(_ event: CGEvent?) throws {
        try Task.checkCancellation()
        guard let event else { throw Issue.hint("无法发送操作") }
        event.setIntegerValueField(.eventSourceUserData, value: stamp)
        event.post(tap: .cghidEventTap)
    }

    @MainActor static func apply(_ action: Proposal, to original: Snapshot) async throws {
        guard AXIsProcessTrusted() else { throw Issue.setup("需要辅助功能权限") }
        NSApp.keyWindow?.resignKey()
        let clicking = action.action == .click || action.action == .double
        let fresh = clicking ? try await capture(pid: original.pid, encode: false) : nil
        try Task.checkCancellation()
        guard CGPreflightScreenCaptureAccess(), NSWorkspace.shared.frontmostApplication?.processIdentifier == original.pid,
              let info = frontInfo(original.pid), info[kCGWindowNumber as String] as? CGWindowID == original.id,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              CGRect(dictionaryRepresentation: bounds) == original.bounds else { throw stale }
        var field: AXUIElement?
        if action.action == .type || action.action == .key {
            field = focus(original.pid)
            guard !secure(field), !original.isSecure else { throw Issue.hint("不能操作密码框") }
            guard let before = original.focus, let field, CFEqual(before, field) else { throw stale }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == original.pid,
                  frontWindow(original.pid) == original.id else { throw stale }
        }
        let text = action.text ?? ""
        switch action.action {
        case .click, .double:
            guard let fresh, fresh.id == original.id, fresh.bounds == original.bounds,
                  let point = original.location(action), onTop(original.id, at: point),
                  let expected = original.patch(point), fresh.patch(point) == expected else { throw stale }
            for index in 1...(action.action == .double ? 2 : 1) {
                for kind: CGEventType in [.leftMouseDown, .leftMouseUp] {
                    let event = CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point, mouseButton: .left)
                    event?.setIntegerValueField(.mouseEventClickState, value: Int64(index))
                    try send(event)
                }
            }
        case .scroll:
            let point = CGPoint(x: original.bounds.midX, y: original.bounds.midY)
            guard onTop(original.id, at: point) else { throw stale }
            let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                 wheel1: text == "up" ? 460 : -460, wheel2: 0, wheel3: 0)
            wheel?.location = point
            try send(wheel)
        case .key:
            guard let code = keys[text] else { throw stale }
            for down in [true,false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                event?.flags = ["find","search","copy","selectAll"].contains(text) ? .maskCommand : []
                try send(event)
            }
        case .type:
            guard let field else { throw stale }
            try Task.checkCancellation()
            guard AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString) == .success else {
                throw Issue.hint("当前窗口不支持直接输入")
            }
        default: throw stale
        }
    }
}
