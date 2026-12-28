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

// Drags the panel from anywhere on its glass. The wings also take a click.
struct Grip: NSViewRepresentable {
    var tip: String?
    var action: (() -> Void)?
    final class Surface: NSView {
        var action: (() -> Void)?
        private var down = NSPoint.zero, origin = NSPoint.zero, dragged = false
        private var app: App? { NSApp.delegate as? App }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            down = NSEvent.mouseLocation; origin = window?.frame.origin ?? .zero; dragged = false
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

// The logo is the status: wings open with the voice, beat while working, fold on failure.
private struct Wings: View {
    @ObservedObject var meter: Meter
    let phase: Session.Phase
    let connecting: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var beat: Double? {
        switch phase {
        case .thinking, .acting: 6
        case .reading: 9
        default: connecting ? 4 : nil
        }
    }
    private var pose: Double {
        switch phase {
        case .confirm: 8
        case .failed: -11
        default: reduced ? 0 : 15 * meter.level
        }
    }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1/30, paused: beat == nil || reduced)) { clock in
            let time = clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000)
            KiteMark(flap: beat.map { reduced ? 6 : 1 + 9 * sin(time * $0) } ?? pose).fill(.primary)
        }
        .animation(reduced ? nil : .easeOut(duration: 0.12), value: pose)
        .animation(reduced ? nil : .spring(duration: 0.3), value: beat == nil)
    }
}

// MARK: - Layout

@MainActor private enum Ruler {
    private static var memo: [String: CGSize] = [:]
    static func size(_ text: String, width: CGFloat = 2000, font: CGFloat = 15, weight: NSFont.Weight = .regular) -> CGSize {
        let key = "\(width) \(font) \(text)"
        if let known = memo[key] { return known }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        let box = (text as NSString).boundingRect(with: CGSize(width: width, height: 4000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: font, weight: weight), .paragraphStyle: style])
        if memo.count > 60 { memo.removeAll() }
        let size = CGSize(width: ceil(box.width), height: ceil(box.height) + 2)
        memo[key] = size
        return size
    }
}

extension Session {
    enum Key: Hashable { case act(String), copy, send, stop, close, mic }
    struct Pose: Equatable { let size: CGSize, keys: [Key], winged: Bool, phase: Phase, lean: CGFloat }
    static let dot: CGFloat = 36, row: CGFloat = 44, wide: CGFloat = 340, page: CGFloat = 380
    // Wings, titles and body text share one left edge.
    static let edge: CGFloat = 18, wing: CGFloat = 20

    var status: String {
        if !notice.isEmpty { return notice }
        switch phase {
        case .idle: return connecting ? "正在连接" : live ? "在听" : "待机"
        case .hearing: return "在听"
        case .thinking: return sharing.isEmpty ? "在想" : "在看\(sharing)"
        case .acting: return "在操作"
        case .confirm: return "等你确认"
        case .reading: return "在回答"
        case .failed: return caption
        }
    }
    var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var resting: Bool { compact && phase == .idle && !live && !connecting && caption.isEmpty && notice.isEmpty }
    // The wings leave the field to the words, and come back when they have something to say.
    var winged: Bool { compact || phase != .idle || live || connecting }
    var spoken: String { phase == .hearing ? transcript : "" }

    // One line stays in the row. Anything longer unrolls beneath it.
    var line: String {
        if phase == .confirm { return pending }
        if !notice.isEmpty { return notice }
        if !caption.isEmpty { return prose.isEmpty ? caption : question }
        return spoken.isEmpty && !sharing.isEmpty ? "在看\(sharing)" : spoken
    }
    // Above a longer answer the row holds what was asked.
    private var question: String { transcript.isEmpty ? history.first { $0.result == caption }?.request ?? "" : transcript }
    var titled: Bool { phase == .confirm || !caption.isEmpty && !prose.isEmpty }
    var prose: String {
        if phase == .confirm {
            return compact ? details : [pending, details].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        if caption.isEmpty { return !compact && hasDraft ? spoken : "" }
        return compact && !caption.contains("\n") && Ruler.size(caption).width <= 240 ? "" : caption
    }
    var keys: [Key] {
        var keys: [Key] = []
        if phase == .failed {
            if let recovery, recovery != .edit || compact && hasDraft { keys.append(.act(recovery.title)) }
        } else if !caption.isEmpty {
            if !spokenRequest.isEmpty && !hasDraft { keys.append(.act("转为指令")) }
            keys.append(.copy)
        }
        if !compact && hasDraft { keys.append(.send) }
        if busy && phase != .confirm { keys.append(.stop) }
        if compact && !busy && !caption.isEmpty { keys.append(.close) }
        if live || connecting || (!compact && !hasDraft) { keys.append(.mic) }
        return keys
    }

    private var rowWidth: CGFloat {
        if resting { return Self.dot }
        if !compact || !spoken.isEmpty { return Self.wide }
        let text = line.isEmpty ? 0 : Ruler.size(line).width + 6
        return keys.reduce(Self.edge + Self.wing + 8 + text + (keys.isEmpty ? Self.edge : 10)) { width, key in
            if case .act(let title) = key { return width + Ruler.size(title, font: 13, weight: .medium).width + 18 }
            return width + 30
        }
    }
    var proseHeight: CGFloat {
        guard !prose.isEmpty else { return 0 }
        return phase == .confirm ? min(116, Ruler.size(prose, width: Self.wide - Self.edge * 2, font: 17, weight: .semibold).height)
            : min(260, Ruler.size(prose, width: Self.page - Self.edge * 2).height)
    }
    var size: CGSize {
        var size = CGSize(width: rowWidth, height: resting ? Self.dot : Self.row)
        if proseHeight > 0 { size.height += proseHeight + 18 }
        if phase == .confirm { size.width = max(size.width, Self.wide); size.height += 46 }
        else if proseHeight > 0 { size.width = Self.page }
        return size
    }
    var pose: Pose { Pose(size: size, keys: keys, winged: winged, phase: phase, lean: lean) }
}

// MARK: - Bar

struct Bar: View {
    @ObservedObject var s: Session
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var focused: Bool
    @State private var copied = false
    var focus: Int
    var toggle: () -> Void
    var present: () -> Void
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
    private func act() {
        if s.phase == .failed {
            let editing = s.recovery == .edit
            s.recover()
            if editing { present() }
        } else if !s.composing() {
            s.draft = s.spokenRequest; s.closeResult(); present()
        }
    }

