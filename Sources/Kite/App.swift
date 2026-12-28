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
    private var statusIcon = ""
    var window: Panel!
    var host: NSHostingView<Bar>!
    private var preferences: NSWindow?
    private var restoreBar = false
    private var previousApp: NSRunningApplication?
    private var marker: Panel?
    private var ink: Panel?
    private var anchor = CGPoint.zero
    private var avoid = CGRect.null
    private var hideMarker: Task<Void, Never>?
    private var hotkey: EventHotKeyRef?
    private var observers: [Any] = []
    private func makeBar() -> Bar {
        Bar(s: session, focus: focus) { [weak self] in self?.hide() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = Panel("Kite")
        window.hasShadow = false
        host = NSHostingView(rootView: makeBar())
        host.sizingOptions = []
        window.contentView = host
        session.layout = { [weak self] in self?.resize() }
        session.composing = { [weak self] in
            (self?.window.firstResponder as? NSTextView)?.hasMarkedText() ?? false
        }
        session.openSettings = { [weak self] in self?.settings($0) }
        session.showMarker = { [weak self] in self?.point($0) }
        session.clearMarker = { [weak self] in self?.clear() }
        session.draw = { [weak self] in self?.annotate() }
        session.center = { [weak self] in self?.centerBar() }
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["KITE_PREVIEW_DIR"] {
            Task { await snapshot(path) }
            return
        }
        #endif
        session.watchAudio()
        installMenu()
        installKeys()
        if let saved = UserDefaults.standard.string(forKey: "anchor") {
            anchor = NSPointFromString(saved)
            resize()
        } else { centerBar() }
        window.orderFrontRegardless()
    }

    func savePosition() {
        anchor = CGPoint(x: window.frame.midX, y: window.frame.maxY)
        resize()
        anchor = CGPoint(x: window.frame.midX, y: window.frame.maxY)
        UserDefaults.standard.set(NSStringFromPoint(anchor), forKey: "anchor")
    }
    @objc func centerBar() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        anchor = CGPoint(x: area.midX,y: area.maxY - 8)
        resize()
        if !previewing { UserDefaults.standard.removeObject(forKey: "anchor") }
    }
    func resize() {
        status()
        let screen = NSScreen.screens.first { $0.frame.insetBy(dx: -1,dy: -1).contains(anchor) } ?? window.screen ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let w = session.span + Bar.inset * 2, h = Bar.row + session.extra + Bar.inset * 2
        var frame = NSRect(x: min(max(area.minX, anchor.x-w/2),area.maxX-w),
                           y: min(max(area.minY, anchor.y-h),area.maxY-h),width:w,height:h)
        if frame.intersects(avoid) {
            let candidates = [CGPoint(x:frame.minX,y:avoid.minY-h), CGPoint(x:frame.minX,y:avoid.maxY),
                              CGPoint(x:area.minX,y:frame.minY), CGPoint(x:area.maxX-w,y:frame.minY)]
            if let free = candidates.map({ CGRect(origin:$0,size:frame.size) }).first(where: { area.contains($0) && !avoid.intersects($0) }) {
                frame = free
            }
        }
        frame.origin.x.round(); frame.origin.y.round()
        if frame != window.frame { window.setFrame(frame, display: true) }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard window != nil else { return }
        if session.busy { session.stop("显示器已变化") }
        clear(); endInk(); resize()
    }
    func applicationWillTerminate(_ notification: Notification) { session.endSession() }

    @objc func present() {
        if let pane = preferences, pane.isVisible { pane.makeKeyAndOrderFront(nil); return }
        endInk()
        session.compact = false
        focus += 1
        host.rootView = makeBar()
        resize()
        window.makeKeyAndOrderFront(nil)
    }
    @objc func hide() {
        endInk()
        session.endSession()
        window.orderOut(nil)
    }
    @objc func voice() { window.orderFrontRegardless(); session.toggleMic() }
    @objc func cancel() {
        if ink != nil { endInk() }
        else if session.busy || session.connecting { session.stop() }
        else if !session.caption.isEmpty { session.closeResult() }
        else { hide() }
    }
    @objc func general() { settings(.general) }
    @objc func recent() { settings(.history) }
    func settings(_ page: Session.Page) {
        if let pane = preferences, pane.isVisible { NSApp.activate(); pane.makeKeyAndOrderFront(nil); return }
        guard !session.busy else { return }
        if session.live || session.connecting { session.toggleMic() }
        clear()
        let pane = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 468, height: 458),
                            styleMask: [.titled,.closable], backing: .buffered, defer: false)
        previousApp = NSWorkspace.shared.frontmostApplication
        restoreBar = window.isVisible
        window.orderOut(nil)
        pane.delegate = self
        pane.title = "Kite 设置"
        pane.isReleasedWhenClosed = false
        pane.contentView = NSHostingView(rootView: SettingsView(s: session, page: page) { [weak pane] in pane?.close() })
        pane.center()
        preferences = pane
        NSApp.activate()
        pane.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let pane = notification.object as? NSWindow, pane === preferences else { return }
        preferences = nil
        if NSApp.isActive { previousApp?.activate() }
        previousApp = nil
        if restoreBar { window.orderFrontRegardless() }
        restoreBar = false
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
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item?.menu = menu
        status()
    }
    func status() {
        guard let button = item?.button else { return }
        let icon = ink != nil ? "pencil.tip" : session.phase == .confirm ? "hand.raised.fill" :
            !session.sharing.isEmpty ? "rectangle.inset.filled.on.rectangle" : session.busy && session.phase != .hearing ? "stop.circle" : session.live ? "waveform" : "paperplane.fill"
        if icon != statusIcon {
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: "Kite")
            statusIcon = icon
        }
        button.toolTip = "Kite · " + (ink != nil ? "屏幕标注" : session.status)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String,_ action: Selector,_ enabled: Bool = true) {
            let row = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
            row.target = self; row.isEnabled = enabled
        }
        if ink != nil { add("结束标注", #selector(endInk)); return }
        let ready = !session.busy && preferences?.isVisible != true
        add("唤起 Kite", #selector(present))
        add(session.live ? "关闭麦克风" : session.connecting ? "取消连接" : session.settings.conversation ? "开启实时对话" : "开启语音", #selector(voice), preferences?.isVisible != true)
        add(session.phase == .reading ? "停止朗读" : "停止任务", #selector(cancel), session.busy)
        menu.addItem(.separator())
        add("屏幕标注…", #selector(annotate), ready)
        add("本次记录", #selector(recent), ready)
        add("设置…", #selector(general), ready)
        add("移回顶部", #selector(centerBar))
        menu.addItem(.separator())
        add("隐藏并断开", #selector(hide), preferences?.isVisible != true)
        menu.addItem(withTitle: "退出 Kite", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    func installKeys() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { (NSApp.delegate as? App)?.present() }
            return noErr
        }, 1, &type, nil, nil)
        session.shortcut = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey),
            EventHotKeyID(signature: 0x4B495445, id: 1), GetApplicationEventTarget(), 0, &hotkey) == noErr
        if !session.shortcut { session.flash("快捷键被占用，请从菜单栏唤起") }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, event.keyCode == 53, !self.session.composing(),
                  event.window === self.window || self.ink != nil else { return event }
            self.cancel(); return nil
        }) { observers.append(local) }
        let flags: NSEvent.EventTypeMask = [.keyDown,.leftMouseDown,.rightMouseDown,.scrollWheel,.mouseMoved,.leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: flags, handler: { [weak self] event in
            guard let self, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Desktop.stamp else { return }
            if self.ink != nil && event.type == .keyDown && event.keyCode == 53 { self.endInk(); return }
            guard self.session.busy else { return }
            if event.type == .keyDown, event.keyCode == 53 { self.cancel(); return }
            if self.session.conversing { return }
            if event.type == .mouseMoved {
                if [.confirm,.reading,.hearing].contains(self.session.phase) { return }
                guard !self.window.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation),
                      hypot(event.deltaX, event.deltaY) > 5 else { return }
            }
            self.session.stop("已接管")
        }) { observers.append(global) }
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
        status()
    }
    @objc func endInk() {
        guard let ink else { return }
        ink.orderOut(nil)
        self.ink = nil
        window.orderFrontRegardless(); status()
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
        panel.contentView = NSHostingView(rootView: Hint(guide:local,avoid:obstruction))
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
