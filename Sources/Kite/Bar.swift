import SwiftUI
import AppKit

extension Font {
    static let lead = Font.system(size: 17, weight: .semibold)
    static let entry = Font.system(size: 15)
    static let label = Font.system(size: 13, weight: .medium)
}

struct Chrome: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View {
        let plate = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if previewing {
            // Glass is composited by the window server, so offscreen samples paint a stand-in.
            content.background(Color(nsColor: .windowBackgroundColor).opacity(0.72), in: plate)
                .overlay(plate.strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
        } else {
            content.glassEffect(.regular, in: plate)
        }
    }
}

struct TapStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .medium))
            .frame(minWidth: 28, minHeight: 28)
            .background(.primary.opacity(configuration.isPressed ? 0.14 : over ? 0.08 : 0), in: Capsule())
            .contentShape(Capsule())
            .onHover { over = $0 }
            .scaleEffect(!reduced && configuration.isPressed ? 0.9 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.1), value: over)
            .animation(reduced ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

struct PillStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    var solid = false
    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        configuration.label.font(.label)
            .foregroundStyle(solid == dark ? Color(white: 0.07) : .white)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(solid ? (dark ? Color.white : Color(white: 0.07)) : .primary.opacity(0.08), in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

@MainActor private var app: App? { NSApp.delegate as? App }

// Drags the panel from anywhere on its glass. The wings also take a click.
struct Grip: NSViewRepresentable {
    var tip: String?
    var action: (() -> Void)?
    final class Surface: NSView {
        var action: (() -> Void)?
        private var down = NSPoint.zero, origin = NSPoint.zero, dragged = false
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            down = NSEvent.mouseLocation; dragged = false
        }
        override func mouseDragged(with event: NSEvent) {
            let p = NSEvent.mouseLocation
            if !dragged {
                guard hypot(p.x - down.x, p.y - down.y) > 3 else { return }
                dragged = true; app?.dragging = true
                down = p; origin = window?.frame.origin ?? .zero
            }
            window?.setFrameOrigin(NSPoint(x: origin.x + p.x - down.x, y: origin.y + p.y - down.y))
        }
        override func mouseUp(with event: NSEvent) {
            if dragged { app?.savePosition() } else { action?() }
        }
        override func rightMouseDown(with event: NSEvent) {
            if let app { NSMenu.popUpContextMenu(app.menu, with: event, for: self) }
        }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.action = action; view.toolTip = tip }
}

// An open microphone is a lit disc that swells with the voice. Closed, it is only an outline.
private struct Mic: View {
    @ObservedObject var meter: Meter
    let live: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        Image(systemName: live ? "mic.fill" : "mic").font(.system(size: live ? 13 : 14, weight: live ? .semibold : .medium))
            .foregroundStyle(live ? Color.white : .primary)
            .frame(width: 26, height: 26)
            .background {
                if live {
                    Circle().fill(Guide.ink.opacity(0.28)).scaleEffect(reduced ? 1 : 1 + 0.36 * meter.level)
                    Circle().fill(Guide.ink)
                }
            }
            .animation(reduced ? nil : .easeOut(duration: 0.12), value: meter.level)
    }
}

// The logo is the status: wings open with the voice, beat while working, fold on failure. When Kite talks they lift with its words.
private struct Wings: View {
    @ObservedObject var meter: Meter
    @ObservedObject var voice: Meter
    let phase: Session.Phase
    let beat: Double?
    let tile: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let pose: Double = switch phase {
        case .confirm: 8
        case .failed: -11
        default: reduced ? 0 : 15 * meter.level
        }
        // Glass washes out a shape in the label color, though not the words beside it.
        TimelineView(.animation(minimumInterval: 1/30, paused: beat == nil || reduced)) { clock in
            let time = clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000)
            KiteMark(flap: beat.map { reduced ? 6 : 1 + (9 - 5 * voice.level) * sin(time * $0) + 12 * voice.level } ?? pose).fill(!tile && scheme == .dark ? .white : Color(white: 0.07))
        }
        .animation(reduced ? nil : .easeOut(duration: 0.12), value: pose)
        .animation(reduced ? nil : .easeOut(duration: 0.12), value: voice.level)
        .animation(reduced ? nil : .spring(duration: 0.3), value: beat == nil)
    }
}

