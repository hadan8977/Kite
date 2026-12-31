import SwiftUI
import AppKit

extension Font {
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

// Drags the bar from anywhere on its glass, and takes a click there.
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
                dragged = true; app?.dragging = window
                down = p; origin = window?.frame.origin ?? .zero
            }
            window?.setFrameOrigin(NSPoint(x: origin.x + p.x - down.x, y: origin.y + p.y - down.y))
        }
        override func mouseUp(with event: NSEvent) {
            if dragged { app?.dropped() } else { action?() }
        }
        override func rightMouseDown(with event: NSEvent) {
            if let app { NSMenu.popUpContextMenu(app.menu, with: event, for: self) }
        }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.action = action; view.toolTip = tip }
}

// An open microphone is lit, and what it hears runs through it as a wave. Closed, it is only an outline.
private struct Mic: View {
    @ObservedObject var meter: Meter
    let live: Bool, bars: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        HStack(spacing: 0) {
            if live {
                HStack(spacing: 2.5) {
                    ForEach(meter.trail.count - bars..<meter.trail.count, id: \.self) { i in
                        Capsule().frame(width: 2.5, height: 2.5 + 15 * meter.trail[i])
                    }
                }
                .animation(reduced ? nil : .easeOut(duration: 0.1), value: meter.trail)
                .padding(.leading, 10)
            }
            Image(systemName: live ? "mic.fill" : "mic").font(.system(size: live ? 13 : 14, weight: live ? .semibold : .medium)).frame(width: 26)
        }
        .foregroundStyle(live ? Color.white : .primary)
        .frame(height: 26)
        .background { if live { Capsule().fill(KiteMark.blue) } }
    }
}

// The logo is the status: wings open with the voice, beat while working, fold on failure. When Kite talks they lift with its words.
private struct Wings: View {
    @ObservedObject var meter: Meter
    @ObservedObject var voice: Meter
    let phase: Session.Phase
    let beat: Double?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var ink: Color { scheme == .dark ? .white : Color(white: 0.07) }
    var body: some View {
        let pose: Double = switch phase {
        case .confirm: 8
        case .failed: -11
        default: reduced ? 0 : 15 * meter.level
        }
        // Glass washes out a shape in the label color, though not the words beside it.
        TimelineView(.animation(minimumInterval: 1/30, paused: beat == nil || reduced)) { clock in
            let time = clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000)
            KiteMark(flap: beat.map { reduced ? 6 : 1 + (9 - 5 * voice.level) * sin(time * $0) + 12 * voice.level } ?? pose).fill(ink)
        }
        .animation(reduced ? nil : .easeOut(duration: 0.12), value: pose)
        .animation(reduced ? nil : .easeOut(duration: 0.12), value: voice.level)
        .animation(reduced ? nil : .spring(duration: 0.3), value: beat == nil)
    }
}

// MARK: - Measures

@MainActor private enum Ruler {
    private static var memo: [String: CGFloat] = [:]
    static func height(_ text: String, width: CGFloat) -> CGFloat {
        let key = "\(width) \(text)"
        if let known = memo[key] { return known }
        let view = Text(text).font(.entry).fixedSize(horizontal: false, vertical: true).frame(width: width)
        let height = ceil(NSHostingView(rootView: view).fittingSize.height) + 2
        if memo.count > 60 { memo = [:] }
        memo[key] = height
        return height
    }
}

// The bar keeps its place and its size. It says what Kite is at, in one line, and takes what the user types.
// What is said, by either of them, stands apart from it: see Words.
extension Session {
    enum Key: Hashable { case send, stop, pen, mic }
    struct Pose: Equatable { let size: CGSize, keys: [Key], phase: Phase, lean: CGFloat, compact: Bool }
    nonisolated static let dot: CGFloat = 36, row: CGFloat = 44, slim: CGFloat = 280, wide: CGFloat = 380
    static let edge: CGFloat = 18, wing: CGFloat = 20, strip: CGFloat = 34
    // Room for two buttons is kept, so the text does not break anew when they change.
    static let entry = wide - edge - wing - 8 - 2 - 2 - 80 - 10

