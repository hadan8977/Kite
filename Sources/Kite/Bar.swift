import SwiftUI
import AppKit

private let ember = Stroke.ink

struct Chrome: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) var solid
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.colorScheme) var scheme
    let radius: CGFloat
    var active = false
    func body(content: Content) -> some View {
        let plate = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark, strong = contrast == .increased
        content.background {
            if solid || strong {
                plate.fill(dark ? Color(white: 0.13) : Color(white: 0.985))
                    .overlay(plate.fill(.primary.opacity(active ? 0.06 : 0)))
                    .overlay(plate.strokeBorder(.primary.opacity(strong ? 0.6 : 0.14)))
            } else {
                // Text plates carry a little more paper than the controls so copy stays legible over busy windows.
                plate.fill((dark ? Color.black : .white).opacity((radius > 18 ? 0.34 : 0.18) + (active ? 0.08 : 0)))
                    .glassEffect(.regular, in: plate)
            }
        }
    }
}

struct TapStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .medium))
            .frame(minWidth: 30, minHeight: 30)
            .background(.primary.opacity(configuration.isPressed ? 0.14 : over ? 0.08 : 0), in: Capsule())
            .contentShape(Capsule())
            .onHover { over = $0 }
            .scaleEffect(!reduced && configuration.isPressed ? 0.92 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.11), value: over)
            .animation(reduced ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

struct PillStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    var solid = false
    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(solid == dark ? Color(white: 0.07) : .white)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(solid ? (dark ? Color.white : Color(white: 0.07)) : Color.primary.opacity(0.08), in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct Grip: NSViewRepresentable {
    var toggle: () -> Void
    final class Surface: NSView {
        var toggle: () -> Void = {}
        var down = NSPoint.zero, origin = NSPoint.zero
        var dragged = false
        private var app: App? { NSApp.delegate as? App }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            down = NSEvent.mouseLocation; origin = window?.frame.origin ?? .zero; dragged = false
        }
        override func mouseDragged(with event: NSEvent) {
            let p = NSEvent.mouseLocation, dx = p.x - down.x, dy = p.y - down.y
            if !dragged && hypot(dx,dy) > 3 {
                dragged = true; app?.dragging = true
                down = p; origin = window?.frame.origin ?? .zero
                return
            }
            if dragged { window?.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy)) }
        }
        override func mouseUp(with event: NSEvent) {
            if dragged { app?.savePosition() } else { toggle() }
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.toggle = toggle }
}

// MARK: - The line

private struct Strand: Shape {
    var sag = 0.0, wave = 0.0, phase = 0.0, bead = 0.5
    var cut = false
    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { .init(.init(sag, wave), .init(phase, bead)) }
        set { sag = newValue.first.first; wave = newValue.first.second
              phase = newValue.second.first; bead = newValue.second.second }
    }
    func height(_ x: Double) -> Double {
        if cut { return pow((x < 0.5 ? x : 1 - x) / 0.39, 2.2) * 0.84 }
        let side: Double = x < bead ? x / bead : (1 - x) / (1 - bead)
        let hang: Double = 4 * bead * (1 - bead) * sin(Double.pi / 2 * side)
        let ripple: Double = sin(Double.pi * x) * sin(3 * Double.pi * x + phase)
        return sag * hang + wave * ripple
    }
    func point(_ x: Double, _ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + x * rect.width, y: rect.midY + height(x) * rect.height / 2)
    }
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let spans: [ClosedRange<Double>] = cut ? [0...0.39, 0.61...1] : [0...1]
        for span in spans {
            for i in 0...32 {
                let at = point(span.lowerBound + (span.upperBound - span.lowerBound) * Double(i) / 32, rect)
                if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
            }
        }
        return p
    }
}

private struct Bead: Shape {
    var line: Strand
    var animatableData: Strand.AnimatableData {
        get { line.animatableData } set { line.animatableData = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let at = line.point(line.bead, rect)
        return Path(ellipseIn: CGRect(x: at.x - 3.4, y: at.y - 3.4, width: 6.8, height: 6.8))
    }
}

private struct Cord: View {
    var line: Strand
    var bead: Color?
    var body: some View {
        ZStack {
            line.stroke(.primary, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            if let bead { Bead(line: line).fill(bead) }
        }
    }
}

// Only this view follows the microphone level.
private struct Pulse: View {
    @ObservedObject var meter: Meter
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let level = reduced ? 0.4 : meter.level
        Cord(line: Strand(sag: 0.16, wave: 0.12 + 0.6 * level, phase: 1 + level * 4), bead: ember)
            .animation(reduced ? nil : .easeOut(duration: 0.12), value: level)
    }
}

private struct Filament: View {
    var phase: Session.Phase
    var live: Bool
    var meter: Meter
    @Environment(\.accessibilityReduceMotion) private var reduced
    private func moving(_ draw: @escaping (Double) -> Cord) -> some View {
        TimelineView(.animation(minimumInterval: 1/30, paused: reduced)) { clock in
            draw(reduced ? 0.4 : clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4 * .pi))
        }
    }
    var body: some View {
        switch phase {
        case .hearing: Pulse(meter: meter)
        case .thinking, .acting:
            moving { Cord(line: Strand(sag: 0.5, bead: 0.5 + 0.27 * sin($0 * 2.5)), bead: .primary) }
        case .reading: moving { Cord(line: Strand(wave: 0.46, phase: $0 * 4)) }
        case .confirm: Cord(line: Strand(), bead: .primary)
        case .failed: Cord(line: Strand(cut: true))
        case .idle: Cord(line: Strand(sag: 0.36), bead: live ? ember : nil)
        }
    }
}