// MARK: - Layout

@MainActor private enum Ruler {
    private static var memo: [Font: [String: CGSize]] = [:]
    static func size(_ text: String, font: Font = .entry, width: CGFloat? = nil, leading: CGFloat = 4) -> CGSize {
        let key = "\(width ?? 0) \(leading) \(text)"
        if let known = memo[font]?[key] { return known }
        let view = Text(text).font(font).lineSpacing(leading)
            .fixedSize(horizontal: width == nil, vertical: true).frame(width: width)
        let box = NSHostingView(rootView: view).fittingSize
        let size = CGSize(width: ceil(box.width), height: ceil(box.height) + 2)
        if memo[font, default: [:]].count > 60 { memo[font] = [:] }
        memo[font, default: [:]][key] = size
        return size
    }
}

extension Session {
    enum Key: Hashable { case act(Remedy), copy, send, stop, close, pen, mic }
    struct Pose: Equatable { let size: CGSize, keys: [Key], winged: Bool, phase: Phase, lean: CGFloat }
    nonisolated static let dot: CGFloat = 36, row: CGFloat = 44, wide: CGFloat = 340, page: CGFloat = 380
    // Wings, titles and body text share one left edge.
    static let edge: CGFloat = 18, wing: CGFloat = 20

    var status: String {
        if !notice.isEmpty && !working && !asking { return notice }
        switch phase {
        case .idle: return connecting ? String(localized: "Connecting") : live ? String(localized: "Listening") : String(localized: "Idle")
        case .hearing: return String(localized: "Listening")
        case .thinking, .acting: return doing
        case .confirm: return pending
        case .reading: return String(localized: "Responding")
        case .failed: return caption
        }
    }
    var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var resting: Bool { compact && phase == .idle && !live && !connecting && caption.isEmpty && notice.isEmpty }
    // The wings leave the field to the words, and come back when they have something to say.
    var winged: Bool { compact || phase != .idle || live || connecting }
    // What the hands are at. Talking goes on beside it: the disc is the user's voice, the wings are Kite,
    // the first line is the work, and the words below are what is being said.
    var stance: Phase { prior ?? phase }
    var working: Bool { stance == .thinking || stance == .acting }
    var asking: Bool { stance == .confirm }
    // The hands hold still while the user talks, and so do the wings.
    var beat: Double? { phase == .hearing ? nil : working ? 6 : phase == .reading ? 9 : connecting ? 4 : nil }
    var lineFont: Font { asking ? .lead : .entry }
    var keys: [Key] {
        var keys: [Key] = []
        if phase == .failed {
            if let recovery, recovery != .edit || compact && hasDraft { keys.append(.act(recovery)) }
        } else if !asking && phase != .hearing && !caption.isEmpty { keys.append(.copy) }
        if !compact && hasDraft { keys.append(.send) }
        if busy && !asking { keys.append(.stop) }
        if compact && !busy && !caption.isEmpty { keys.append(.close) }
        if !compact && phase == .idle && !connecting && draft.isEmpty && caption.isEmpty && notice.isEmpty && drawing == nil { keys.append(.pen) }
        if live || connecting || (!compact && !hasDraft) { keys.append(.mic) }
        return keys
    }