    // What the hands are at. The user may be talking at the same time.
    var stance: Phase { prior ?? phase }
    var working: Bool { stance == .thinking || stance == .acting }
    var asking: Bool { stance == .confirm }
    var status: String {
        if !notice.isEmpty && !working { return notice }
        switch stance {
        case .thinking, .acting: return task.isEmpty ? String(localized: "Thinking") : task
        case .confirm: return String(localized: "Waiting for your OK")
        case .reading where phase != .hearing: return String(localized: "Responding")
        case .failed: return caption
        default: return connecting ? String(localized: "Connecting") : live || phase == .hearing ? String(localized: "Listening") : String(localized: "Idle")
        }
    }
    var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var resting: Bool { compact && !busy && !live && !connecting && notice.isEmpty }
    var beat: Double? { working ? 6 : phase == .reading ? 9 : connecting ? 4 : nil }
    var keys: [Key] {
        if compact { return (busy && !asking ? [.stop] : []) + (live || connecting ? [.mic] : []) }
        if hasDraft { return [.send] + (live ? [.mic] : []) }
        return (drawing == nil && (!busy || phase == .hearing) ? [.pen] : []) + [.mic]
    }
    // A draft too long for one line goes on below it.
    private var depth: CGFloat { draft.isEmpty ? Self.row : max(Self.row, min(170, Ruler.height(draft, width: Self.entry)) + 22) }
    var size: CGSize {
        if resting { return CGSize(width: Self.dot, height: Self.dot) }
        return compact ? CGSize(width: Self.slim, height: Self.row) : CGSize(width: Self.wide, height: depth + (banner ? Self.strip : 0))
    }
    var pose: Pose { Pose(size: size, keys: keys, phase: phase, lean: lean, compact: compact) }

    // What is asked for stands out. The particulars follow it.
    var question: (act: String, rest: String) { Self.parts(pending) }
    static func parts(_ pending: String) -> (act: String, rest: String) {
        guard let first = pending.prefixMatch(of: #/.+?(?:[。！？!?][”’」』）)"]*|\.(?=\s)|(?=\n))\s*/#), first.range.upperBound < pending.endIndex else { return (pending, "") }
        return (first.output.trimmingCharacters(in: .whitespacesAndNewlines), String(pending[first.range.upperBound...]))
    }
    enum Said: Equatable { case user(String), question(String, String), kite(String) }
    var said: Said? {
        if asking { return .question(pending, phase == .hearing ? transcript : "") }
        if phase == .hearing && !transcript.isEmpty { return .user(transcript) }
        // What was said during the work stays until the hands have read it.
        if !messages.isEmpty { return .user(messages.joined(separator: "\n")) }
        return caption.isEmpty ? nil : .kite(caption)
    }
}

// MARK: - Bar

struct Bar: View {
    @ObservedObject var s: Session
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var focused: Bool
    // Room in the window for the shadow of the glass, and the least the glass keeps from the edge of the screen.
    static let inset: CGFloat = 28, gap: CGFloat = 10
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
    @ViewBuilder private func button(_ key: Session.Key) -> some View {
        switch key {
        case .send: IconButton(symbol: "arrow.up", name: "Send", action: submit)
        case .stop: IconButton(symbol: "stop.fill", name: s.stopShortcut.isEmpty ? "Stop" : "Stop \(s.stopShortcut)") { s.stop() }
        case .pen: IconButton(symbol: "pencil", name: "Annotate Screen") { app?.annotate() }
        case .mic:
            let name: LocalizedStringKey = s.live ? "Turn Off Microphone" : s.connecting ? "Cancel" : "Turn On Microphone"
            Button { s.toggleMic() } label: { Mic(meter: s.meter, live: s.live, bars: s.compact && !s.working && !s.asking && s.notice.isEmpty ? s.meter.trail.count : 3) }
                .buttonStyle(TapStyle()).accessibilityLabel(name).help(name)
                .symbolEffect(.pulse, isActive: s.connecting)
        }
    }