// MARK: - Layout

@MainActor private enum Ruler {
    private static var memo: [CGFloat: (text: String, limit: CGFloat, size: CGSize)] = [:]
    static func size(_ text: String, width: CGFloat, font: CGFloat = 15, weight: NSFont.Weight = .regular, limit: CGFloat = 240) -> CGSize {
        let key = width * 100 + font
        if let last = memo[key], last.limit == limit,
           last.text == text || (last.size.height >= limit && text.hasPrefix(last.text)) { return last.size }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        let box = (text as NSString).boundingRect(with: CGSize(width: width, height: 2000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: font, weight: weight), .paragraphStyle: style])
        let size = CGSize(width: ceil(box.width), height: ceil(max(20, box.height)) + 2)
        memo[key] = (text, limit, size)
        return size
    }
}

extension Session {
    enum Sheet { case none, heard, confirm, failed, reply }
    struct Pose: Equatable {
        let size: CGSize, row: CGFloat, phase: Phase, sheet: Sheet
        let live: Bool, connecting: Bool, revealed: Bool
    }

    var status: String {
        if !notice.isEmpty { return notice }
        switch phase {
        case .idle: return connecting ? "正在连接" : live ? "在听" : "待机"
        case .hearing: return settings.conversation ? "正在对话" : "在听"
        case .thinking: return sharing.isEmpty ? "在想" : "在看\(sharing)"
        case .acting: return "在操作"
        case .confirm: return "等你确认"
        case .reading: return conversing ? "在回答" : "在朗读"
        case .failed: return "需要处理"
        }
    }
    var tag: String {
        !notice.isEmpty || connecting || phase == .thinking || phase == .acting ? status : ""
    }
    var resting: Bool { phase == .idle && !live && !connecting }
    var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    // Spoken words take the field's place unless a draft is already there.
    var heard: Bool { phase == .hearing && !transcript.isEmpty && (compact || hasDraft) }
    var sheet: Sheet {
        if phase == .confirm { return .confirm }
        if phase == .failed { return .failed }
        if !caption.isEmpty { return .reply }
        return heard ? .heard : .none
    }
    var revealed: Bool { hovering || !compact || sheet != .none }
    var flanked: Bool { revealed || busy || live || connecting }

    static let drop: CGFloat = 48, field: CGFloat = 336, line: CGFloat = 44, fold: CGFloat = 70
    var dropWidth: CGFloat {
        tag.isEmpty ? Self.drop : Self.drop + min(190, Ruler.size(tag, width: 1000, font: 12, weight: .medium).width + 2) + 12
    }
    var rowWidth: CGFloat { dropWidth + (flanked ? 72 : 0) }
    var sheetWidth: CGFloat {
        switch sheet {
        case .none: 0
        case .heard, .failed: Self.field
        case .confirm: 320
        case .reply: Ruler.size(caption, width: Self.field - 96).height < 28 ? Self.field : 440
        }
    }
    private var fullProse: CGFloat {
        switch sheet {
        case .none, .heard: 0
        case .confirm: Ruler.size(details.isEmpty ? "标记位置" : details, width: 284).height
        case .failed: Ruler.size(caption, width: 300).height
        case .reply: Ruler.size(caption, width: sheetWidth - 96).height
        }
    }
    var long: Bool { sheet == .reply && fullProse > Self.fold }
    var prose: CGFloat { min(fullProse, sheet == .confirm ? 94 : sheet == .failed ? 112 : expanded ? 236 : Self.fold) }
    var footed: Bool { long || !spokenRequest.isEmpty }
    var sheetHeight: CGFloat {
        switch sheet {
        case .none: 0
        case .heard: Self.line
        case .confirm: 97 + prose
        case .failed: 76 + prose
        case .reply: 32 + prose + (footed ? 32 : 0)
        }
    }
    var size: CGSize {
        CGSize(width: max(rowWidth, compact ? 0 : Self.field, sheetWidth),
               height: Bar.row + (compact ? 0 : Bar.gap + Self.line) + (sheet == .none ? 0 : Bar.gap + sheetHeight))
    }
    var pose: Pose {
        Pose(size: size, row: rowWidth, phase: phase, sheet: sheet, live: live, connecting: connecting, revealed: revealed)
    }
}

