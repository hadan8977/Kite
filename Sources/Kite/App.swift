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
    convenience init(_ name: LocalizedStringResource, _ frame: CGRect = .zero, shadowless: Bool = true) {
        self.init(contentRect: frame, styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        title = String(localized: name)
        level = .floating
        hidesOnDeactivate = false
        if shadowless { hasShadow = false }
        isOpaque = false
        backgroundColor = .clear
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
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
    private var restoreBar = false
    private var previousApp: NSRunningApplication?
    private var marker: Panel?
    private var guides = [Guide]()
    private var ink: Panel?
    private var anchor = CGPoint.zero
    private var avoid = CGRect.null
    private var hideMarker: Task<Void, Never>?
    private var hotkey: EventHotKeyRef?
    private var drawKey: EventHotKeyRef?
    private var stopKey: EventHotKeyRef?
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = Panel("Kite")
        window.becomesKeyOnlyIfNeeded = true
        host = Host(rootView: Bar(s: session))
        host.sizingOptions = []
        window.contentView = host
        Desktop.passThrough = { [weak self] active in
            self?.window.ignoresMouseEvents = active
        }
        Desktop.showHand = { [weak self] in self?.hand($0) }
        session.layout = { [weak self] in self?.resize() }
        session.composing = { [weak self] in
            (self?.window.firstResponder as? NSTextView)?.hasMarkedText() ?? false
        }
        session.openSettings = { [weak self] in self?.settings($0) }
        session.showMarker = { [weak self] in self?.point($0, on: $1) }
        session.clearMarker = { [weak self] in self?.clear() }
        session.endInk = { [weak self] in self?.endInk() }
        session.releaseKeyboard = { [weak self] in self?.yieldKey() ?? false }
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["KITE_PREVIEW_DIR"] {
            Task { await snapshot(path) }
            return
        }
        #endif
        session.watchAudio(); session.watch()
        window.delegate = self
        installMenu()
        installKeys()
        if let saved = UserDefaults.standard.string(forKey: "anchor") {
            anchor = NSPointFromString(saved)
            resize()
        } else { centerBar() }
        if UserDefaults.standard.bool(forKey: "welcomed") {
            shortcutNotice()
            window.orderFrontRegardless()
        } else { welcome() }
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
        place(room)
        settle?.cancel()
        guard room != size else { return }
        settle = Task {
            try? await Task.sleep(for: .milliseconds(360))
            guard !Task.isCancelled, !dragging else { return }
            place(size)
        }
    }
    private func place(_ size: CGSize) {
        held = size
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
        if let ink, let drawing = session.drawing {
            drawing.bar = frame.intersection(ink.frame).offsetBy(dx: -ink.frame.minX, dy: -ink.frame.minY)
        }
        // A submitted text command should give the keyboard back immediately.
        if session.compact, session.working { yieldKey() }
    }
    @discardableResult private func yieldKey() -> Bool {
        guard window.isKeyWindow else { return true }
        window.orderOut(nil)
        window.orderFrontRegardless()
        return !window.isKeyWindow
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard window != nil else { return }
        if session.busy { session.stop("Display changed") }
        session.screen.stop()
        session.syncScreen()
        dragging = false
        clear(); endInk(); resize()
    }
    func applicationWillTerminate(_ notification: Notification) {
        if pane != nil { session.settings.commit() }
        session.rest()
    }

    @objc func toggle() {
        if window.isVisible, !session.compact { fold() } else { present() }
    }
    func summon() {
        if session.recorder == .listening { session.recorder = .idle; return }
        if let tour, tour.step == 0 { withAnimation(.spring(duration: 0.4)) { tour.step = 1 }; return }
        if window.isKeyWindow, !session.compact { fold() } else { present() }
    }
    private func fold() {
        guard !session.composing() else { return }
        session.compact = true
        resize()
        yieldKey()
        ink?.makeKey()
    }
    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === pane { session.recorder = .idle }
        guard notification.object as? NSWindow === window, ink == nil, !session.compact, !session.hasDraft else { return }
        session.compact = true
        resize()
    }
    @objc func present() {
        if let pane { NSApp.activate(ignoringOtherApps: true); pane.makeKeyAndOrderFront(nil); return }
        dragging = false
        session.hidden = false
        session.compact = false
        host.rootView.focus += 1
        resize()
        window.makeKeyAndOrderFront(nil)
    }
    @objc func hide() {
        dragging = false
        endInk()
        session.rest()
        window.orderOut(nil)
    }
    @objc func voice() { session.hidden = false; window.orderFrontRegardless(); session.toggleMic() }
    @objc func cancel() {
        if ink != nil { endInk() }
        else if session.busy || session.connecting { session.stop() }
        else if !session.caption.isEmpty { session.closeResult() }
        else if !session.compact { fold() }
    }
    @objc func general() { settings(.general) }
    @objc func recent() { settings(.history) }
    func settings(_ page: Session.Page) {
        if pane != nil { present() }
        else if !session.busy { open(settingsWindow(page)); pane?.makeFirstResponder(nil) }
    }
    func settingsWindow(_ page: Session.Page) -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        let lane: Channel = page == .service ? session.servicePage : .decide
        for page in Session.Page.allCases {
            let view = NSHostingController(rootView: SettingsView(s: session, page: page, lane: lane))
            view.title = page.name
            view.sizingOptions = .preferredContentSize
            let tab = NSTabViewItem(viewController: view)
            // The system paints a chosen tab in its accent, and blue belongs to the logo.
            tab.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: page.name)?.withSymbolConfiguration(.init(paletteColors: [.labelColor]))
            tabs.addTabViewItem(tab)
        }
        tabs.selectedTabViewItemIndex = Session.Page.allCases.firstIndex(of: page) ?? 0
        let pane = NSWindow(contentViewController: tabs)
        pane.styleMask = [.titled,.closable]
        pane.toolbarStyle = .preference
        pane.toolbar?.displayMode = .iconOnly
        return pane
    }
    private func welcome() {
        let tour = Tour()
        let pane = NSWindow(contentRect: NSRect(origin: .zero, size: Welcome.size),
                            styleMask: [.titled,.closable,.fullSizeContentView], backing: .buffered, defer: false)
        pane.title = String(localized: "Kite")
        pane.titleVisibility = .hidden
        pane.titlebarAppearsTransparent = true
        pane.isMovableByWindowBackground = true
        let view = NSHostingView(rootView: Welcome(tour: tour, p: session.settings, s: session) { [weak self, weak pane] in
            pane?.close()
            // The first thing to try needs no key: Return opens Finder.
            self?.session.draft = String(localized: "Open Finder")
            self?.present()
        })
        view.safeAreaRegions = []
        pane.contentView = view
        self.tour = tour
        open(pane)
    }
    private func open(_ pane: NSWindow) {
        endInk()
        previousApp = NSWorkspace.shared.frontmostApplication
        restoreBar = tour != nil || window.isVisible
        // Half a service typed in is no service, so nothing goes out meanwhile.
        session.rest()
        window.orderOut(nil)
        pane.delegate = self
        pane.isReleasedWhenClosed = false
        pane.center()
        self.pane = pane
        present()
    }
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === pane else { return }
        pane = nil
        session.recorder = .idle
        let failure = session.settings.commit()
        if session.phase == .failed { session.closeResult() }
        if tour != nil { tour = nil; UserDefaults.standard.set(true, forKey: "welcomed"); shortcutNotice() }
        if NSApp.isActive { previousApp?.activate() }
        previousApp = nil
        if restoreBar { session.hidden = false; window.orderFrontRegardless() }
        if let failure { session.flash(failure) } else { session.layout() }
    }

    func installMenu() {
        let main = NSMenu(), edits = NSMenu(title: String(localized: "Edit"))
        let items: [(LocalizedStringResource,String,String)] = [("Undo","undo:","z"),("Cut","cut:","x"),("Copy","copy:","c"),
                                                               ("Paste","paste:","v"),("Select All","selectAll:","a"),("Close","performClose:","w")]
        for (title, name, key) in items {
            edits.addItem(withTitle: String(localized: title), action: Selector(name), keyEquivalent: key)
        }
        edits.addItem(withTitle: String(localized: "Settings…"), action: #selector(general), keyEquivalent: ",").target = self
        main.addItem(withTitle: edits.title, action: nil, keyEquivalent: "").submenu = edits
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
        image.accessibilityDescription = String(localized: "Kite")
        return image
    }
    private static let quiet = mark(nil), listening = mark(NSColor(Guide.ink))
    func status() {
        guard let button = item?.button else { return }
        let image = session.live ? Self.listening : Self.quiet
        if button.image !== image { button.image = image }
        let tip = ink != nil ? String(localized: "Annotating") : session.status
        if button.toolTip != tip { button.toolTip = tip }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: LocalizedStringResource, _ action: Selector, _ enabled: Bool = true, key: String = "", with flags: NSEvent.ModifierFlags = .command) {
            let row = menu.addItem(withTitle: String(localized: title), action: action, keyEquivalent: key)
            row.target = self; row.isEnabled = enabled; row.keyEquivalentModifierMask = flags
            if action == #selector(toggle) { row.allowsAutomaticKeyEquivalentLocalization = false }
        }
        if ink != nil { add("End Annotation", #selector(endInk)); return }
        let free = pane == nil, ready = free && !session.busy
        let open = window.isVisible && !session.compact
        let shortcut = session.shortcut
        add(open ? "Collapse" : "Show", #selector(toggle), key: shortcut?.equivalent ?? "", with: shortcut?.flags ?? [])
        add(session.live ? "Turn Off Microphone" : session.connecting ? "Cancel Connection" : "Turn On Microphone", #selector(voice), free)
        if session.busy { add("Stop", #selector(cancel)) }
        menu.addItem(.separator())
        add("Annotate Screen", #selector(annotate), free && (!session.busy || session.phase == .hearing), key: drawKey == nil ? "" : "d", with: .option)
        add("Session History", #selector(recent), ready)
        add("Settings…", #selector(general), ready, key: ",")
        menu.addItem(.separator())
        add("Move to Top", #selector(centerBar))
        add("Hide", #selector(hide), free)
        menu.addItem(withTitle: String(localized: "Quit Kite"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    private func shortcutNotice() {
        guard session.shortcut == nil else { return }
        session.caption = String(localized: "\(Shortcut.saved.label) unavailable")
        session.recovery = .open(.general)
        session.phase = .failed
        session.layout()
    }
    private func register(_ shortcut: Shortcut) -> Bool {
        if hotkey != nil, shortcut == session.shortcut { return true }
        var next: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(shortcut.code), shortcut.carbonFlags,
            EventHotKeyID(signature: 0x4B495445, id: 1), GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &next)
        guard status == noErr, let next else { return false }
        if let hotkey { UnregisterEventHotKey(hotkey) }
        hotkey = next
        session.shortcut = shortcut
        return true
    }
    private func record(_ event: NSEvent) {
        guard !event.isARepeat else { return }
        if Int(event.keyCode) == kVK_Escape { session.recorder = .idle; return }
        guard let shortcut = Shortcut.read(event) else { NSSound.beep(); return }
        guard register(shortcut) else { session.recorder = .rejected; return }
        shortcut.save()
        session.recorder = .idle
    }
    @objc private func keyboardChanged(_ notification: Notification) {
        session.shortcut = session.shortcut.map { Shortcut(code: $0.code, flags: $0.flags) }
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
                else if id == 3 { app.annotate() }
                else if app.watchingInput { app.cancel() }
            }
            return noErr
        }, 1, &type, nil, nil)
        if !register(.saved) { session.shortcut = nil }
        if RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(optionKey),
            EventHotKeyID(signature: 0x4B495445, id: 3), GetApplicationEventTarget(), 0, &drawKey) != noErr { drawKey = nil }
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                               name: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil)
        _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if self.session.recorder == .listening, self.pane?.isKeyWindow == true {
                self.record(event)
                return nil
            }
            guard !self.session.composing(),
                  event.window === self.window || self.ink != nil else { return event }
            if let drawing = self.session.drawing, event.charactersIgnoringModifiers == "z",
               event.modifierFlags.intersection([.command, .control, .shift, .option]) == .command, !drawing.marks.isEmpty {
                drawing.marks.removeLast()
                return nil
            }
            guard event.keyCode == 53 else { return event }
            self.cancel()
            return nil
        }
    }

    // Global input is observed only while there is something to take over.
    private var escaped: ContinuousClock.Instant?
    private var watchingInput: Bool { session.busy || session.connecting || ink != nil || marker != nil }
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
        if AXIsProcessTrusted() { session.stopShortcut = String(localized: "Esc Esc") }
        else {
            let registered = RegisterEventHotKey(UInt32(kVK_Escape), UInt32(optionKey),
                EventHotKeyID(signature: 0x4B495445, id: 2), GetApplicationEventTarget(), 0, &stopKey)
            session.stopShortcut = registered == noErr ? String(localized: "⌥ Esc") : ""
        }
        let flags: NSEvent.EventTypeMask = [.keyDown,.leftMouseDown,.rightMouseDown,.otherMouseDown,.scrollWheel,.mouseMoved]
        takeover = NSEvent.addGlobalMonitorForEvents(matching: flags) { [weak self] event in
            guard let self, self.watchingInput else { return }
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Desktop.stamp else { return }
            if event.type == .scrollWheel, self.marker != nil { self.clear(); self.resize() }
            guard self.session.busy || self.session.connecting || self.ink != nil else { return }
            // One Esc is for the app in front. Two within a second are for Kite.
            if event.type == .keyDown, event.keyCode == 53, !event.isARepeat {
                if let last = self.escaped, last.duration(to: .now) < .seconds(1) { self.escaped = nil; self.cancel(); return }
                self.escaped = .now
            }
            // The pointer is the user's own. Only their work in the same app makes Kite let go for a moment.
            if self.ink == nil, event.type != .scrollWheel || event.momentumPhase.isEmpty { Desktop.meet(event) }
        }
    }

    @objc func annotate() {
        guard pane == nil, ink == nil, !session.busy || session.phase == .hearing,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? window.screen,
              let drawing = Drawing(screen) else { return }
        clear()
        session.drawing = drawing
        let panel = Panel("Kite Ink", screen.visibleFrame)
        panel.level = NSWindow.Level(rawValue: window.level.rawValue - 1)
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = NSHostingView(rootView: Ink(drawing: drawing, toolsAtTop: window.frame.midY < screen.visibleFrame.midY) { [weak self] in self?.endInk() })
        ink = panel
        panel.orderFrontRegardless()
        present()
    }
    @objc func endInk() {
        guard let ink else { return }
        ink.orderOut(nil)
        self.ink = nil
        session.drawing = nil
        status(); watch()
    }
    // Kite's own pointer is a small window, so moving it draws nothing else. It rests beside the target:
    // browsers ignore a click where another window is on top. The glass steps aside for the same reason.
    private lazy var pointer: Panel = {
        let panel = Panel("Kite Hand", CGRect(x: 0, y: 0, width: 40, height: 40))
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.contentView = NSHostingView(rootView: Pointer().frame(width: 40, height: 40, alignment: .topLeading).offset(x: -1, y: -1))
        return panel
    }()
    private func hand(_ point: CGPoint?) {
        guard let point else {
            if pointer.isVisible { pointer.orderOut(nil); avoid = .null; resize() }
            return
        }
        if !pointer.isVisible {
            pointer.setFrameOrigin(CGPoint(x: window.frame.midX, y: window.frame.midY))
            pointer.orderFrontRegardless()
        }
        let top = NSScreen.screens.first?.frame.maxY ?? 0, at = CGPoint(x: point.x, y: top - point.y)
        if window.frame.contains(at) { avoid = CGRect(x: at.x - 40, y: at.y - 40, width: 80, height: 80); resize() }
        NSAnimationContext.runAnimationGroup {
            $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
            pointer.animator().setFrame(CGRect(x: at.x + 1, y: at.y - 41, width: 40, height: 40), display: false)
        }
    }
    func point(_ mark: Guide, on display: CGDirectDisplayID) {
        guard let screen = NSScreen.screens.first(where: { $0.cgDirectDisplayID == display }) else { return }
        let area = screen.frame
        if session.screen.marked != display { clear() }
        if mark.style == .point { guides.removeAll { $0.style == .point } }
        guides.append(mark)
        if guides.count > 6 { guides.removeFirst() }
        let box = guides.reduce(CGRect.null) { $0.union($1.bounds) }
        avoid = CGRect(x:area.minX+box.minX, y:area.maxY-box.maxY, width:box.width,height:box.height).insetBy(dx:-40,dy:-40)
        resize()
        let frame = window.frame
        let obstruction = CGRect(x:frame.minX-area.minX,y:area.maxY-frame.maxY,width:frame.width,height:frame.height)
        let hint = Hint(guides: guides, avoid: window.isVisible ? obstruction : .null)
        if let view = marker?.contentView as? NSHostingView<Hint> {
            view.rootView = hint
        } else {
            let panel = Panel("Kite Marker",area)
            panel.ignoresMouseEvents = true
            panel.level = .popUpMenu
            panel.contentView = NSHostingView(rootView: hint)
            panel.orderFrontRegardless()
            marker = panel
            session.screen.marked = display
            watch()
        }
        hideMarker?.cancel()
        hideMarker = Task {
            try? await session.screen.change(since: .now, after: .seconds(5), within: .seconds(30))
            if !Task.isCancelled, session.phase != .confirm { clear(); resize() }
        }
    }
    func clear() {
        if marker != nil { session.screen.marked = nil; session.syncScreen() }
        hideMarker?.cancel(); marker?.orderOut(nil); marker = nil
        guides = []
        avoid = .null
        watch()
    }
}