    private var head: some View {
        Wings(meter: s.meter, voice: s.voice, phase: s.phase, beat: s.beat)
            .frame(width: Session.wing, height: Session.wing)
            .padding(.leading, s.resting ? (Session.dot - Session.wing) / 2 : Session.edge).padding(.trailing, 8)
            .frame(height: s.resting ? Session.dot : Session.row)
            .allowsHitTesting(false)
            .accessibilityElement().accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text("Show Kite")).accessibilityValue(s.status).accessibilityHint(Text(s.shortcut?.spoken ?? ""))
            .accessibilityAction { app?.present() }
    }
    private var line: some View {
        Text(s.status).lineLimit(1).truncationMode(.tail)
            .contentTransition(.opacity).animation(reduced ? nil : .easeOut(duration: 0.16), value: s.status)
            .allowsHitTesting(false)
    }
    private var field: some View {
        // The system's own prompt also makes way for letters an input method is still putting together.
        TextField("", text: $s.draft, prompt: Text("What can I do?"), axis: .vertical).lineLimit(1...9)
            .textFieldStyle(.plain).font(.entry).tint(.primary)
            .focused($focused).onSubmit(submit)
            .accessibilityLabel("Command")
            .padding(.vertical, 11).frame(width: Session.entry).frame(minHeight: Session.row)
    }
    private var row: some View {
        HStack(alignment: .top, spacing: 2) {
            head
            if !s.compact { field.transition(swap) }
            else if !s.resting {
                line.font(.entry).frame(height: Session.row).transition(swap)
            }
            Spacer(minLength: 0)
            ForEach(s.keys, id: \.self) { button($0).frame(height: Session.row).transition(swap) }
        }
        .padding(.trailing, s.resting ? 0 : 10)
    }

    var body: some View {
        let size = s.size, top = !s.flipped
        // The field stays where it is. What Kite is at comes and goes on its far side.
        VStack(spacing: 0) {
            if !top { Spacer(minLength: 0) }
            if !top && s.banner && !s.compact { banner }
            row
            if top && s.banner && !s.compact { banner }
            if top { Spacer(minLength: 0) }
        }
        .frame(width: size.width, height: size.height)
        // A click anywhere opens the field.
        .background(Grip(tip: s.resting ? s.shortcut?.label : nil) { app?.present() })
        .clipShape(RoundedRectangle(cornerRadius: s.resting ? 18 : 22, style: .continuous))
        .modifier(Chrome(radius: s.resting ? 18 : 22))
        .offset(x: s.lean)
        .frame(width: 480, height: 300, alignment: top ? .top : .bottom)
        .animation(reduced ? nil : .spring(duration: 0.3, bounce: 0.12), value: s.pose)
        .geometryGroup()
        .offset(x: s.shift)
        .padding(.vertical, Self.inset)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: top ? .top : .bottom)
        .onChange(of: s.status) { _, _ in app?.status() }
        .onChange(of: size) { _, _ in s.layout() }
        // Words that are heard change nothing else.
        .onChange(of: s.said == nil) { _, _ in s.layout() }
        .onChange(of: s.compact) { _, small in if small { focused = false } }
    }
    private var banner: some View {
        HStack(spacing: 2) {
            line.font(.label).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if s.busy && !s.asking { button(.stop) }
        }
        .padding(.leading, Session.edge + Session.wing + 10).padding(.trailing, 10)
        .frame(height: Session.strip, alignment: .top).transition(.opacity)
    }
}

private struct IconButton: View {
    let symbol: String, name: LocalizedStringKey, action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol) }.buttonStyle(TapStyle()).accessibilityLabel(name).help(name)
    }
}

// MARK: - Words

