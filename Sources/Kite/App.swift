import AppKit
import SwiftUI
import Carbon.HIToolbox

#if DEBUG
let previewing = ProcessInfo.processInfo.environment["KITE_PREVIEW_DIR"] != nil
#else
let previewing = false
#endif

final class Panel: NSPanel {
    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { false }
    convenience init(_ name: String, _ frame: CGRect = .zero) {
        self.init(contentRect: frame, styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        title = name
        level = .floating
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        isReleasedWhenClosed = false
    }
}

// Controls answer the first click without taking the keyboard from the app underneath.
final class Host: NSHostingView<Bar> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@main @MainActor final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    let session = Session()
    private var focus = 0
    private var item: NSStatusItem?
    let menu = NSMenu()
    private var takeover: Any?
    private var settle: Task<Void, Never>?
    private var held = CGSize.zero
    var dragging = false
    var window: Panel!
    var host: Host!
    private var pane: NSWindow?
    private var tour: Tour?
    private var services: [Route] = []
    private var restoreBar = false
    private var previousApp: NSRunningApplication?
    private var marker: Panel?
    private var ink: Panel?
    private var anchor = CGPoint.zero
    private var avoid = CGRect.null
    private var hideMarker: Task<Void, Never>?
    private var hotkey: EventHotKeyRef?
    private var stopKey: EventHotKeyRef?
    private var observers: [Any] = []
    private func makeBar() -> Bar {
        Bar(s: session, focus: focus, toggle: { [weak self] in self?.toggle() }, present: { [weak self] in self?.present() })
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = Panel("Kite")
        window.hasShadow = false
        window.becomesKeyOnlyIfNeeded = true
        host = Host(rootView: makeBar())
        host.sizingOptions = []
        window.contentView = host
        session.layout = { [weak self] in self?.resize() }
        session.composing = { [weak self] in
            (self?.window.firstResponder as? NSTextView)?.hasMarkedText() ?? false
        }
        session.openSettings = { [weak self] in self?.settings($0) }
        session.showMarker = { [weak self] in self?.point($0) }
        session.clearMarker = { [weak self] in self?.clear() }
        session.releaseKeyboard = { [weak self] in
            guard let self else { return false }
            if self.window.isKeyWindow { self.yieldKey() }
            return !self.window.isKeyWindow
        }
        session.draw = { [weak self] in self?.annotate() }
        session.center = { [weak self] in self?.centerBar() }
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["KITE_PREVIEW_DIR"] {
            Task { await snapshot(path) }
            return
        }
        #endif
        session.watchAudio()
        window.delegate = self
        installMenu()
        installKeys()
        if let saved = UserDefaults.standard.string(forKey: "anchor") {
            anchor = NSPointFromString(saved)
            resize()
        } else { centerBar() }
        if UserDefaults.standard.bool(forKey: "welcomed") { window.orderFrontRegardless() } else { welcome() }
    }