// MARK: - Bar

struct Bar: View {
    @ObservedObject var s: Session
    @Environment(\.accessibilityReduceMotion) var reduced
    @FocusState private var focused: Bool
    @Namespace private var glass
    @State private var leaving: Task<Void, Never>? = nil
    var focus: Int
    var toggle: () -> Void
    var present: () -> Void
    var more: () -> Void
    static let row: CGFloat = 30
    static let gap: CGFloat = 8
    static let inset: CGFloat = 10

    private func round<Icon: View>(_ name: String, id: String, action: @escaping () -> Void,
                                   @ViewBuilder icon: () -> Icon) -> some View {
        Button(action: action) { icon().font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 30) }
            .buttonStyle(TapStyle())
            .modifier(Chrome(radius: 15)).glassEffectID(id, in: glass)
            .accessibilityLabel(name).help(name)
            .transition(.opacity)
    }

    private var drop: some View {
        Button(action: toggle) {
            HStack(spacing: 0) {
                ZStack {
                    if s.resting {
                        KiteMark().fill(.primary).frame(width: 17, height: 17)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    } else {
                        Filament(phase: s.phase, live: s.live, meter: s.meter)
                            .padding(.horizontal, 7)
                            .frame(height: 21)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                }.frame(width: Session.drop, height: Self.row)
                if !s.tag.isEmpty {
                    Text(s.tag).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize(horizontal: s.dropWidth < 250, vertical: false)
                        .padding(.trailing, 12).transition(.opacity)
                }
            }
            .frame(width: s.dropWidth, height: Self.row, alignment: .leading)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .overlay(Grip(toggle: toggle).accessibilityHidden(true))
        .modifier(Chrome(radius: 15, active: s.busy)).glassEffectID("drop", in: glass)
        .accessibilityLabel(s.compact ? "唤起 Kite" : "收起输入").accessibilityValue(s.status)
        .help("\(s.status)\n点按\(s.compact ? "输入" : "收起")，拖动以移动")
    }

    private var micName: String {
        if s.live { return s.phase == .reading ? "关闭麦克风并停止朗读" : "关闭麦克风" }
        if s.connecting { return "取消连接" }
        if s.phase == .reading { return "停止朗读并开启语音" }
        return s.settings.conversation ? "开启实时对话" : "开启语音"
    }

    private var row: some View {
        HStack(spacing: 6) {
            if s.busy {
                let stop = s.phase == .reading ? "停止朗读" : "停止任务"
                round(s.stopShortcut.isEmpty ? stop : stop + " · " + s.stopShortcut, id: "stop", action: { s.stop() }) {
                    Image(systemName: "stop.fill").font(.system(size: 11))
                }
            } else if s.revealed {
                round("更多", id: "more", action: more) { Image(systemName: "ellipsis") }
            } else if s.flanked {
                Color.clear.frame(width: 30, height: 30)
            }
            drop
            if s.flanked {
                round(micName, id: "mic", action: { s.toggleMic() }) {
                    if s.connecting { ProgressView().controlSize(.small) }
                    else { Image(systemName: s.live ? "mic.fill" : "mic").foregroundStyle(s.live ? ember : Color.primary) }
                }
            }
        }
        .contentShape(Rectangle())
        .onHover(perform: hover)
    }

    private func hover(_ over: Bool) {
        leaving?.cancel()
        guard !over else {
            if !s.hovering { s.hovering = true; s.layout() }
            return
        }
        leaving = Task {
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled, s.hovering else { return }
            s.hovering = false; s.layout()
        }
    }

    private func submit() {
        guard s.hasDraft && !s.composing() else { return }
        focused = false
        s.submit()
    }

    private var hint: Text {
        if s.phase == .hearing && !s.transcript.isEmpty { return Text(String(s.transcript.suffix(18))).foregroundStyle(.primary) }
        return Text(!s.live ? "想做什么" : s.settings.conversation ? "正在对话，打字可操作" : "说话，或输入指令").foregroundStyle(.secondary)
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("", text: $s.draft, prompt: hint)
                .textFieldStyle(.plain).focused($focused).onSubmit(submit)
                .font(.system(size: 16)).tint(Color.primary)
                .accessibilityLabel("指令")
            if s.settings.vision {
                Image(systemName: "macwindow").font(.system(size: 12))
                    .foregroundStyle(s.sharing.isEmpty ? Color.secondary : Color.primary)
                    .help("已开启前台窗口共享").accessibilityLabel("已开启前台窗口共享")
            }
            if s.hasDraft {
                Button(action: submit) { Image(systemName: "return") }
                    .buttonStyle(TapStyle()).accessibilityLabel("发送").help("发送 · 回车")
            }
        }
        .padding(.leading, 18).padding(.trailing, s.hasDraft ? 7 : 18)
        .frame(width: Session.field, height: Session.line)
        .modifier(Chrome(radius: 22)).glassEffectID("field", in: glass)
        .transition(.opacity)
        .onAppear { focused = true }
    }

    @ViewBuilder private var sheet: some View {
        if s.sheet != .none {
            Detail(s: s, present: present)
                .frame(width: s.sheetWidth, height: s.sheetHeight)
                .modifier(Chrome(radius: s.sheet == .heard ? 22 : 24)).glassEffectID("sheet", in: glass)
                .offset(x: -s.shift)
                .transition(.opacity)
        }
    }

    var body: some View {
        // The drop is the fixed point: a constant canvas is pinned to it, and the window grows around it.
        GlassEffectContainer(spacing: 6) {
            VStack(spacing: Self.gap) {
                if s.flipped {
                    sheet
                    if !s.compact { field.offset(x: -s.shift) }
                    row
                } else {
                    row
                    if !s.compact { field.offset(x: -s.shift) }
                    sheet
                }
            }
            .frame(width: 480, height: 480, alignment: s.flipped ? .bottom : .top)
        }
        .animation(reduced ? nil : .spring(duration: 0.26, bounce: 0.12), value: s.pose)
        .geometryGroup()
        .offset(x: s.shift)
        .padding(.vertical, Self.inset)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: s.flipped ? .bottom : .top)
        .onChange(of: s.heard) { _, _ in s.layout() }
        .onChange(of: focus) { _, _ in focused = true }
        .onChange(of: s.compact) { _, small in if small { focused = false } }
    }
}