// One thing said, on a glass of its own. The mouse goes through it, unless there is something to press or to scroll.
@MainActor final class Sheet: ObservableObject {
    // Where the glass stands, and the side it comes from, which is that of its subject.
    struct Seat {
        let corner: CGPoint, area: CGRect, from: CGSize
        var rising: Bool { from.height > 0 }
        var trailing: Bool { from.width > 0 }
    }
    let about: CGPoint?, asks: Bool, seat: Seat?
    @Published private(set) var gone = false
    @Published private(set) var rising = false
    var subject: Screen.Scrap?, glass = CGRect.zero, grew: () -> Void = {}
    private(set) var panel = Panel("Kite Words")
    private var dimmed = false
    var text = CGSize(width: 0, height: 20)
    var taps: Bool { asks || text.height > Words.most }
    // Beside its subject the glass is no wider than the words. Elsewhere it keeps its width, or they would shift while they come.
    var width: CGFloat { seat == nil || asks || seat?.trailing == true ? Words.width : min(Words.width, text.width + Session.edge * 2) }
    var size: CGSize { CGSize(width: width, height: Words.height(text.height, buttons: asks)) }

    init(_ s: Session, _ about: CGPoint?, asks: Bool, seat: Seat?) {
        self.about = about; self.asks = asks; self.seat = seat
        panel.contentView = Host(rootView: Words(s: s, sheet: self, grace: s.grace))
        (panel.contentView as? Host<Words>)?.sizingOptions = []
        panel.ignoresMouseEvents = !asks; panel.becomesKeyOnlyIfNeeded = true; panel.alphaValue = 0
    }
    // A window that grew with every line would shake what is written on its glass, so it has room for the longest words from the start.
    func show(rising: Bool) {
        if self.rising != rising { self.rising = rising }
        let h = previewing ? glass.height : Words.height(Words.most, buttons: true), w = previewing ? glass.width : Words.width
        let frame = CGRect(x: glass.minX, y: rising ? glass.minY : glass.maxY - h, width: w, height: h).insetBy(dx: -Bar.inset, dy: -Bar.inset)
        // Told later that it takes the mouse, a window would also take it where it is empty.
        if panel.ignoresMouseEvents == taps {
            let old = panel, view = old.contentView
            panel = Panel("Kite Words"); panel.ignoresMouseEvents = !taps; panel.becomesKeyOnlyIfNeeded = true; dimmed = false
            old.contentView = nil; panel.contentView = view; panel.setFrame(frame, display: true); panel.orderFrontRegardless(); old.orderOut(nil)
        }
        if frame != panel.frame { panel.setFrame(frame, display: true) }
        guard !previewing else { panel.alphaValue = 1; return }
        if !panel.isVisible { panel.orderFrontRegardless(); panel.fade(1, 0.16) }
    }
    func dim(_ on: Bool) { if on != dimmed { dimmed = on; panel.fade(on ? 0.12 : 1, 0.15) } }
    func leave() { gone = true; panel.fade(0, 0.16) { [panel] in panel.orderOut(nil); panel.contentView = nil } }
}

// Words come in bursts. All that has come is laid out at once and stays where it is, and the ink runs after it: the last few letters are still settling.
private struct Quill: TextRenderer {
    var shown: Double
    static let wet = 6.0
    var animatableData: Double { get { shown } set { shown = newValue } }
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var i = 0.0
        for line in layout { for run in line { for letter in run {
            let ink = min(1, (shown - i) / Self.wet)
            guard ink > 0 else { return }
            var context = context; context.opacity = ink
            context.draw(letter)
            i += 1
        } } }
    }
}

// What is said, the user's words and Kite's.
struct Words: View {
    @ObservedObject var s: Session
    @ObservedObject var sheet: Sheet
    @ObservedObject var grace: Meter
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var tall: CGFloat = 20
    @State private var broad: CGFloat?
    @State private var risen = false
    @State private var hidden: Edge.Set = []
    @State private var shown = 0.0
    // The last words stay on the glass while it fades.
    @State private var last = Session.Said.kite("")
    static let width: CGFloat = 320, most: CGFloat = 420
    static func height(_ text: CGFloat, buttons: Bool) -> CGFloat { min(most, text) + 32 + (buttons ? 46 : 0) }