    // Include the gaps on both sides of the text and the spacer before the keys.
    var controls: CGFloat {
        let buttons = keys
        let sides = Self.edge + (winged ? Self.wing + 8 + 2 : 0) + 2 + (buttons.isEmpty ? Self.edge : 10)
        return buttons.reduce(sides) { width, key in
            if case .act(let remedy) = key { return width + max(28, Ruler.size(remedy.title, font: .label).width + 16) + 2 }
            return width + 30
        }
    }
    // What is asked for stands out. The particulars follow it.
    private var question: (act: String, rest: String) {
        guard let first = pending.prefixMatch(of: #/.+?(?:[。！？!?][”’」』）)"]*|\.(?=\s)|(?=\n))\s*/#), first.range.upperBound < pending.endIndex else { return (pending, "") }
        return (first.output.trimmingCharacters(in: .whitespacesAndNewlines), String(pending[first.range.upperBound...]))
    }
    var words: (line: String, prose: String) {
        let occupied = controls, hearing = phase == .hearing, free = compact || draft.isEmpty
        func fits(_ text: String, in width: CGFloat = Session.wide) -> Bool {
            !text.contains(where: \.isNewline) && Ruler.size(text, font: lineFont).width <= width - occupied
        }
        // A few lines stand beside the wings. More of them go below, at full width.
        func stands(_ text: String, _ lines: Int = 3) -> Bool {
            compact && !text.isEmpty && Ruler.size(text, font: lineFont, width: Self.page - occupied).height
                <= Ruler.size("国" + String(repeating: "\n国", count: lines - 1), font: lineFont).height
        }
        func alone(_ text: String) -> (line: String, prose: String) {
            free && (compact || hearing) && fits(text) || stands(text) ? (text, "") : ("", text)
        }
        // The last words stay until new ones take their place.
        let heard = hearing && !transcript.isEmpty, said = heard ? transcript : caption
        if asking {
            let (act, rest) = question
            if compact && fits(act) || stands(act, 2) { return (act, heard ? transcript : rest) }
            return ("", heard ? transcript : pending)
        }
        if working && !task.isEmpty {
            if free && fits(task, in: said.isEmpty ? Self.wide : Self.page) || stands(task) { return (task, said) }
            return ("", said.isEmpty ? task : heard ? said : task + "\n" + said)
        }
        if working || hearing { return alone(said) }
        if !notice.isEmpty {
            let answer = caption == notice ? "" : caption
            return free && fits(notice, in: answer.isEmpty ? Self.wide : Self.page) || stands(notice) ? (notice, answer) : ("", notice)
        }
        if !compact { return ("", caption) }
        let short = alone(caption)
        if phase == .failed || short.prose.isEmpty { return short }
        let request = transcript.isEmpty ? history.first { $0.result == caption }?.request ?? "" : transcript
        return (request != caption && fits(request, in: Self.page) ? request : "", caption)
    }
    // A draft too long for one line goes on below it.
    private func entry(_ width: CGFloat) -> CGFloat {
        compact || draft.isEmpty ? Self.row : max(Self.row, min(170, Ruler.size(draft, width: width - controls, leading: 0).height) + 22)
    }
    func wraps(_ line: String) -> Bool {
        compact && (line.contains(where: \.isNewline) || Ruler.size(line, font: lineFont).width > Self.wide - controls)
    }
    private func lineHeight(_ line: String) -> CGFloat { Ruler.size(line.replacing("\n", with: " "), font: lineFont).height }
    // Puts the first line level with the wings.
    func drop(_ line: String) -> CGFloat { (Self.row - lineHeight(line) + 2) / 2 }
    func rowHeight(_ line: String) -> CGFloat {
        wraps(line) ? Self.row + Ruler.size(line, font: lineFont, width: Self.page - controls).height - lineHeight(line) : Self.row
    }
    func proseHeight(_ text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let screen = app?.window?.screen ?? NSScreen.main
        let limit = min(420, floor((screen?.visibleFrame.height ?? 700) * 0.6))
        return min(limit, Ruler.size(text, width: Self.page - Self.edge * 2).height)
    }
    var size: CGSize {
        if resting { return CGSize(width: Self.dot, height: Self.dot) }
        let (line, prose) = words
        let height = proseHeight(prose)
        var width = Self.wide
        if height > 0 || wraps(line) || !compact && entry(width) > Self.row { width = Self.page }
        else if compact && !asking && (working || phase != .hearing && phase != .reading) {
            width = controls + (line.isEmpty ? 0 : Ruler.size(line).width)
        }
        return CGSize(width: width, height: (compact ? rowHeight(line) : entry(width)) + (height > 0 ? height + 18 : 0) + (asking ? 46 : 0))
    }
    func pose(_ size: CGSize) -> Pose { Pose(size: size, keys: keys, winged: winged, phase: phase, lean: lean) }
}

// MARK: - Bar

struct Bar: View {
    @ObservedObject var s: Session
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var focused: Bool
    @State private var copied = false
    @State private var hidden: Edge.Set = []
    var focus = 0
    static let inset: CGFloat = 10
    // Old words leave before new ones arrive.
    private var swap: AnyTransition {
        let blur = AnyTransition(.blurReplace)
        return reduced ? .opacity : .asymmetric(insertion: blur.animation(.easeOut(duration: 0.16).delay(0.1)),
                                                removal: blur.animation(.easeOut(duration: 0.08)))
    }