    private func icon(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).contentTransition(.symbolEffect(.replace)) }
            .buttonStyle(TapStyle()).accessibilityLabel(name).help(name)
    }
    @ViewBuilder private func button(_ key: Session.Key) -> some View {
        switch key {
        case .act(let title):
            Button(action: act) { Text(title).font(.label).padding(.horizontal, 8) }.buttonStyle(TapStyle())
        case .copy:
            icon(copied ? "checkmark" : "square.on.square", "复制") {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(s.caption, forType: .string)
            }
        case .send: icon("arrow.up", "发送", submit)
        case .stop: icon("stop.fill", s.stopShortcut.isEmpty ? "停止" : "停止 \(s.stopShortcut)") { s.stop() }
        case .close: icon("xmark", "关闭") { s.closeResult() }
        case .mic:
            icon(s.live ? "mic.fill" : "mic", s.live ? "关闭麦克风" : s.connecting ? "取消" : "开启语音") { s.toggleMic() }
                .foregroundStyle(s.live ? Stroke.ink : Color.primary)
                .symbolEffect(.pulse, isActive: s.connecting)
        }
    }

    private var head: some View {
        let side = s.resting ? (Session.dot - Session.wing) / 2 : Session.edge
        return Button(action: toggle) {
            Wings(meter: s.meter, phase: s.phase, connecting: s.connecting)
                .frame(width: Session.wing, height: Session.wing)
                .padding(.leading, side).padding(.trailing, 8)
                .frame(height: s.resting ? Session.dot : Session.row)
        }
        .buttonStyle(.plain)
        .overlay(Grip(tip: s.resting && s.shortcut ? "⌥ 空格" : nil, action: toggle).accessibilityHidden(true))
        .accessibilityLabel(s.compact ? "唤起 Kite" : "收起").accessibilityValue(s.status)
        .transition(swap)
    }
    private var field: some View {
        let hint = !s.notice.isEmpty ? s.notice : s.spoken.isEmpty ? "想做什么" : String(s.spoken.suffix(18))
        return TextField("", text: $s.draft, prompt: Text(hint))
            .textFieldStyle(.plain).font(.entry).tint(.primary)
            .focused($focused).onSubmit(submit).onAppear { focused = true }
            .accessibilityLabel("指令")
            .transition(swap)
    }
    private var row: some View {
        HStack(spacing: 2) {
            if s.winged { head }
            if !s.compact { field }
            else if !s.line.isEmpty {
                Text(s.line).font(.entry).lineLimit(1).truncationMode(s.titled ? .tail : .head)
                    .foregroundStyle(s.titled ? .secondary : .primary)
                    .allowsHitTesting(false).contentTransition(.identity).id(s.phase).transition(swap)
            }
            Spacer(minLength: 0)
            ForEach(s.keys, id: \.self) { button($0).transition(swap) }
        }
        .padding(.leading, s.winged ? 0 : Session.edge).padding(.trailing, s.keys.isEmpty ? 0 : 10)
        .frame(height: s.resting ? Session.dot : Session.row)
    }
    @ViewBuilder private var sheet: some View {
        let asking = s.phase == .confirm
        if asking || !s.prose.isEmpty {
            VStack(spacing: 0) {
                if !s.prose.isEmpty {
                    ScrollView {
                        Text(s.prose).font(asking ? .lead : .entry).lineSpacing(4).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize).frame(height: s.proseHeight)
                    .padding(.horizontal, Session.edge).padding(.bottom, 18)
                }
                if asking {
                    HStack(spacing: 8) {
                        Button("取消") { s.stop("已取消") }.buttonStyle(PillStyle())
                        Button("允许一次") { s.allow() }.buttonStyle(PillStyle(solid: true))
                    }.padding(.horizontal, 12).padding(.bottom, 12)
                }
            }
            .frame(width: s.size.width).id(asking).transition(swap)
        }
    }

    var body: some View {
        let size = s.size, top = !s.flipped
        // One plate of glass. A constant canvas is pinned to its anchor while the window changes around it.
        VStack(spacing: 0) {
            if top { row; sheet } else { sheet; row }
        }
        .frame(width: size.width, height: size.height, alignment: top ? .top : .bottom)
        .background(Grip())
        .clipShape(RoundedRectangle(cornerRadius: s.resting ? 18 : 22, style: .continuous))
        .modifier(Chrome(radius: s.resting ? 18 : 22))
        .offset(x: s.lean)
        .frame(width: 480, height: 480, alignment: top ? .top : .bottom)
        .animation(reduced ? nil : .spring(duration: 0.3, bounce: 0.16), value: s.pose)
        .geometryGroup()
        .offset(x: s.shift)
        .padding(.vertical, Self.inset)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: top ? .top : .bottom)
        .onChange(of: size) { _, _ in s.layout() }
        .onChange(of: focus) { _, _ in focused = true }
        .onChange(of: s.compact) { _, small in if small { focused = false } }
        .onChange(of: s.caption) { _, _ in copied = false }
    }
}