    private func write(_ old: String, _ new: String) {
        let end = Double(new.count) + Quill.wet
        if !new.hasPrefix(old) { shown = Double(new.commonPrefix(with: old).count) }
        withAnimation(reduced || previewing ? nil : .smooth(duration: 0.4)) { shown = end }
    }
    @ViewBuilder private func text(_ said: Session.Said) -> some View {
        switch said {
        case .user(let words): Text(words).foregroundStyle(.secondary)
        case .kite(let words): Text(words).contentTransition(.identity).textRenderer(Quill(shown: shown))
        case .question(_, let reply):
            let (act, rest) = s.question
            VStack(alignment: .leading, spacing: 6) {
                Text(act).fontWeight(.semibold)
                if !rest.isEmpty { Text(rest) }
                if !reply.isEmpty { Text(reply).foregroundStyle(.secondary) }
            }
        }
    }
    var body: some View {
        let said = sheet.gone ? last : s.said ?? last, limit = Self.height(tall, buttons: false) - 32
        let asking = if case .question = said { true } else { false }
        let heard = if case .user = said { true } else { false }
        VStack(spacing: 0) {
            ScrollView {
                text(said).font(.entry).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGSize.self) { CGSize(width: ceil($0.size.width), height: ceil($0.size.height)) } action: { size in
                        guard !sheet.gone else { return }
                        sheet.text = size
                        withAnimation(reduced || broad == nil || size.height < tall ? nil : .smooth(duration: 0.2)) { tall = size.height; broad = sheet.width }
                        sheet.grew()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
                .defaultScrollAnchor(heard ? .bottom : .top)
                // With a mouse attached the system keeps a bar on show, and takes its width from the text.
                .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(height: limit)
                .onScrollGeometryChange(for: Edge.Set.self) { g in
                    var edges: Edge.Set = []
                    // While the glass is still growing nothing is hidden.
                    guard g.contentSize.height > Self.most else { return edges }
                    if g.visibleRect.minY > 1 { edges.insert(.top) }
                    if g.visibleRect.maxY < g.contentSize.height - 1 { edges.insert(.bottom) }
                    return edges
                } action: { _, edges in hidden = edges }
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [hidden.contains(.top) ? .clear : .black, .black], startPoint: .top, endPoint: .bottom).frame(height: min(24, limit / 2))
                        Color.black
                        LinearGradient(colors: [.black, hidden.contains(.bottom) ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: min(24, limit / 2))
                    }
                }
                .padding(.vertical, 16).padding(.horizontal, Session.edge)
            if asking {
                HStack(spacing: 8) {
                    Button("Cancel") { s.stop("Canceled") }.buttonStyle(PillStyle())
                    Button { s.allow() } label: {
                        HStack(spacing: 7) {
                            Text("Allow")
                            // It goes ahead by itself once the ring is empty.
                            if grace.level > 0 { Circle().trim(from: 0, to: grace.level).stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90)).frame(width: 12, height: 12) }
                        }
                    }.buttonStyle(PillStyle(solid: true))
                }.padding(.horizontal, 12).padding(.bottom, 12)
            } else if let remedy = s.remedy {
                Button(remedy.title) { app?.recover() }.buttonStyle(PillStyle()).padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
        .frame(width: Self.width).frame(width: broad ?? sheet.width, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .modifier(Chrome(radius: 22))
        .offset(risen || reduced || previewing ? .zero : sheet.seat?.from ?? CGSize(width: 0, height: sheet.rising ? 8 : -8))
        .padding(Bar.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: sheet.rising ? .bottomLeading : .topLeading)
        .onAppear { withAnimation(.smooth(duration: 0.3)) { risen = true } }
        .onChange(of: s.said, initial: true) { _, now in if let now, !sheet.gone { last = now } }
        .onChange(of: s.caption, initial: true) { old, new in if !new.isEmpty, !sheet.gone { write(old, new) } }
    }
}
