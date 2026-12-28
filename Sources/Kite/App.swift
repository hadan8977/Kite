import AppKit
import SwiftUI
import Carbon.HIToolbox

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@main @MainActor final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private let session = Session()
    private var focus = 0
    private var item: NSStatusItem!
    private var window: Panel!
    private var host: NSHostingView<Bar>!
    private var preferences: NSWindow?
    private var marker: NSPanel?
    private var hideMarker: Task<Void, Never>?
    private var hotkey: EventHotKeyRef?
    private var lastMouse = NSEvent.mouseLocation
    private var observers: [Any] = []

    private func makeBar() -> Bar {
        Bar(session: session, focus: focus) { [weak self] in self?.hide() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = Panel(contentRect: .zero, styleMask: [.borderless,.nonactivatingPanel],
                       backing: .buffered, defer: false)
        window.title = "Kite"
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.delegate = self
        host = NSHostingView(rootView: makeBar())
        host.sizingOptions = []
        window.contentView = host
        session.layout = { [weak self] in self?.resize() }
        session.openSettings = { [weak self] in self?.settings() }
        session.showMarker = { [weak self] in self?.point(at: $0) }
        session.clearMarker = { [weak self] in self?.clear() }
        position()
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["KITE_PREVIEW_DIR"] {
            Task { await snapshot(path) }
            return
        }
        #endif
        installMenu()
        installKeys()
        window.orderFrontRegardless()
    }

    #if DEBUG
    // Exercise the real hosting window with fixture states. Never capture other apps.
    func snapshot(_ path: String) async {
        let url = URL(fileURLWithPath: path)
        window.orderFrontRegardless()
        for name in ["idle","listen","busy","compact","allow","reply","error"] {
            session.compact = name == "compact"
            session.live = name != "idle" && name != "error"
            session.phase = .idle
            session.caption = ""; session.pending = ""; session.transcript = ""
            switch name {
            case "listen": session.phase = .hearing; session.level = 0.83; session.transcript = "打开访达，找昨天的文稿"
            case "busy","compact": session.phase = .thinking; session.transcript = "找到我昨天写的计划书"
            case "allow": session.phase = .confirm; session.pending = "访达  ·  单击标记处  文稿"
            case "reply": session.caption = "找到了两份文稿，最近修改的是「年度计划」。"
            case "error": session.phase = .failed; session.caption = "请在设置中填入方舟 API Key"
            default: break
            }
            window.appearance = NSAppearance(named: ["busy","compact","reply"].contains(name) ? .darkAqua : .aqua)
            resize()
            try? await Task.sleep(for: .milliseconds(350))
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent(name + ".png"))
            }
        }
        window.orderOut(nil)
        NSApp.terminate(nil)
    }
    #endif

    func position() {
        let origin = UserDefaults.standard.string(forKey: "anchor").map(NSPointFromString)
        let target = NSScreen.screens.first { screen in origin.map { screen.visibleFrame.contains($0) } ?? false }
        let screen = target ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        let anchor = target == nil ? NSPoint(x: area.midX, y: area.maxY - 10) : origin!
        window.setFrame(NSRect(origin: anchor, size: .zero), display: false)
        resize()
    }

    func resize() {
        let bounds = window.frame
        let anchor = CGPoint(x: bounds.midX, y: bounds.maxY)
        let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? window.screen ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let w = (session.compact ? Bar.mini : Bar.width) + Bar.inset * 2
        let h = Bar.height + Bar.extra(session) + Bar.inset * 2
        let frame = NSRect(x: min(max(area.minX, anchor.x - w/2), area.maxX - w),
                           y: min(max(area.minY, anchor.y - h), area.maxY - h), width: w, height: h).integral
        if frame != bounds { window.setFrame(frame, display: true) }
    }

    func windowDidMove(_ notification: Notification) {
        guard let moved = notification.object as? NSWindow, moved === window, moved.isVisible else { return }
        let anchor = NSPoint(x: moved.frame.midX, y: moved.frame.maxY)
        UserDefaults.standard.set(NSStringFromPoint(anchor), forKey: "anchor")
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) { if window != nil { resize() } }
    func applicationWillTerminate(_ notification: Notification) { session.endSession() }
    func applicationDidResignActive(_ notification: Notification) { lastMouse = NSEvent.mouseLocation }

    @objc func present() {
        preferences?.close()
        session.compact = false
        focus += 1
        host.rootView = makeBar()
        resize()
        window.makeKeyAndOrderFront(nil)
    }
    @objc func hide() {
        session.endSession()
        window.orderOut(nil)
    }
    @objc func voice() { window.orderFrontRegardless(); session.toggleMic() }
    @objc func cancel() {
        if session.busy { session.stop() }
        else { hide() }
    }
    @objc func settings() {
        if let preferences, preferences.isVisible { NSApp.activate(); preferences.makeKeyAndOrderFront(nil); return }
        session.endSession()
        let pane = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 470, height: 554),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        pane.title = "Kite 设置"
        pane.isReleasedWhenClosed = false
        pane.contentView = NSHostingView(rootView: SettingsView(settings: session.settings) { [weak pane] in pane?.close() })
        pane.center()
        preferences = pane
        NSApp.activate()
        pane.makeKeyAndOrderFront(nil)
    }

    func installMenu() {
        let main = NSMenu()
        let edits = NSMenu(title: "编辑")
        for (title, name, key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),
                                   ("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edits.addItem(withTitle: title, action: Selector(name), keyEquivalent: key)
        }
        main.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edits
        NSApp.mainMenu = main
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: "Kite")
        let menu = NSMenu()
        for (label, selector) in [("唤起 Kite", #selector(present)), ("切换麦克风", #selector(voice)),
                                  ("停止", #selector(cancel)), ("隐藏并断开", #selector(hide)), ("设置…", #selector(settings))] {
            let entry = menu.addItem(withTitle: label, action: selector, keyEquivalent: "")
            entry.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Kite", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
    }

    func installKeys() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { (NSApp.delegate as? App)?.present() }
            return noErr
        }, 1, &type, nil, nil)
        let result = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey),
                        EventHotKeyID(signature: 0x4B495445, id: 1), GetApplicationEventTarget(), 0, &hotkey)
        if result != noErr { session.stop("⌥ 空格已被占用，可从菜单栏唤起") }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, event.window === self.window, event.keyCode == 53 else { return event }
            self.cancel()
            return nil
        }) { observers.append(local) }
        let flags: NSEvent.EventTypeMask = [.keyDown,.leftMouseDown,.rightMouseDown,.scrollWheel,.mouseMoved,.leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: flags, handler: { [weak self] event in
            guard let self, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Desktop.stamp else { return }
            if event.type == .keyDown, event.keyCode == 53, self.window.isVisible {
                self.cancel(); return
            }
            guard self.session.busy, self.session.phase != .starting else { return }
            if event.type == .mouseMoved {
                if [.confirm,.reading,.hearing].contains(self.session.phase) { return }
                let current = NSEvent.mouseLocation
                guard hypot(current.x - self.lastMouse.x, current.y - self.lastMouse.y) > 12 else { return }
                self.lastMouse = current
            }
            self.session.stop("已接管")
        }) { observers.append(global) }
    }

    func point(at p: CGPoint) {
        clear()
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let frame = NSRect(x: p.x-44, y: top-p.y-44, width: 88, height: 88)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Kite Marker"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.level = .statusBar
        panel.contentView = NSHostingView(rootView: Pointer())
        panel.orderFrontRegardless()
        marker = panel
        hideMarker = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, session.phase != .confirm { clear() }
        }
    }
    func clear() { hideMarker?.cancel(); marker?.orderOut(nil); marker = nil }
}