    private func submit() {
        guard s.hasDraft && !s.composing() else { return }
        focused = false
        s.submit()
    }
    private func recover() {
        let editing = s.recovery == .edit
        s.recover()
        if editing { app?.present() }
    }

    private func icon(_ symbol: String, _ name: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).contentTransition(.symbolEffect(.replace)) }
            .buttonStyle(TapStyle()).accessibilityLabel(name).help(name)
    }
    @ViewBuilder private func button(_ key: Session.Key) -> some View {
        switch key {
        case .act(let remedy):
            Button(action: recover) { Text(remedy.title).font(.label).padding(.horizontal, 8) }.buttonStyle(TapStyle())
        case .copy:
            icon(copied ? "checkmark" : "square.on.square", "Copy") {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(s.caption, forType: .string)
            }
        case .send: icon("arrow.up", "Send", submit)
        case .stop: icon("stop.fill", s.stopShortcut.isEmpty ? "Stop" : "Stop \(s.stopShortcut)") { s.stop() }
        case .close: icon("xmark", "Close") { s.closeResult() }
        case .pen: icon("pencil", "Annotate Screen") { app?.annotate() }
        case .mic:
            let name: LocalizedStringKey = s.live ? "Turn Off Microphone" : s.connecting ? "Cancel" : "Turn On Microphone"
            Button { s.toggleMic() } label: { Mic(meter: s.meter, live: s.live) }
                .buttonStyle(TapStyle()).accessibilityLabel(name).help(name)
                .symbolEffect(.pulse, isActive: s.connecting)
        }
    }

    private var head: some View {
        let side = s.resting ? (Session.dot - Session.wing) / 2 : Session.edge
        return Button { app?.toggle() } label: {
            Wings(meter: s.meter, voice: s.voice, phase: s.phase, beat: s.beat, tile: s.resting)
                .frame(width: Session.wing, height: Session.wing)
                .padding(.leading, side).padding(.trailing, 8)
                .frame(height: s.resting ? Session.dot : Session.row)
        }
        .buttonStyle(.plain)
        .overlay(Grip(tip: s.resting ? s.shortcut?.label : nil) { app?.toggle() }.accessibilityHidden(true))
        .accessibilityLabel(s.compact ? Text("Show Kite") : Text("Collapse")).accessibilityValue(s.status)
        .accessibilityHint(Text(s.shortcut?.spoken ?? ""))
        .transition(swap)
    }
    private func field(_ line: String) -> some View {
        let idle = s.phase != .hearing && !s.working && s.notice.isEmpty
        return TextField("", text: $s.draft, axis: .vertical).lineLimit(1...9)
            .textFieldStyle(.plain).font(.entry).tint(.primary)
            .background(alignment: .leading) {
                if s.draft.isEmpty {
                    Text(idle ? String(localized: "What can I do?") : line).font(.entry).foregroundStyle(idle ? .secondary : .primary).fixedSize()
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .focused($focused).onSubmit(submit).onAppear { focused = true }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                // The editor of a field that grows would go on breaking lines at its first width.
                guard let editor = app?.window.firstResponder as? NSTextView else { return }
                editor.setFrameSize(NSSize(width: width, height: editor.frame.height))
                editor.textContainer?.size.width = width
            }
            .accessibilityLabel("Command")
            .transition(swap)
    }
    private var row: some View {
        let line = s.words.line
        return HStack(alignment: .top, spacing: 2) {
            if s.winged { head }
            if !s.compact { field(line).padding(.vertical, 11).frame(width: s.size.width - s.controls).frame(minHeight: Session.row) }
            else if !line.isEmpty {
                let wraps = s.wraps(line)
                Text(line).font(s.lineFont).lineSpacing(4).fixedSize(horizontal: !wraps, vertical: true)
                    .frame(width: wraps ? Session.page - s.controls : nil, alignment: .leading)
                    .foregroundStyle(s.working && s.phase == .hearing && !s.task.isEmpty ? .secondary : .primary)
                    .padding(.top, s.drop(line))
                    .allowsHitTesting(false).contentTransition(.identity)
                    .id(s.working && !s.task.isEmpty ? .acting : s.stance).transition(swap)
            }
            Spacer(minLength: 0)
            ForEach(s.keys, id: \.self) { button($0).frame(height: Session.row).transition(swap) }
        }
        .padding(.leading, s.winged ? 0 : Session.edge).padding(.trailing, s.keys.isEmpty ? 0 : 10)
        .frame(minHeight: s.resting ? Session.dot : s.compact ? s.rowHeight(line) : Session.row, alignment: .top)
    }
    @ViewBuilder private func sheet(width: CGFloat) -> some View {
        let asking = s.asking, hearing = s.phase == .hearing && !s.transcript.isEmpty, prose = s.words.prose
        if asking || !prose.isEmpty {
            VStack(spacing: 0) {
                if !prose.isEmpty {
                    ScrollViewReader { reader in
                        ScrollView {
                            Text(prose).font(.entry).lineSpacing(4).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).id("words")
                        }
                        .defaultScrollAnchor(hearing ? .bottom : .top)
                        .defaultScrollAnchor(.top, for: .alignment)
                        .onChange(of: prose) { _, _ in if hearing { reader.scrollTo("words", anchor: .bottom) } }
                    }
                    // With a mouse attached the system keeps a bar on show, and takes its width from the text.
                    .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(height: s.proseHeight(prose))
                    .onScrollGeometryChange(for: Edge.Set.self) { g in
                        var edges: Edge.Set = []
                        if g.visibleRect.minY > 0 { edges.insert(.top) }
                        if g.visibleRect.maxY < g.contentSize.height { edges.insert(.bottom) }
                        return edges
                    } action: { _, edges in hidden = edges }
                    .mask {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [hidden.contains(.top) ? .clear : .black, .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                            Color.black
                            LinearGradient(colors: [.black, hidden.contains(.bottom) ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                        }
                    }
                    .id(hearing)
                    .padding(.horizontal, Session.edge).padding(.bottom, 18)
                }
                if asking {
                    HStack(spacing: 8) {
                        Button("Cancel") { s.stop("Canceled") }.buttonStyle(PillStyle())
                        Button("Allow") { s.allow() }.buttonStyle(PillStyle(solid: true))
                    }.padding(.horizontal, 12).padding(.bottom, 12)
                }
            }
            .frame(width: width).id(asking).transition(swap)
        }
    }

    var body: some View {
        let size = s.size, top = !s.flipped
        // One plate of glass. A constant canvas is pinned to its anchor while the window changes around it.
        VStack(spacing: 0) {
            if top { row; sheet(width: size.width) } else { sheet(width: size.width); row }
        }
        .frame(width: size.width, height: size.height, alignment: top ? .top : .bottom)
        .background(Grip())
        .clipShape(RoundedRectangle(cornerRadius: s.resting ? 18 : 22, style: .continuous))
        // Glass dims whatever sits on it, so at rest the wings get the icon's white tile and stay legible on any desktop.
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white)
                .strokeBorder(.black.opacity(0.1), lineWidth: 0.5)
                .shadow(color: .black.opacity(0.22), radius: 5, y: 2).opacity(s.resting ? 1 : 0)
        }
        .modifier(Chrome(radius: s.resting ? 18 : 22))
        .offset(x: s.lean)
        .frame(width: 480, height: 540, alignment: top ? .top : .bottom)
        .animation(reduced ? nil : .spring(duration: 0.3, bounce: 0.16), value: s.pose(size))
        .geometryGroup()
        .offset(x: s.shift)
        .padding(.vertical, Self.inset)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: top ? .top : .bottom)
        .onChange(of: s.status) { _, _ in app?.status() }
        .onChange(of: size) { _, _ in s.layout() }
        .onChange(of: focus) { _, _ in focused = true }
        .onChange(of: s.compact) { _, small in if small { focused = false } }
        .onChange(of: s.caption) { _, _ in copied = false }
    }
}