    // The anchor is the top centre of the glass with its margin, wherever the window extends from it.
    private static let head = Session.row + Bar.inset * 2
    private func pinned(_ area: CGRect) -> CGPoint {
        let side = Session.dot / 2 + Bar.inset
        return CGPoint(x: min(max(area.minX + side, anchor.x), area.maxX - side).rounded(),
                       y: min(max(area.minY + Self.head, anchor.y), area.maxY).rounded())
    }
    private var area: CGRect? {
        let center = CGPoint(x: anchor.x, y: anchor.y - Self.head / 2)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? window.screen ?? NSScreen.main
        return screen?.visibleFrame
    }
    func savePosition() {
        dragging = false
        let frame = window.frame
        anchor = CGPoint(x: frame.midX + session.shift, y: session.flipped ? frame.minY + Self.head : frame.maxY)
        if let area { anchor = pinned(area) }
        resize()
        UserDefaults.standard.set(NSStringFromPoint(anchor), forKey: "anchor")
    }
    @objc func centerBar() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        anchor = CGPoint(x: area.midX,y: area.maxY)
        resize()
        if !previewing { UserDefaults.standard.removeObject(forKey: "anchor") }
    }
    func resize() {
        status()
        watch()
        guard !dragging else { return }
        let size = session.size
        // Grow at once, shrink after the glass has finished leaving.
        let room = CGSize(width: max(size.width, held.width), height: max(size.height, held.height))
        held = room
        place(room)
        settle?.cancel()
        guard room != size else { return }
        settle = Task {
            try? await Task.sleep(for: .milliseconds(360))
            guard !Task.isCancelled, !dragging else { return }
            held = size
            place(size)
        }
    }
    private func place(_ size: CGSize) {
        guard let area else { return }
        let w = size.width + Bar.inset * 2, h = size.height + Bar.inset * 2
        let at = pinned(area)
        let flipped = at.y - Self.head / 2 < area.midY
        var frame = NSRect(x: min(max(area.minX, at.x-w/2),area.maxX-w).rounded(),
                           y: min(max(area.minY, flipped ? at.y-Self.head : at.y-h),area.maxY-h),width:w,height:h)
        // Near a screen edge the glass leans inwards. The lean follows its final size, not the window's.
        let half = session.size.width / 2 + Bar.inset, shift = at.x - frame.midX
        let lean = min(max(area.minX + half, at.x), area.maxX - half) - at.x
        if session.flipped != flipped { session.flipped = flipped }
        if session.shift != shift { session.shift = shift }
        if session.lean != lean { session.lean = lean }
        if frame.intersects(avoid) {
            let candidates = [CGPoint(x:frame.minX,y:avoid.minY-h), CGPoint(x:frame.minX,y:avoid.maxY),
                              CGPoint(x:area.minX,y:frame.minY), CGPoint(x:area.maxX-w,y:frame.minY)]
            if let free = candidates.map({ CGRect(origin:$0,size:frame.size) }).first(where: { area.contains($0) && !avoid.intersects($0) }) {
                frame = free
            }
        }
        frame.origin.x.round(); frame.origin.y.round()
        if frame != window.frame { window.setFrame(frame, display: true) }
        // A submitted text command should give the keyboard back immediately.
        if session.compact, window.isKeyWindow, session.phase == .thinking || session.phase == .acting { yieldKey() }
    }
    private func yieldKey() {
        window.orderOut(nil)
        window.orderFrontRegardless()
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard window != nil else { return }
        if session.busy { session.stop("屏幕变了") }
        dragging = false
        clear(); endInk(); resize()
    }
    func applicationWillTerminate(_ notification: Notification) {
        if pane != nil { session.settings.commit() }
        session.endSession()
    }

    @objc func toggle() {
        if window.isVisible, !session.compact { fold() } else { present() }
    }
    func summon() {
        if let tour, tour.step == 0 { withAnimation(.spring(duration: 0.4)) { tour.step = 1 }; return }
        if window.isKeyWindow, !session.compact { if !session.composing() { fold() } } else { present() }
    }
    private func fold() {
        session.compact = true
        resize()
        if window.isKeyWindow { yieldKey() }
    }
    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === window, !session.compact, !session.hasDraft else { return }
        session.compact = true
        resize()
    }
    @objc func present() {
        if let pane { NSApp.activate(); pane.makeKeyAndOrderFront(nil); return }
        endInk()
        dragging = false
        session.compact = false
        focus += 1
        host.rootView = makeBar()
        resize()
        window.makeKeyAndOrderFront(nil)
    }
    @objc func hide() {
        dragging = false
        endInk()
        session.endSession()
        window.orderOut(nil)
    }
    @objc func voice() { window.orderFrontRegardless(); session.toggleMic() }
    @objc func cancel() {
        if ink != nil { endInk() }
        else if session.busy || session.connecting { session.stop() }
        else if !session.caption.isEmpty { session.closeResult() }
        else if !session.compact { fold() }
    }
    @objc func general() { settings(.general) }
    @objc func recent() { settings(.history) }
    func settings(_ page: Session.Page) {
        if let pane { NSApp.activate(); pane.makeKeyAndOrderFront(nil); return }
        if !session.busy { open(settingsWindow(page)) }
    }
    func settingsWindow(_ page: Session.Page) -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        let lane: Channel = page == .service ? session.servicePage : .decide
        for page in Session.Page.allCases {
            let view = NSHostingController(rootView: SettingsView(s: session, page: page, lane: lane))
            view.title = page.rawValue
            let tab = NSTabViewItem(viewController: view)
            tab.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(tab)
        }
        tabs.selectedTabViewItemIndex = Session.Page.allCases.firstIndex(of: page) ?? 0
        let pane = NSWindow(contentViewController: tabs)
        pane.styleMask = [.titled,.closable]
        pane.toolbarStyle = .preference
        return pane
    }
    private func welcome() {
        let tour = Tour()
        let pane = NSWindow(contentRect: NSRect(origin: .zero, size: Welcome.size),
                            styleMask: [.titled,.closable,.fullSizeContentView], backing: .buffered, defer: false)
        pane.title = "Kite"
        pane.titleVisibility = .hidden
        pane.titlebarAppearsTransparent = true
        pane.isMovableByWindowBackground = true
        pane.contentView = NSHostingView(rootView: Welcome(tour: tour, p: session.settings, shortcut: session.shortcut) { [weak self, weak pane] in
            pane?.close()
            // The first thing to try needs no key: Return opens Finder.
            self?.session.draft = "打开访达"
            self?.present()
        })
        self.tour = tour
        open(pane)
        restoreBar = true
    }
    private func open(_ pane: NSWindow) {
        if session.live || session.connecting { session.toggleMic() }
        clear()
        services = session.settings.minds
        previousApp = NSWorkspace.shared.frontmostApplication
        restoreBar = window.isVisible
        window.orderOut(nil)
        pane.delegate = self
        pane.isReleasedWhenClosed = false
        pane.center()
        self.pane = pane
        NSApp.activate()
        pane.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === pane else { return }
        pane = nil
        if tour != nil { tour = nil; UserDefaults.standard.set(true, forKey: "welcomed") }
        let failure = session.settings.commit()
        if session.settings.minds != services { session.forgetContext() }
        if session.phase == .failed { session.closeResult() }
        if NSApp.isActive { previousApp?.activate() }
        previousApp = nil
        if restoreBar { window.orderFrontRegardless() }
        restoreBar = false
        if let failure { session.flash(failure) } else { session.layout() }
    }

    func installMenu() {
        let main = NSMenu(), edits = NSMenu(title: "编辑")
        for (title, name, key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),
                                   ("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edits.addItem(withTitle: title, action: Selector(name), keyEquivalent: key)
        }
        main.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edits
        NSApp.mainMenu = main
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.autoenablesItems = false
        menu.delegate = self
        item?.menu = menu
        status()
    }
    private static func mark(_ color: NSColor?) -> NSImage {
        let path = NSBezierPath(cgPath: KiteMark().path(in: CGRect(x: 1, y: 1, width: 16, height: 16)).cgPath)
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            (color ?? .black).setFill()
            path.fill()
            return true
        }
        image.isTemplate = color == nil
        image.accessibilityDescription = "Kite"
        return image
    }
    private static let quiet = mark(nil), listening = mark(NSColor(Stroke.ink))
    func status() {
        guard let button = item?.button else { return }
        let image = session.live ? Self.listening : Self.quiet
        if button.image !== image { button.image = image }
        let tip = ink != nil ? "标注" : session.status
        if button.toolTip != tip { button.toolTip = tip }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, _ enabled: Bool = true, key: String = "", with flags: NSEvent.ModifierFlags = .command) {
            let row = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            row.target = self; row.isEnabled = enabled; row.keyEquivalentModifierMask = flags
        }
        if ink != nil { add("结束标注", #selector(endInk)); return }
        let free = pane == nil, ready = free && !session.busy
        let open = window.isVisible && !session.compact
        add(open ? "收起" : "唤起", #selector(toggle), key: session.shortcut ? " " : "", with: .option)
        add(session.live ? "关闭麦克风" : session.connecting ? "取消连接" : "开启语音", #selector(voice), free)
        if session.busy { add("停止", #selector(cancel)) }
        menu.addItem(.separator())
        add("标注屏幕", #selector(annotate), ready)
        add("本次记录", #selector(recent), ready)
        add("设置…", #selector(general), ready, key: ",")
        menu.addItem(.separator())
        add("移回顶部", #selector(centerBar))
        add("隐藏", #selector(hide), free)
        menu.addItem(withTitle: "退出 Kite", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    func installKeys() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == 0x4B495445 else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { [id = key.id] in
                guard let app = NSApp.delegate as? App else { return }
                if id == 1 { app.summon() }
                else if app.watchingInput { app.cancel() }
            }
            return noErr
        }, 1, &type, nil, nil)
        session.shortcut = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey),
            EventHotKeyID(signature: 0x4B495445, id: 1), GetApplicationEventTarget(), 0, &hotkey) == noErr
        if !session.shortcut { session.flash("⌥ 空格已被占用") }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, event.keyCode == 53, !self.session.composing(),
                  event.window === self.window || self.ink != nil else { return event }
            self.cancel(); return nil
        }) { observers.append(local) }
    }

    // Global input is observed only while there is something to take over.
    private var watchingInput: Bool { session.busy || session.connecting || ink != nil }
    private func watch() {
        guard !previewing else { return }
        guard watchingInput != (takeover != nil) else { return }
        guard watchingInput else {
            // This can run inside the monitor's own handler, so remove it on the next pass.
            DispatchQueue.main.async { [self] in
                guard !watchingInput, let old = takeover else { return }
                NSEvent.removeMonitor(old); takeover = nil
                if let stopKey { UnregisterEventHotKey(stopKey); self.stopKey = nil }
            }
            return
        }
        if AXIsProcessTrusted() { session.stopShortcut = "Esc" }
        else {
            let registered = RegisterEventHotKey(UInt32(kVK_Escape), UInt32(optionKey),
                EventHotKeyID(signature: 0x4B495445, id: 2), GetApplicationEventTarget(), 0, &stopKey)
            session.stopShortcut = registered == noErr ? "⌥ Esc" : ""
        }
        let flags: NSEvent.EventTypeMask = [.keyDown,.leftMouseDown,.rightMouseDown,.scrollWheel,.mouseMoved]
        takeover = NSEvent.addGlobalMonitorForEvents(matching: flags) { [weak self] event in
            guard let self, self.watchingInput else { return }
            let escape = event.type == .keyDown && event.keyCode == 53
            if !escape {
                guard self.ink == nil, self.session.steering else { return }
                if event.type == .scrollWheel && !event.momentumPhase.isEmpty { return }
                if event.type == .mouseMoved {
                    guard self.session.phase == .acting, hypot(event.deltaX, event.deltaY) > 5,
                          !self.window.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation) else { return }
                }
            }
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Desktop.stamp else { return }
            if escape { self.cancel() } else { self.session.stop("已接管") }
        }
    }

    @objc func annotate() {
        guard !session.busy, ink == nil, let screen = window.screen ?? NSScreen.main else { return }
        clear()
        if session.live || session.connecting { session.toggleMic() }
        window.orderOut(nil)
        let panel = Panel("Kite Ink", screen.visibleFrame)
        panel.hasShadow = false
        panel.contentView = NSHostingView(rootView: Ink { [weak self] in self?.endInk() })
        ink = panel
        panel.makeKeyAndOrderFront(nil)
        status(); watch()
    }
    @objc func endInk() {
        guard let ink else { return }
        ink.orderOut(nil)
        self.ink = nil
        window.orderFrontRegardless(); status(); watch()
    }
    func point(_ mark: Guide) {
        clear()
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let at = CGPoint(x:mark.from.x,y:top-mark.from.y)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(at) }) else { return }
        let area = screen.frame
        var local = mark
        let delta = CGPoint(x:area.minX,y:top-area.maxY)
        local.from.x -= delta.x; local.from.y -= delta.y
        local.to.x -= delta.x; local.to.y -= delta.y
        let box = mark.bounds
        avoid = CGRect(x:box.minX, y:top-box.maxY, width:box.width,height:box.height).insetBy(dx:-40,dy:-40)
        resize()
        let frame = window.frame
        let obstruction = CGRect(x:frame.minX-area.minX,y:area.maxY-frame.maxY,width:frame.width,height:frame.height)
        let panel = Panel("Kite Marker",area)
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        panel.contentView = NSHostingView(rootView: Hint(guide: local, avoid: obstruction,
            origin: window.isVisible && obstruction.intersects(CGRect(origin: .zero, size: area.size)) ? CGPoint(x: obstruction.midX, y: obstruction.midY) : nil))
        panel.orderFrontRegardless()
        marker = panel
        hideMarker = Task {
            try? await Task.sleep(for: .milliseconds(mark.click ? 260 : 5000))
            if !Task.isCancelled, session.phase != .confirm { clear(); resize() }
        }
    }
    func clear() {
        hideMarker?.cancel(); marker?.orderOut(nil); marker = nil
        avoid = .null
    }
}
