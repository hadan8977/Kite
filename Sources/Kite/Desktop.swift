import AppKit
import IOKit.hidsystem
import KiteCore
import UniformTypeIdentifiers

struct Shot {
    let display: CGDirectDisplayID, bounds: CGRect, image: CGImage, jpeg: Data, app: String, pid: pid_t, page: String, text: String, offers: String
    let marks: String, window: AXUIElement?

    func place(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: bounds.minX + bounds.width * x / 1000, y: bounds.minY + bounds.height * y / 1000)
    }

    var scene: String {
        // Said in the rules and once more beside the picture. With either alone the model slips into pixels, on a canvas or in a plain window.
        let scale = "\nCoordinates are normalized to 0–1000 on each axis, whatever the size of the picture."
        let now = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(weekday: .abbreviated) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)", locale: Locale(identifier: "en_US"), timeZone: .current, calendar: .current))
        guard let p = CGEvent(source: nil)?.location, bounds.contains(p) else { return "Now " + now + ", in front: \(app)\(page)." + scale + offers }
        let x = (p.x - bounds.minX) * 1000 / bounds.width, y = (p.y - bounds.minY) * 1000 / bounds.height
        return "Now " + now + ", in front: \(app)\(page), the user’s pointer at \(Int(x)),\(Int(y))." + scale + offers
    }

    func matches(_ fresh: CGImage, at point: CGPoint) -> Bool {
        guard image.width == fresh.width, image.height == fresh.height else { return false }
        let x = (point.x - bounds.minX) * CGFloat(image.width) / bounds.width
        let y = (point.y - bounds.minY) * CGFloat(image.height) / bounds.height
        let region = CGRect(x: x.rounded()-26, y: y.rounded()-14, width: 52, height: 28)
        func patch(_ frame: CGImage) -> [UInt8]? {
            guard let crop = frame.cropping(to: region),
                  let context = CGContext(data: nil, width: 52, height: 28, bitsPerComponent: 8, bytesPerRow: 208,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = context.data else { return nil }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: 52, height: 28))
            return Array(UnsafeRawBufferPointer(start: data, count: 208*28))
        }
        guard let before = patch(image), let after = patch(fresh) else { return false }
        let difference = zip(before, after).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return difference < 52*28*3*28
    }
}

@MainActor enum Desktop {
    nonisolated static let stamp: Int64 = 0x4B495445
    static var passThrough: (Bool) -> Void = { _ in }
    // Kite's own pointer: where it sets out from on its way to a place, where it is, and that it presses.
    static var aim: (CGPoint) -> CGPoint = { $0 }, showHand: (CGPoint?) -> Void = { _ in }, tap: () -> Void = {}
    // Takes the pointer there, and with it what it carries.
    static func fly(_ to: CGPoint, least: Double = 0, each: (CGPoint) throws -> Void = { _ in }) async throws {
        let way = Flight(aim(to), to, least: least), start = ContinuousClock.now
        var gone = least == 0 && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? way.time : 0
        while true {
            let p = way.at(gone); showHand(p); try each(p)
            guard gone < way.time else { return }
            try await Task.sleep(for: .milliseconds(8), tolerance: .zero)
            gone = start.duration(to: .now) / .seconds(1)
        }
    }
    // What the hands or a mark were last at, for words that name no place.
    static var last: CGPoint?
    // Kite's own field has the keyboard. The app Kite works in still knows where its cursor is.
    static var writing: () -> Bool = { false }