private struct Detail: View {
    @ObservedObject var s: Session
    var present: () -> Void
    @State private var copied = false

    private func prose(_ text: String) -> some View {
        ScrollView {
            Text(text).font(.system(size: 15)).lineSpacing(3).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize).frame(height: s.prose)
    }
    private var dismiss: some View {
        Button { s.closeResult() } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .medium)) }
            .buttonStyle(TapStyle()).foregroundStyle(.secondary).accessibilityLabel("关闭").help("关闭 · Esc")
    }
    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .frame(height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    var body: some View {
        switch s.sheet {
        case .none: EmptyView()
        case .heard:
            Text(s.transcript).font(.system(size: 16)).lineLimit(1).truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
        case .confirm:
            VStack(alignment: .leading, spacing: 0) {
                Text(s.pending).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    .lineLimit(1).frame(height: 16)
                prose(s.details.isEmpty ? "标记位置" : s.details).padding(.top, 3)
                HStack(spacing: 8) {
                    Button("取消") { s.stop("已取消") }.buttonStyle(PillStyle())
                    Button("允许一次") { s.allow() }.buttonStyle(PillStyle(solid: true))
                }.padding(.top, 14)
            }.padding(.horizontal, 18)
        case .failed:
            VStack(alignment: .leading, spacing: 12) {
                prose(s.caption)
                HStack {
                    Button(s.recovery == nil ? "返回编辑" : s.recovery == .access ? "查看权限" : "去设置") {
                        let editing = s.recovery == nil
                        s.recover()
                        if editing { present() }
                    }.buttonStyle(PillStyle(solid: true)).frame(width: 92)
                    Spacer()
                    dismiss
                }
            }.padding(.leading, 18).padding(.trailing, 10)
        case .reply:
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 0) {
                    prose(s.caption).padding(.trailing, 8)
                    Button {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(s.caption, forType: .string)
                    } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 12, weight: .medium)) }
                        .buttonStyle(TapStyle()).foregroundStyle(.secondary)
                        .accessibilityLabel(copied ? "已复制" : "复制回复").help(copied ? "已复制" : "复制")
                        .frame(height: 20)
                    dismiss.frame(height: 20)
                }
                if s.footed {
                    HStack(spacing: 16) {
                        if s.long { link(s.expanded ? "收起" : "展开全文") { s.expanded.toggle(); s.layout() } }
                        if !s.spokenRequest.isEmpty && !s.hasDraft {
                            link("转为指令") {
                                guard !s.composing() else { return }
                                s.draft = s.spokenRequest; s.closeResult(); present()
                            }.help("将语音填入指令栏，核对后发送")
                        }
                    }.frame(height: 24)
                }
            }
            .padding(.leading, 18).padding(.trailing, 10)
            .onChange(of: s.caption) { _, _ in copied = false }
        }
    }
}