    // The app Kite works in. It is the front one until the user goes to work in another.
    private static var strayed = false, target: NSRunningApplication?
    // When the user last clicked or typed in that app, and when they last moved a hand at all.
    static var touched: ContinuousClock.Instant?
    private static var stirred: ContinuousClock.Instant?
    static let moved = "The user did something themselves, so this step and the rest were not done. Go on from the new screen"
    // The app in front in the last picture. Someone else may have come to the front since, and keys go wherever that is.
    private static var seen: pid_t?
    static func begin(_ shot: Shot?) { seen = shot?.pid; used = [] }
    static func reset() { last = nil; strayed = false; target = nil; seen = nil; touched = nil; doubted = nil; dragged = nil; cutting = false }
    private static func app() -> NSRunningApplication? {
        if !strayed || target?.isTerminated != false { target = NSWorkspace.shared.frontmostApplication; strayed = false }
        return target
    }
    private static var middle: CGPoint? {
        guard let target, let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]],
              let window = windows.first(where: { $0[kCGWindowOwnerPID] as? pid_t == target.processIdentifier && $0[kCGWindowLayer] as? Int == 0 }),
              let box = window[kCGWindowBounds], let frame = CGRect(dictionaryRepresentation: box as! CFDictionary) else { return nil }
        return CGPoint(x: frame.midX, y: frame.midY)
    }
    // The display with the window Kite works in. The user's pointer may be on another by then.
    static var stage: CGDirectDisplayID? {
        guard let middle else { return nil }
        var id = CGDirectDisplayID(), count = UInt32()
        return CGGetDisplaysWithPoint(middle, 1, &id, &count) == .success && count > 0 ? id : nil
    }
    // The user just clicked or typed: in the app Kite works in, or in another.
    static func meet(_ event: NSEvent) {
        stirred = .now
        guard event.type != .mouseMoved else { return }
        let pid = event.type == .keyDown ? NSWorkspace.shared.frontmostApplication?.processIdentifier : event.cgEvent.flatMap { spot($0.location)?.pid }
        if let pid, let target, pid != target.processIdentifier { strayed = true } else { touched = .now }
    }

    private nonisolated static func value(_ element: AXUIElement, _ name: String, checked: Bool = true) -> AnyObject? {
        var found: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &found) == .success || !checked ? found : nil
    }
    private nonisolated static func walk(_ window: AnyObject?, until end: ContinuousClock.Instant, _ visit: (AXUIElement, inout ArraySlice<AXUIElement>) -> String?) -> String? {
        var queue = ArraySlice(window.map { [$0 as! AXUIElement] } ?? [])
        while let element = queue.popFirst(), ContinuousClock.now < end {
            if let result = visit(element, &queue) { return result }
        }
        return nil
    }
    private static func focused(_ attribute: String, anywhere: Bool = false) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let root = !anywhere && (strayed || writing()) ? app().map { AXUIElementCreateApplication($0.processIdentifier) } : nil
        let system = root ?? AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.08)
        guard let field = value(system, kAXFocusedUIElementAttribute) else { return nil }
        return value(field as! AXUIElement, attribute, checked: false) as? String
    }
    static var secure: Bool { [false, true].contains { focused(kAXSubroleAttribute, anywhere: $0) == "AXSecureTextField" } }
    private static var editing: Bool { ["AXTextField", "AXTextArea", "AXComboBox"].contains(focused(kAXRoleAttribute) ?? "") }
    private static var searching: Bool {
        let field = [kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute].compactMap { focused($0) }.joined().lowercased()
        return field.contains("search") || field.contains("搜")
    }
    private static var multiline: Bool { focused(kAXRoleAttribute) == "AXTextArea" }

    static func capture(_ screen: Screen, width: CGFloat, height: CGFloat = .infinity, under cap: Int) async throws -> (display: CGDirectDisplayID, image: CGImage, jpeg: Data) {
        guard !secure else { throw Issue.hint("Enter the password yourself") }
        let (display, image) = try await screen.image(width, height: height)
        let jpeg = await Screen.jpeg(image, under: cap)
        guard !secure else { throw Issue.hint("Enter the password yourself") }
        return (display, image, jpeg)
    }

    static func look(_ screen: Screen, drawing: Drawing? = nil) async throws -> Shot {
        await wake(app())
        guard !secure else { throw Issue.hint("Enter the password yourself") }
        let window = activeWindow()
        let (display, image) = try await screen.image(1920), app = app()
        async let list = Task.detached(priority: .userInitiated) { [pid = app?.processIdentifier ?? 0] in offers(pid, CGDisplayBounds(display)) }.value
        // Clicks are checked against the untouched screen. Only the model sees the ink.
        let (picture, marks) = try drawing?.paint(image) ?? (image, "")
        let jpeg = await Screen.jpeg(picture, under: .max)
        guard !secure else { throw Issue.hint("Enter the password yourself") }
        return Shot(display: display, bounds: CGDisplayBounds(display), image: image, jpeg: jpeg,
                    app: app?.localizedName ?? "", pid: app?.processIdentifier ?? 0, page: page(app?.processIdentifier ?? 0), text: written(app), offers: await list, marks: marks, window: window)
    }
    // Chromium shows what is on a page only to those who ask for it, once for as long as the app runs, and some two seconds later.
    private static var waking = [pid_t: Task<Void, Never>]()
    private static func wake(_ app: NSRunningApplication?) async {
        guard let app else { return }
        let pid = app.processIdentifier, id = app.bundleIdentifier?.lowercased() ?? ""
        if waking[pid] == nil {
            waking[pid] = Task.detached(priority: .userInitiated) {
                let element = AXUIElementCreateApplication(pid)
                // Chrome answers that it does not know the attribute, and then does as it was told.
                if AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue) != .success {
                    guard ["chrom", "edgemac", "brave", "thebrowser", "vivaldi", "opera"].contains(where: id.contains) else { return }
                    AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                }
                let end = ContinuousClock.now + .seconds(4)
                while ContinuousClock.now < end, search(element, until: .now + .milliseconds(100), { $0.role == "AXWebArea" && !$0.children.isEmpty ? "" : nil }) == nil {
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        await waking[pid]?.value
    }
    // The folder, file or address behind the front window. A picture shows its name, not where it is.
    private static func page(_ pid: pid_t) -> String {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let window = value(app, kAXFocusedWindowAttribute).map({ $0 as! AXUIElement }) else { return "" }
        if let text = value(window, kAXDocumentAttribute) as? String, let url = URL(string: text) {
            return " " + (url.isFileURL ? (url.path as NSString).abbreviatingWithTildeInPath : String(text.prefix(160)))
        }
        guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.finder" else { return "" }
        // Finder names only its items, so the folder is where the first one lives. An empty one is next to the last.
        let end = ContinuousClock.now + .milliseconds(300), title = value(window, kAXTitleAttribute) as? String ?? ""
        let found = walk(window, until: end) { element, queue in
            let path = (value(element, "AXURL") as? NSURL)?.filePathURL?.path
            queue += value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            return path.map { ($0 as NSString).deletingLastPathComponent }
        }
        let near = [folder, folder + "/" + title, (folder as NSString).deletingLastPathComponent]
        folder = found ?? near.first { ($0 as NSString).lastPathComponent == title && FileManager.default.fileExists(atPath: $0) } ?? ""
        return folder.isEmpty ? "" : " " + (folder as NSString).abbreviatingWithTildeInPath
    }
    private static var folder = ""
    // What the cursor stands in, word for word. A terminal's is an endless log.
    private static func written(_ app: NSRunningApplication?) -> String {
        !terminal(app) && multiline ? focused(kAXValueAttribute) ?? "" : ""
    }
    // No app says of itself that it is one.
    private static func terminal(_ app: NSRunningApplication?) -> Bool {
        ["term", "warp", "kitty", "ghostty", "alacritty"].contains { app?.bundleIdentifier?.lowercased().contains($0) == true }
    }

    static func open(_ name: String, exactly: Bool = false) async throws -> Bool {
        try Task.checkCancellation()
        let workspace = NSWorkspace.shared, files = FileManager.default
        let path = (name as NSString).expandingTildeInPath
        var directory: ObjCBool = false
        if files.fileExists(atPath: path, isDirectory: &directory) {
            // Folders and documents open. Programs and scripts do not run from a line of text.
            let file = URL(fileURLWithPath: path), kind = UTType(filenameExtension: file.pathExtension)
            guard directory.boolValue || kind?.conforms(to: .content) == true && kind?.conforms(to: .script) == false && !files.isExecutableFile(atPath: path) else { return false }
            if file.pathExtension.lowercased() == "app" { launch(file); return true }
            return workspace.open(file)
        }
        if let url = URL(string: name), let scheme = url.scheme?.lowercased() {
            guard scheme == "x-apple.systempreferences" || (["http","https"].contains(scheme) && url.host?.isEmpty == false)
            else { return false }
            return workspace.open(url)
        }
        if !name.lowercased().hasSuffix(".app"), let url = URL(string: "https://" + name),
           let host = url.host, host.contains("."), !host.hasPrefix("."), url.user == nil {
            return workspace.open(url)
        }
        let clean = Command.clean(name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name)
        if ["浏览器", "browser"].contains(clean), let url = URL(string: "https://"), let app = workspace.urlForApplication(toOpen: url) { launch(app); return true }
        let target = Command.clean(Command.nicknames[clean] ?? clean)
        guard !target.isEmpty else { return false }
        let roots = ["/Applications", "/System/Applications", "~/Applications"].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        let folders = roots.flatMap { [$0, $0.appendingPathComponent("Utilities")] }
        var apps = [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]
        for folder in folders {
            let items = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
            apps += (items ?? []).filter { $0.pathExtension.lowercased() == "app" && $0.hasDirectoryPath }
        }
        var prefix: URL?, partial: URL?
        for app in apps {
            for name in [app.deletingPathExtension().lastPathComponent, files.displayName(atPath: app.path)] {
                let word = Command.clean(name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name)
                if word == target { launch(app); return true }
                if prefix == nil && word.hasPrefix(target) { prefix = app }
                if partial == nil && word.contains(target) { partial = app }
            }
        }
        guard !exactly, let app = prefix ?? partial else { return false }
        launch(app); return true
    }
    // Opened like a document, an app passes for something Kite wants to change, and macOS warns the user.
    private static func launch(_ app: URL) { NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) }

    private nonisolated static let controls: Set = ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXComboBox", "AXTextField",
        "AXTextArea", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXSlider", "AXIncrementor", "AXDisclosureTriangle", "AXDockItem", "AXColorWell"]
    private struct Control { let labels: [String], frame: CGRect, live: Bool, off: Bool, words: Bool, role: String, state: String, text: String, children: [AXUIElement] }
    private nonisolated static func read(_ element: AXUIElement, deep: Bool = false) -> Control? {
        let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute,
                     kAXPositionAttribute, kAXSizeAttribute, kAXRoleAttribute, kAXSubroleAttribute, kAXEnabledAttribute] + (deep ? [kAXChildrenAttribute] : [])
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &values) == .success, let values else { return nil }
        let fields = values as NSArray as [AnyObject]
        var frame = CGRect.zero
        if CFGetTypeID(fields[4]) == AXValueGetTypeID() { AXValueGetValue(fields[4] as! AXValue, .cgPoint, &frame.origin) }
        if CFGetTypeID(fields[5]) == AXValueGetTypeID() { AXValueGetValue(fields[5] as! AXValue, .cgSize, &frame.size) }
        let role = fields[6] as? String ?? "", secret = fields[7] as? String == kAXSecureTextFieldSubrole, ticks = ["AXCheckBox", "AXRadioButton"].contains(role)
        // A label is short. A whole document in a text area names nothing.
        return Control(labels: (secret ? [] : fields.prefix(4)).compactMap { $0 as? String }.filter { !$0.isEmpty && $0.count <= 60 }, frame: frame,
                       live: controls.contains(role), off: fields[8] as? Bool == false,
                       words: ["AXStaticText", "AXTextField", "AXImage", "AXCell", "AXRow", "AXGroup"].contains(role), role: role,
                       state: secret ? "" : ticks ? (fields[2] as? NSNumber)?.boolValue == true ? "✓" : "" : String((fields[2] as? String ?? "").prefix(40)), text: role == "AXStaticText" ? String((fields[2] as? String ?? "").prefix(200)) : "", children: deep ? fields[9] as? [AXUIElement] ?? [] : [])
    }
    private nonisolated static func search(_ app: AXUIElement, until end: ContinuousClock.Instant, _ visit: (Control) -> String?) -> String? {
        AXUIElementSetMessagingTimeout(app, 0.04)
        return walk(value(app, kAXFocusedWindowAttribute, checked: false), until: end) { element, queue in
            AXUIElementSetMessagingTimeout(element, 0.04)
            guard let control = read(element, deep: true) else { return nil }
            queue += control.children
            return visit(control)
        }
    }
    // What the front window says and what can be pressed in it: where it is, what it is called, how it stands. A model picks
    // from a list far better than it measures a picture, reads 程 as 程 and not 陈, and cannot overlook an open menu.
    private nonisolated static func offers(_ pid: pid_t, _ bounds: CGRect) -> String {
        var window: CGRect?, menu = [(CGRect, String)](), page = menu
        _ = search(AXUIElementCreateApplication(pid), until: ContinuousClock.now + .milliseconds(250)) { c in
            let view = window ?? c.frame, middle = CGPoint(x: c.frame.midX, y: c.frame.midY), item = c.role == "AXMenuItem"
            window = view
            // A closed box holds the item it shows as a value. In an open menu the items have titles.
            if item && !c.state.isEmpty { return nil }
            let said = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard c.live || c.role == "AXImage" || !said.isEmpty, c.frame.width > 4, c.frame.height > 4, bounds.contains(middle), item || view.contains(middle),
                  let name = said.isEmpty ? c.labels.first ?? (c.role.hasPrefix("AXText") ? "text field" : nil) : "「" + said + "」" else { return nil }
            // The words on a button are its name, listed already.
            if !said.isEmpty, [menu, page].joined().contains(where: { $0.0.contains(middle) && $0.1.contains(said) }) { return nil }
            let line = "\(Int((middle.x - bounds.minX) * 1000 / bounds.width)) \(Int((middle.y - bounds.minY) * 1000 / bounds.height)) "
                + name + (!said.isEmpty || c.state.isEmpty || c.state == name ? "" : c.state == "✓" ? " ✓" : " = " + c.state) + (c.live && c.off ? " (off)" : "")
            if item { menu.append((c.frame, line)) } else { page.append((c.frame, line)) }
            return nil
        }
        func list(_ rows: [(CGRect, String)]) -> String {
            rows.sorted { ($0.0.midY / 12).rounded() == ($1.0.midY / 12).rounded() ? $0.0.minX < $1.0.minX : $0.0.midY < $1.0.midY }
                .prefix(400).map { $0.1.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n")
        }
        return (menu.isEmpty ? "" : "\nA menu is open:\n" + list(menu)) + (page.isEmpty ? "" : "\nWords and controls in the front window, row by row:\n" + list(page))
    }
    // Models name a control better than they place it. The point stands when it is on that control. Otherwise the nearest
    // one in the front window with exactly that name wins, then a similar name close to the point.
    private static func target(_ a: Action, _ shot: Shot) -> (point: CGPoint, labels: [String], other: String?, sure: Bool, live: Bool) {
        let name = a.verb == .scroll ? "" : a.text
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.04)
        func hit(_ p: CGPoint) -> Control? {
            var element: AXUIElement?
            guard shot.bounds.contains(p), AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &element) == .success else { return nil }
            return element.flatMap { read($0) }
        }
        // At 0 0 there is only a name: something the last click has just brought up, so the nearest to it is meant.
        let blind = a.at[0] == 0 && a.at[1] == 0 && !name.isEmpty
        let origin = blind ? used.last ?? shot.place(500, 500) : shot.place(a.at[0], a.at[1]), own = blind ? nil : hit(origin)
        func named(_ c: Control?) -> Bool { c?.labels.contains { Command.alike($0, name) } ?? false }
        // A drag may be named after what moves or after where it goes.
        guard !name.isEmpty, !named(own), a.verb != .drag || !named(hit(shot.place(a.at[2], a.at[3]))) else { return (origin, own?.labels ?? [], nil, named(own), own?.live ?? false) }
        func middle(_ c: Control, _ list: Bool = false) -> CGPoint? {
            let p = CGPoint(x: c.frame.midX, y: c.frame.midY)
            return (c.live || list && c.words) && c.frame.width > 0 && (blind || c.frame.width <= 240) && c.frame.height <= 160 && shot.bounds.contains(p) ? p : nil
        }
        let app = AXUIElementCreateApplication(shot.pid), end = ContinuousClock.now + .milliseconds(blind ? 700 : 150)
        // Only a list of names can be off by one: there the point lands on a readable neighbour.
        let other = own.flatMap { $0.words && $0.frame.height < 160 ? $0.labels.first { $0.count < 60 && !Command.clean($0).isEmpty } : nil }
        var near: (CGPoint, [String], Bool)?, reach = CGFloat.infinity, elsewhere = false
        _ = search(app, until: end) { c in
            // What a closed box shows is its state, not a choice on offer.
            if c.role == "AXMenuItem" && !c.state.isEmpty { return nil }
            let labels = blind && c.role == "AXPopUpButton" ? c.labels.filter { $0 != c.state } : c.labels
            if other != nil && c.words && c.frame.height < 160 && c.labels.contains(where: { $0.count < 60 && Command.alike($0, name) }) { elsewhere = true }
            if let p = middle(c, blind || other != nil), labels.contains(where: { $0 == name || !Command.clean(name).isEmpty && Command.clean($0) == Command.clean(name) }),
               hypot(p.x - origin.x, p.y - origin.y) < reach, !blind || named(hit(p)) { near = (p, c.labels, c.live); reach = hypot(p.x - origin.x, p.y - origin.y) }
            return nil
        }
        if let near { return (near.0, near.1, nil, true, near.2) }
        if blind { return (origin, [], "", false, false) }
        // "罗小姐 低" means the button 低 in that row, not the box next to it.
        func part(_ c: Control?) -> Bool { c.map { $0.live && $0.labels.contains { !Command.clean($0).isEmpty && Command.clean(name).contains(Command.clean($0)) } } ?? false }
        if part(own) { return (origin, own?.labels ?? [], nil, true, true) }
        for radius in stride(from: 16.0, through: 96, by: 16) {
            for i in 0..<8 {
                let angle = Double(i) * .pi / 4
                if let c = hit(CGPoint(x: origin.x + radius * cos(angle), y: origin.y + radius * sin(angle))), let p = middle(c), named(c) || part(c) { return (p, c.labels, nil, true, c.live) }
            }
        }
        // A file name is meant to the letter. The folder may have changed since the line was written.
        if other != nil, !elsewhere, name.contains(#/\.\w{1,5}$/#) { return (origin, [], "", false, false) }
        // The name is on screen but not here. A wrong file dragged away is worse than one more look.
        return (origin, own?.labels ?? [], elsewhere && a.verb != .drag ? other : nil, false, own?.live ?? false)
    }

    private static let keys: [String: CGKeyCode] = [
        "a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,"q":12,"w":13,"e":14,"r":15,
        "y":16,"t":17,"1":18,"2":19,"3":20,"4":21,"6":22,"5":23,"=":24,"9":25,"7":26,"-":27,"8":28,"0":29,
        "]":30,"o":31,"u":32,"[":33,"i":34,"p":35,"return":36,"enter":36,"l":37,"j":38,"'":39,"k":40,";":41,
        "\\":42,",":43,"/":44,"n":45,"m":46,".":47,"tab":48,"space":49,"`":50,"delete":51,"backspace":51,
        "esc":53,"escape":53,"home":115,"pageup":116,"forwarddelete":117,"end":119,"pagedown":121,
        "left":123,"right":124,"down":125,"up":126,"f1":122,"f2":120,"f3":99,"f4":118,"f5":96,"f6":97,
        "f7":98,"f8":100,"f9":101,"f10":109,"f11":103,"f12":111,"f13":105,"f14":107,"f15":113,
        "f16":106,"f17":64,"f18":79,"f19":80,"f20":90]
    private static let modifiers: [String: CGEventFlags] = [
        "cmd": .maskCommand, "command": .maskCommand, "⌘": .maskCommand, "shift": .maskShift, "⇧": .maskShift,
        "alt": .maskAlternate, "option": .maskAlternate, "opt": .maskAlternate, "⌥": .maskAlternate,
        "ctrl": .maskControl, "control": .maskControl, "⌃": .maskControl, "fn": .maskSecondaryFn]

    static func media(_ key: String) throws -> Bool {
        let keys = ["play": NX_KEYTYPE_PLAY, "next": NX_KEYTYPE_NEXT, "previous": NX_KEYTYPE_PREVIOUS]
        guard let code = keys[key.lowercased()] else { return false }
        guard AXIsProcessTrusted() else { throw Issue.setup("Accessibility access denied") }
        guard !secure else { return false }
        for state in [0xa00, 0xb00] {
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state)),
                                            timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: Int(code) << 16 | state, data2: -1)
            try send(event?.cgEvent)
        }
        return true
    }
    private static func shortcut(_ text: String) -> (key: CGKeyCode, flags: CGEventFlags)? {
        let text = text.split(separator: " ").first.map(String.init) ?? text
        var parts = text.lowercased().components(separatedBy: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let key = parts.popLast(), let code = keys[key] else { return nil }
        let flags = parts.compactMap { modifiers[$0] }
        return flags.count == parts.count ? (code, CGEventFlags(flags)) : nil
    }

    // What ⌘⌫ would take: the names selected in the list that has the keyboard.
    static func selected() -> [String] {
        guard let app = app() else { return [] }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.08)
        guard let list = value(element, kAXFocusedUIElementAttribute).map({ $0 as! AXUIElement }),
              let rows = [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute].lazy.compactMap({ value(list, $0) as? [AXUIElement] }).first(where: { !$0.isEmpty }) else { return [] }
        return rows.prefix(20).compactMap { row in
            walk(row, until: .now + .milliseconds(100)) { item, queue in
                queue += value(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
                return (value(item, "AXURL") as? NSURL)?.filePathURL?.lastPathComponent
                    ?? [kAXValueAttribute, kAXTitleAttribute].lazy.compactMap { value(item, $0) as? String }.first { !$0.isEmpty }
            }
        }
    }
    static func label(_ a: Action, _ shot: Shot?) -> String? {
        if a.verb == .rm { return String(localized: "Delete") }
        // A calculator's 删除 takes back one digit.
        if a.verb.usesMouse, ![.move, .scroll].contains(a.verb), let shot, app()?.bundleIdentifier != "com.apple.calculator" {
            let found = target(a, shot)
            // A button does what it says. Other words may be a chat or a song that is only opened, unless they say nothing else.
            if let label = (found.labels + [a.text]).first(where: { Action.weighty($0) && (found.live || found.labels.isEmpty || Command.clean($0).count < 7 || $0.allSatisfy(\.isASCII) && $0.split(separator: " ").count < 3) }) { return String(label.prefix(24)) }
        }
        let shortcutKey = a.verb == .key ? shortcut(a.text) : nil
        if let (key, flags) = shortcutKey {
            if key == 51, flags.contains(.maskCommand), flags != .maskCommand, app()?.bundleIdentifier == "com.apple.finder" {
                return flags.contains(.maskShift) ? String(localized: "Empty the Trash") : String(localized: "Delete permanently")
            }
            if key == 51 && (flags == .maskCommand || flags == [.maskCommand, .maskShift]) { return String(localized: "Delete") }
            if key == 36 && flags == .maskCommand { return String(localized: "Press ⌘↩ to send") }
            if key == 2 && flags == [.maskCommand, .maskShift], app()?.bundleIdentifier == "com.apple.mail" { return String(localized: "Send email") }
        }
        guard shortcutKey?.key == 36 || a.verb == .type && a.text.contains(where: \.isNewline), let app = app() else { return nil }
        // Return in one line of a web form presses its button.
        if let shot, shot.page.contains("http"), !multiline {
            // The weighty button of the form the cursor is in. A search box has none.
            if !searching,
               let button = search(AXUIElementCreateApplication(shot.pid), until: ContinuousClock.now + .milliseconds(200), { control in
                   control.live ? control.labels.first(where: Action.weighty) : nil
               }) { return String(button.prefix(24)) }
        }

        let names = ["messages","信息","微信","wechat","weixin","qq","telegram","whatsapp","signal","slack","discord",
                     "lark","飞书","feishu","钉钉","dingtalk","企业微信","wecom","teams","microsoft teams","messenger","imessage","ichat"], console = terminal(app)
        let id = app.bundleIdentifier?.lowercased() ?? ""
        let name = app.localizedName ?? ""
        guard console || names.contains(where: { name.lowercased() == $0 || id.hasSuffix("." + $0) }) else { return nil }
        // Return sends from the box a message is written in. In a search field, or on a list, it only picks.
        if a.verb == .key, !console {
            guard ["AXTextField", "AXTextArea"].contains(focused(kAXRoleAttribute) ?? "AXTextArea"), !searching else { return nil }
            let words = (focused(kAXValueAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty { return String(localized: "Send “\(String(words.prefix(200)))” in \(name)") }
        }
        return a.verb == .type ? String(localized: "Send “\(String(a.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)))” in \(name)") : String(localized: "Press Return in \(name)")
    }

    // Events go to one window of one app, so the pointer and the keyboard stay the user's. The window server needs the window
    // and the place inside it, and only its private call reaches browsers.
    private static let server = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let post = dlsym(server, "SLEventPostToPid").map { unsafeBitCast($0, to: (@convention(c) (pid_t, CGEvent) -> Void).self) }
    private static let locate = dlsym(server, "CGEventSetWindowLocation").map { unsafeBitCast($0, to: (@convention(c) (CGEvent, CGPoint) -> Void).self) }
    private struct Spot { let pid: pid_t, window: Int64, frame: CGRect, element: AXUIElement? }
    private static func spot(_ point: CGPoint) -> Spot? {
        // Accessibility knows which app answers at a point. The window list also holds see-through windows over everything.
        var element: AXUIElement?, pid: pid_t = 0
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.08)
        if AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &element) == .success, let element { AXUIElementGetPid(element, &pid) }
        if pid == getpid() { pid = 0; element = nil }
        for window in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, owner != getpid(), pid == 0 ? window[kCGWindowLayer as String] as? Int == 0 : owner == pid,
                  let bounds = window[kCGWindowBounds as String], let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary), frame.contains(point),
                  let number = window[kCGWindowNumber as String] as? Int64 else { continue }
            return Spot(pid: owner, window: number, frame: frame, element: element)
        }
        return nil
    }
    private static func send(_ event: CGEvent?, _ spot: Spot? = nil) throws {
        // A button that went down always comes up.
        if event?.type != .leftMouseUp && event?.type != .rightMouseUp { try Task.checkCancellation() }
        guard let event else { throw Issue.hint("Couldn’t send the action") }
        event.setIntegerValueField(.eventSourceUserData, value: stamp)
        guard let spot else { event.post(tap: .cghidEventTap); return }
        guard let post, let locate else { throw Issue.hint("Couldn’t send the action") }
        for (field, value) in [(40, Int64(spot.pid)), (51, spot.window), (58, Int64(turn)), (91, spot.window), (92, spot.window)] {
            CGEventField(rawValue: UInt32(field)).map { event.setIntegerValueField($0, value: value) }
        }
        locate(event, CGPoint(x: event.location.x - spot.frame.minX, y: event.location.y - spot.frame.minY))
        post(spot.pid, event)
    }
    private static var turn = 0
    private static func names(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        return AXUIElementCopyAttributeNames(element, &names) == .success ? names as? [String] ?? [] : []
    }
    private static func web(_ names: [String]) -> Bool { names.isEmpty || names.contains { $0.hasPrefix("AXDOM") } }
    // Menus, the Dock and the system's own panels answer to a press, not to a delivered click. So do plain buttons.
    private static func press(_ element: AXUIElement?) -> Bool {
        guard let element, !web(names(element)),
              ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXMenuBarItem", "AXDockItem"].contains(value(element, kAXRoleAttribute) as? String ?? "") else { return false }
        AXUIElementSetMessagingTimeout(element, 0.4)
        // A press that opens a menu or a dialog answers only once that is closed.
        return [.success, .cannotComplete].contains(AXUIElementPerformAction(element, kAXPressAction as CFString))
    }
    // What only the real pointer or the front app can do waits until the user's hands rest. Then everything goes back where it was.
    private(set) static var borrowing = false
    private static let occupied = "The user was busy, write it again"
    private static func borrow(giveBack: Bool = true, within limit: Duration = .seconds(3600), _ body: () async throws -> String?) async throws -> String? {
        let since = ContinuousClock.now
        while stirred.map({ $0.duration(to: .now) < .milliseconds(700) }) == true || NSEvent.pressedMouseButtons != 0 { try await Task.sleep(for: .milliseconds(100)) }
        // By then the picture it was meant for is an old one.
        if since.duration(to: .now) > limit { return occupied }
        let pointer = CGEvent(source: nil)?.location, front = NSWorkspace.shared.frontmostApplication, away = strayed && giveBack
        if away && !gate.shut() { return occupied }
        borrowing = true; passThrough(true)
        var result = Result<String?, Error>.success(occupied)
        if away { raise(target); await arrival(target) }
        if touched != nil { result = .success(moved) }
        else if !away || NSWorkspace.shared.frontmostApplication == target {
            do { result = .success(try await body()); if away { try await Task.sleep(for: .milliseconds(80)) } } catch { result = .failure(error) }
        }
        passThrough(false)
        if let pointer, CGEvent(source: nil)?.location != pointer { CGWarpMouseCursorPosition(pointer); CGAssociateMouseAndMouseCursorPosition(1) }
        if away { raise(front); await arrival(front); gate.open() }
        borrowing = false
        return try result.get()
    }
    // In front is not enough: until a field in there listens, the first key is lost.
    private static func arrival(_ app: NSRunningApplication?) async {
        for turn in 0..<30 where NSWorkspace.shared.frontmostApplication != app || turn < 15 && !listens(app) { await Task { try? await Task.sleep(for: .milliseconds(20)) }.value }
    }
    private static func listens(_ app: NSRunningApplication?) -> Bool {
        var pid: pid_t = 0
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.08)
        guard let field = value(system, kAXFocusedUIElementAttribute) else { return false }
        AXUIElementGetPid(field as! AXUIElement, &pid)
        return pid == app?.processIdentifier
    }
    // Keys the user presses while Kite has the front, or a menu of Kite's takes them all, are kept and reach the user's app right after. Esc still stops.
    // The gate stays once it is there, since a key passing while it is taken down is lost, and has its own thread, so that no key waits for Kite.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var kept = [CGEvent](), holds = 0, tap: CFMachPort?
        private(set) var owner: NSRunningApplication?
        func shut(for app: NSRunningApplication? = nil) -> Bool {
            lock.lock(); defer { lock.unlock() }
            if tap == nil {
                let keys: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
                tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: keys.reduce(0) { $0 | 1 << $1.rawValue },
                                        callback: { _, type, event, gate in Unmanaged<Gate>.fromOpaque(gate!).takeUnretainedValue().pass(type, event) }, userInfo: Unmanaged.passUnretained(self).toOpaque())
                guard let tap else { return false }
                nonisolated(unsafe) let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
                Thread.detachNewThread { CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes); CFRunLoopRun() }
            }
            if holds == 0 { owner = app ?? NSWorkspace.shared.frontmostApplication }
            holds += 1
            return true
        }
        // The last one to let go hands everything over, to the app the keys were meant for.
        func open() {
            lock.lock(); defer { lock.unlock() }
            holds -= 1
            guard holds == 0 else { return }
            if let owner { kept.forEach { $0.postToPid(owner.processIdentifier) } }
            kept = []
        }
        private func pass(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
            lock.lock(); defer { lock.unlock() }
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return nil }
            guard holds > 0, event.getIntegerValueField(.eventSourceUserData) != Desktop.stamp, event.getIntegerValueField(.keyboardEventKeycode) != 53,
                  let copy = event.copy() else { return Unmanaged.passUnretained(event) }
            if owner?.processIdentifier == getpid() {
                // Text and its editing are for the field. Shortcuts are for the Mac, and one that changes the app takes the user with it.
                let code = event.getIntegerValueField(.keyboardEventKeycode), chord = event.flags.intersection([.maskCommand, .maskControl])
                let jump = [48, 49].contains(code) && !event.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate])
                if type == .flagsChanged || jump || !chord.isEmpty && ![0, 6, 7, 8, 9].contains(code) {
                    if jump, event.flags.contains(.maskCommand), type == .keyDown { DispatchQueue.main.async { Desktop.left() } }
                    return Unmanaged.passUnretained(event)
                }
                if type == .keyDown { DispatchQueue.main.async { Desktop.caught() } }
            }
            copy.setIntegerValueField(.eventSourceUserData, value: Desktop.stamp)
            kept.append(copy)
            DispatchQueue.main.async { Desktop.stirred = .now }
            return nil
        }
    }
    private static let gate = Gate()
    // While Kite's field has lent the keyboard to the app it works in, what the user types is kept for the field.
    static var caught: () -> Void = {}, left: () -> Void = {}
    static func hold() -> Bool { gate.shut(for: .current) }
    static func letGo() { gate.open() }
    // A menu takes every key on the Mac for as long as it is open, whichever app it belongs to.
    private static func menuOpen(_ pid: pid_t, _ kind: CGWindowLevelKey = .popUpMenuWindow) -> Bool {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).contains {
            $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(kind))
        }
    }
    private static func releaseOnceClosed(_ pid: pid_t) {
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            while menuOpen(pid) { try? await Task.sleep(for: .milliseconds(50)) }
            await arrival(gate.owner); gate.open()
        }
    }
    private static func raise(_ app: NSRunningApplication?) {
        app.map { _ = AXUIElementSetAttributeValue(AXUIElementCreateApplication($0.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue) }
    }

    private static func press(_ code: CGKeyCode, _ flags: CGEventFlags = [], _ units: [UInt16] = []) throws {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            event?.flags = flags
            if !units.isEmpty { event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units) }
            try send(event)
        }
    }

    private static func mouse(_ kind: CGEventType, _ point: CGPoint, _ spot: Spot?, _ count: Int64 = 0, _ flags: CGEventFlags = []) throws {
        let right = kind == .rightMouseDown || kind == .rightMouseUp
        let event = CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point, mouseButton: right ? .right : .left)
        event?.setIntegerValueField(.mouseEventClickState, value: count)
        event?.flags = flags
        try send(event, spot)
    }

    private static var doubted: Action?, cutting = false, used = [CGPoint]()
    static func reversible(_ a: Action, _ shot: Shot?) -> Bool {
        if a.verb == .type { return editing && !a.text.contains { $0.isNewline || $0.isNumber } }
        guard a.verb == .click, let shot, label(a, shot) == nil,
              let element = spot(target(a, shot).point)?.element else { return false }
        return ["AXTextField", "AXTextArea", "AXComboBox", "AXPopUpButton"].contains(value(element, kAXRoleAttribute) as? String ?? "")
    }
    static func perform(_ a: Action, _ shot: Shot?, _ screen: Screen) async throws -> String? {
        try Task.checkCancellation()
        // What Kite opens may bring another app forward, and that one is meant: by name, with two clicks, a menu, or ⌘ with tab, space, H, Q, O or ↓.
        defer {
            if [.open, .double, .right, .drag].contains(a.verb) { seen = nil }
            if a.verb == .key, let (key, flags) = shortcut(a.text), flags.contains(.maskCommand), [48, 49, 4, 12, 31, 125].contains(key) { seen = nil }
        }
        if a.verb == .open {
            last = nil
            // The user asked for it, so it comes to the front, but not between two keystrokes.
            let work = { strayed = false; return try await open(a.text) ? nil : "Not found: \(a.text)" }
            return strayed ? try await borrow(giveBack: false, work) : try await work()
        }
        if a.verb == .save { return await Files.desk.save(a.text) }
        if a.verb == .mv { return await Files.desk.move(a.text) }
        if a.verb == .rm { return await Files.desk.trash(a.text) }
        if a.verb == .key, try media(a.text) { return nil }
        guard AXIsProcessTrusted() else { throw Issue.setup("Accessibility access denied") }
        if !a.verb.usesMouse, let seen, let now = app(), now.processIdentifier != seen { return "\(now.localizedName ?? "Another app") has come to the front, so nothing was typed. Look again" }
        // Shortcuts and browsers listen to the keyboard only in front.
        if a.verb.usesMouse { return try await pointer(a, shot, screen) }
        return strayed ? try await borrow { try await keyboard(a) } : try await keyboard(a)
    }
    static func sameWindow(_ shot: Shot) -> Bool { shot.window == nil || shot.window == activeWindow() }
    private static func activeWindow() -> AXUIElement? {
        guard let app = app(), let element = value(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute) else { return nil }
        return (element as! AXUIElement)
    }
    private static func keyboard(_ a: Action) async throws -> String? {
        try Task.checkCancellation()
        guard !secure else { return "Passwords are for the user to type" }
        switch a.verb {
        case .key:
            guard var (code, flags) = shortcut(a.text) else { return "No such key" }
            // Finder has no cut. Its move is a copy, then a paste with option held.
            if flags == .maskCommand, app()?.bundleIdentifier == "com.apple.finder", !editing {
                if code == 7 { code = 8; cutting = true }
                else if code == 9 && cutting { flags = [.maskCommand, .maskAlternate]; cutting = false }
                else if code == 8 { cutting = false }
            }
            try press(code, flags)
        case .type:
            // In Finder, letters typed outside a field only jump around the list.
            if app()?.bundleIdentifier == "com.apple.finder" {
                let end = ContinuousClock.now + .milliseconds(900)
                while !editing && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(60)) }
                guard editing else { return "Nothing is being renamed or typed into. Select it, then press return" }
                // A rename starts with only the stem selected. A full name replaces all of it.
                let suffix = (a.text.trimmingCharacters(in: .newlines) as NSString).pathExtension
                if !suffix.isEmpty, suffix == focused(kAXValueAttribute).map({ ($0 as NSString).pathExtension }) { try press(0, .maskCommand) }
            }
            // One line takes no line breaks: each would press Return.
            if a.text.trimmingCharacters(in: .newlines).contains(where: \.isNewline), focused(kAXRoleAttribute) == "AXTextField" { return "The cursor is in a one-line field. Click into the body first" }
            let window = activeWindow()
            var sent = 0
            func write(_ units: [UInt16]) async throws -> Bool {
                if sent > 0 { await Task.yield() }
                try Task.checkCancellation()
                guard touched == nil, window == activeWindow(), !secure else { return false }
                if units.isEmpty { try press(36) } else { try press(0, [], units) }
                sent += max(1, units.count)
                return true
            }
            func interrupted() -> String { "Typing stopped after \(sent) UTF-16 units. Check what is already there." }
            var units = [UInt16]()
            for scalar in a.text.replacing("\r\n", with: "\n").unicodeScalars {
                let encoded = String(scalar).utf16, newline = CharacterSet.newlines.contains(scalar)
                if !units.isEmpty && (newline || units.count + encoded.count > 20) {
                    if try await !write(units) { return interrupted() }
                    units.removeAll(keepingCapacity: true)
                }
                if newline { if try await !write([]) { return interrupted() } }
                else { units.append(contentsOf: encoded) }
            }
            if !units.isEmpty, try await !write(units) { return interrupted() }
        default: break
        }
        return nil
    }
    private static func pointer(_ a: Action, _ shot: Shot?, _ screen: Screen) async throws -> String? {
        guard let shot else { return "The screen cannot be seen" }
        var (point, _, other, sure, _) = target(a, shot)
        for _ in 0..<4 where other == "" { try await Task.sleep(for: .milliseconds(120)); (point, _, other, sure, _) = target(a, shot) }
        if other == "" { return "No “\(a.text)” there" }
        if let other, a != doubted { doubted = a; return "That is “\(other)”. If you mean it, write it again" }
        doubted = nil
        let place = point
        // The pointer is on its way while the place is looked at once more.
        async let landed: Void = fly(place)
        let (id, fresh) = try await screen.image(CGFloat(shot.image.width))
        // What this burst has touched looks different because of it.
        guard id == shot.display, CGDisplayBounds(id) == shot.bounds,
              sure || used.contains(where: { hypot($0.x - point.x, $0.y - point.y) < 24 }) || shot.matches(fresh, at: point)
        else { return "That place has changed" }
        used.append(point); turn += 1
        let before = spot(point)
        try await landed
        try Task.checkCancellation()
        last = a.verb == .scroll ? nil : point
        guard touched == nil else { return moved }
        guard let spot = spot(point), spot.window == before?.window else { return "That place has changed" }
        // What came under the pointer on the way was not what was agreed to.
        if let now = spot.element, let then = before?.element, !CFEqual(now, then), read(now)?.labels.contains(where: Action.weighty) == true { return "That place has changed" }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if strayed, spot.pid == front { return "The user is working in that window" }
        let menu = menuOpen(spot.pid), opens = !menu && spot.element.flatMap { read($0) }?.role == "AXPopUpButton", shared = strayed && ![.scroll, .drag].contains(a.verb)
        if shared && !gate.shut() { return occupied }
        defer { if shared { releaseOnceClosed(spot.pid) } }
        screen.expect(point)
        let reason = try await deliver(a, spot, point, shot)
        // The keys that follow are for the app that was clicked. The Dock and the menu bar hand over to another.
        if [.click, .pick, .triple].contains(a.verb) { seen = NSRunningApplication(processIdentifier: spot.pid)?.activationPolicy == .regular ? spot.pid : nil }
        // Until a menu has gone it swallows the next click, and until it is there it has nothing to choose.
        for _ in 0..<12 where menu && menuOpen(spot.pid) || opens && !menuOpen(spot.pid) { try await Task.sleep(for: .milliseconds(50)) }
        return reason
    }
    private static func deliver(_ a: Action, _ spot: Spot, _ point: CGPoint, _ shot: Shot) async throws -> String? {
        if a.verb != .scroll && a.verb != .move { tap() }
        if a.verb == .click, press(spot.element) { return nil }
        // Written once more, a drag did nothing the first time: a few apps look where the real pointer is.
        let again = a.verb == .drag && a == dragged
        if a.verb == .drag { dragged = again ? nil : a }
        if post != nil, locate != nil, !again {
            if spot.pid != app()?.processIdentifier, let other = NSRunningApplication(processIdentifier: spot.pid), other.activationPolicy == .regular {
                if strayed { target = other } else { raise(other); try await Task.sleep(for: .milliseconds(80)) }
            }
            do { try await act(a, point, shot, spot); return nil } catch is Lifted {
                // What was lifted slides back first. Two at once leave a picture of it on the screen.
                for _ in 0..<40 where menuOpen(spot.pid, .draggingWindow) { try await Task.sleep(for: .milliseconds(50)) }
            }
        }
        return try await borrow(within: .seconds(3)) {
            guard Self.spot(point)?.pid == spot.pid else { return "That place has changed" }
            try await act(a, point, shot, nil); return nil
        }
    }
    // Files, links and some cards are carried by the system itself. It follows only the real pointer, so the drag starts over with that.
    private struct Lifted: Error {}
    private static var dragged: Action?
    // Windows are moved by the system too, but can be told where to be. The buttons stand in the middle of the bar one takes them by.
    private static func bar(_ spot: Spot, _ point: CGPoint) -> AXUIElement? {
        guard spot.frame.insetBy(dx: 5, dy: 5).contains(point), let element = spot.element, !web(names(element)), let role = value(element, kAXRoleAttribute) as? String, ["AXWindow", "AXToolbar", "AXStaticText", "AXGroup"].contains(role),
              let window = role == "AXWindow" ? element : value(element, kAXWindowAttribute).map({ $0 as! AXUIElement }),
              let close = value(window, kAXCloseButtonAttribute).flatMap({ read($0 as! AXUIElement) })?.frame, close.height > 0,
              point.y < 2 * close.midY - spot.frame.minY else { return nil }
        return window
    }
    static func scroll(_ text: String) async throws -> Bool {
        guard AXIsProcessTrusted() else { throw Issue.setup("Accessibility access denied") }
        guard !strayed, touched == nil, !secure, let pid = app()?.processIdentifier,
              let point = middle, let spot = spot(point), spot.pid == pid else { return false }
        turn += 1
        try await wheel(text, point, spot.frame, spot)
        return true
    }
    private static func wheel(_ text: String, _ point: CGPoint, _ bounds: CGRect, _ spot: Spot?) async throws {
        let parts = text.lowercased().split(whereSeparator: \.isWhitespace)
        let direction = parts.first ?? "down"
        let horizontal = direction == "left" || direction == "right"
        let screens = min(50, max(0.1, Double(parts.dropFirst().first ?? "") ?? 1))
        let distance = horizontal ? bounds.width : bounds.height
        let step = Int32(distance * 0.85 / 12) * (direction == "up" || direction == "left" ? 1 : -1)
        for _ in 0..<Int((screens * 12).rounded()) where touched == nil {
            let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                wheel1: horizontal ? 0 : step, wheel2: horizontal ? step : 0, wheel3: 0)
            wheel?.location = point
            try send(wheel, spot)
            try await Task.sleep(for: .milliseconds(9))
        }
    }
    private static func act(_ a: Action, _ point: CGPoint, _ shot: Shot, _ spot: Spot?) async throws {
        try mouse(.mouseMoved, point, spot)
        try await Task.sleep(for: .milliseconds(15))
        switch a.verb {
        case .move: try await Task.sleep(for: .milliseconds(200))
        case .scroll:
            try await wheel(a.text, point, shot.bounds, spot)
        case .drag:
            let end = shot.place(a.at[2], a.at[3])
            try await fly(point)
            if let spot, let window = bar(spot, point) {
                try await fly(end, least: 0.25) {
                    var corner = CGPoint(x: spot.frame.minX + $0.x - point.x, y: spot.frame.minY + $0.y - point.y)
                    AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &corner)!)
                }
                break
            }
            let thing = spot?.element.flatMap { read($0) }
            func level() -> NSNumber? { ["AXSlider", "AXValueIndicator"].contains(thing?.role) ? spot?.element.flatMap { value($0, kAXValueAttribute) as? NSNumber } : nil }
            // Sure to need the real pointer: icons and files, and a page of Safari's that is not in front.
            if let spot, let element = spot.element, (value(element, "AXURL") as? NSURL)?.isFileURL == true
                || strayed && web(names(element)) && !names(element).contains("ChromeAXNodeId") { throw Lifted() }
            let board = NSPasteboard(name: .drag), count = board.changeCount
            var at = point
            func carry(_ p: CGPoint) throws {
                // With a button down it is the user who drags something.
                if spot != nil, board.changeCount != count, NSEvent.pressedMouseButtons == 0 { throw Lifted() }
                at = p; try mouse(.leftMouseDragged, p, spot, 1)
            }
            try mouse(.leftMouseDown, point, spot, 1)
            defer { try? mouse(.leftMouseUp, at, spot, 1) }
            // Lists tell a drag from a click by the pause, and a folder needs a moment to open its arms.
            try await Task.sleep(for: .milliseconds(120))
            let before = level(), far = hypot(end.x - point.x, end.y - point.y)
            if spot != nil, far > 6 {
                // The system drops what it carries as soon as it finds the real button up, so a first small step shows it while that does no harm.
                try carry(CGPoint(x: point.x + (end.x - point.x) * 6 / far, y: point.y + (end.y - point.y) * 6 / far))
                try await Task.sleep(for: .milliseconds(150))
            }
            try await fly(end, least: 0.25, each: carry)
            try await Task.sleep(for: .milliseconds(180))
            try carry(end)
            try await Task.sleep(for: .milliseconds(60))
            // Some sliders follow only the real button.
            if let before, before == level() { throw Lifted() }
        default:
            for index in 1...(a.verb == .triple ? 3 : a.verb == .double ? 2 : 1) {
                let flags: CGEventFlags = a.verb == .pick ? .maskCommand : []
                try mouse(a.verb == .right ? .rightMouseDown : .leftMouseDown, point, spot, Int64(index), flags)
                try? await Task.sleep(for: .milliseconds(12))
                try mouse(a.verb == .right ? .rightMouseUp : .leftMouseUp, point, spot, Int64(index), flags)
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
