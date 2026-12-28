import SwiftUI
import AppKit

// One folded wing at three scales: the handle, the travelling pointer, and the menu icon.
struct Wing: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 2, y: 3))
        p.addQuadCurve(to: CGPoint(x: 5, y: 1.8), control: CGPoint(x: 2.1, y: 0.9))
        p.addLine(to: CGPoint(x: 21.5, y: 9.6))
        p.addQuadCurve(to: CGPoint(x: 21, y: 13), control: CGPoint(x: 24, y: 11.5))
        p.addLine(to: CGPoint(x: 13.6, y: 14.6))
        p.addLine(to: CGPoint(x: 9.8, y: 21.6))
        p.addQuadCurve(to: CGPoint(x: 6.4, y: 21), control: CGPoint(x: 7.4, y: 24.2))
        p.closeSubpath()
        return p.applying(CGAffineTransform(scaleX: rect.width/24, y: rect.height/24))
    }
}

struct Emblem: View {
    var pointer = false
    var body: some View {
        Wing().fill(LinearGradient(colors: [Color(red: 0.19, green: 0.69, blue: 1), Color(red: 0.055, green: 0.29, blue: 0.92)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                GeometryReader { geo in
                    Path { p in
                        let s = geo.size.width / 24
                        p.move(to: CGPoint(x: 2.4*s, y: 2*s))
                        p.addLine(to: CGPoint(x: 13.6*s, y: 14.6*s))
                        p.addLine(to: CGPoint(x: 8*s, y: 24*s))
                        p.closeSubpath()
                    }.fill(.indigo.opacity(0.55)).clipShape(Wing())
                }
            }
            .overlay { if pointer { Wing().stroke(.white, lineWidth: 1.6) } }
            .rotationEffect(.degrees(pointer ? 0 : 89))
    }
}

struct Chrome: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) var solid
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.colorScheme) var scheme
    let radius: CGFloat
    var active = false
    var opaque: Bool {
        solid || contrast == .increased
    }
    func body(content: Content) -> some View {
        let plate = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background {
            if opaque {
                plate.fill(scheme == .dark ? Color(white: 0.13) : Color(white: 0.985))
                    .overlay(plate.fill(LinearGradient(colors: [.blue.opacity(active ? 0.095 : 0.035), .clear],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .overlay(plate.strokeBorder(.primary.opacity(contrast == .increased ? 0.6 : 0.13)))
            } else {
                let dark = scheme == .dark
                let tint = dark ? Color(red:0.045, green:0.08, blue:0.13) : Color.white
                let depth = radius > 21 ? 0.67 : 0.48
                let wash = LinearGradient(colors: [tint.opacity(depth + 0.08), tint.opacity(depth - 0.04)],
                                          startPoint: .top, endPoint: .bottom)
                plate.fill(wash)
                    .overlay(plate.fill(.blue.opacity(active ? 0.055 : 0)))
                    .glassEffect(.clear, in: plate)
                    .overlay(plate.strokeBorder(LinearGradient(colors: [.white.opacity(0.72), .white.opacity(0.14),
                                .white.opacity(0.42)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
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

struct Grip: NSViewRepresentable {
    var toggle: () -> Void
    final class Surface: NSView {
        var toggle: () -> Void = {}
        var down = NSPoint.zero, origin = NSPoint.zero
        var dragged = false
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            down = NSEvent.mouseLocation; origin = window?.frame.origin ?? .zero; dragged = false
        }
        override func mouseDragged(with event: NSEvent) {
            let p = NSEvent.mouseLocation, dx = p.x - down.x, dy = p.y - down.y
            if hypot(dx,dy) > 3 { dragged = true }
            if dragged { window?.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy)) }
        }
        override func mouseUp(with event: NSEvent) {
            if dragged { (NSApp.delegate as? App)?.savePosition() } else { toggle() }
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.toggle = toggle }
}

struct Wave: View {
    var level: Double
    @Environment(\.accessibilityReduceMotion) var reduced
    var body: some View {
        HStack(spacing: 2.2) {
            ForEach(0..<5, id: \.self) { i in
                let a = [0.36,0.77,1,0.64,0.32][i]
                Capsule().frame(width: 2.35, height: 3 + a * (reduced ? 10 : 3 + 15 * level))
            }
        }.foregroundStyle(.blue).animation(reduced ? nil : .easeOut(duration: 0.08), value: level)
    }
}

extension Session {
    var status: String {
        if !notice.isEmpty { return notice }
        switch phase {
        case .idle: return connecting ? "正在连接" : live ? "正在听" : "输入指令"
        case .hearing: return settings.conversation ? "实时对话" : "正在听"
        case .thinking: return sharing.isEmpty ? "正在思考" : "查看\(sharing)"
        case .acting: return "正在操作"
        case .confirm: return "等待确认"
        case .reading: return conversing ? "正在回答" : "正在朗读"
        case .failed: return "需要处理"
        }
    }
    var dot: Bool { compact && !busy && !live && !connecting && notice.isEmpty }
    var readingLong: Bool { caption.count > 42 || caption.contains("\n") }
    var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var span: CGFloat {
        if compact { return dot ? 40 : (busy ? 187 : 152) }
        return expanded && readingLong ? 454 : 332
    }
    var extra: CGFloat {
        if compact { return 0 }
        if phase == .hearing && !hasDraft && notice.isEmpty { return 0 }
        if phase == .confirm || !caption.isEmpty {
            let check = phase == .confirm, failed = phase == .failed
            let text = check ? details : caption
            let size: CGFloat = check || failed ? 13 : 14
            let box = (text as NSString).boundingRect(with: CGSize(width:span - (check ? 32 : 84),height:2000),
                options:[.usesLineFragmentOrigin,.usesFontLeading], attributes:[.font:NSFont.systemFont(ofSize:size)])
            let height = ceil(max(18,box.height) * 1.2)
            if check { return min(158,54 + height) }
            if failed { return min(134,50 + height) }
            let more: CGFloat = spokenRequest.isEmpty || hasDraft || readingLong ? 0 : 25
            return readingLong ? min(expanded ? 270 : 98,49 + height) : min(94,24 + height) + more
        }
        return busy || !notice.isEmpty || !sharing.isEmpty ? 31 : 0
    }
    func fold() {
        guard phase != .confirm else { return }
        compact.toggle(); layout()
    }
}

struct Bar: View {
    @ObservedObject var s: Session
    @Environment(\.accessibilityReduceMotion) var reduced
    @FocusState private var focused: Bool
    var focus: Int
    var close: () -> Void
    static let row: CGFloat = 40
    static let inset: CGFloat = 10
    private var small: Bool { s.compact }

    private var handle: some View {
        Button { s.fold() } label: {
            Emblem().frame(width: s.dot ? 22 : 17, height: s.dot ? 22 : 17)
                .frame(width: s.dot ? 38 : 30, height: s.dot ? 38 : 30)
        }
        .buttonStyle(TapStyle())
        .overlay(Grip { s.fold() }.accessibilityHidden(true))
        .accessibilityLabel(small ? "展开" : s.phase == .confirm ? "移动窗口" : "收起")
        .help(s.phase == .confirm ? "拖动以移动" : "点按\(small ? "展开" : "收起")，拖动以移动")
    }

    private var mic: some View {
        let name = s.live ? (s.phase == .reading ? "关闭麦克风并停止朗读" : "关闭麦克风") : s.connecting ? "取消连接" : s.phase == .reading ? "停止朗读并开启语音" : s.settings.conversation ? "开启实时对话" : "开启语音"
        return Button { s.toggleMic() } label: {
            if s.live { Wave(level: s.level) }
            else if s.connecting { ProgressView().controlSize(.small) }
            else { Image(systemName: "mic.fill").font(.system(size: 15)) }
        }.buttonStyle(TapStyle()).accessibilityLabel(name).help(name)
    }

    private func circle(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: symbol == "stop.fill" ? 12 : 15, weight: .semibold))
                .foregroundStyle(symbol == "stop.fill" ? Color.primary : Color.white)
                .frame(width: 26, height: 26)
                .background(symbol == "stop.fill" ? Color.primary.opacity(0.1) : Color.blue, in: Circle())
        }.buttonStyle(TapStyle()).accessibilityLabel(name).help(name)
    }
    private func submit() {
        guard s.hasDraft && !s.composing() else { return }
        focused = false
        s.submit()
    }
    private var menu: some View {
        Menu {
            Button("收起") { s.fold() }.disabled(s.phase == .confirm)
            Button("屏幕标注…") { s.draw() }.disabled(s.busy)
            Button("本次记录") { s.openSettings(.history) }.disabled(s.busy)
            Button("设置…") { s.openSettings(.general) }.disabled(s.busy)
            Button("移回顶部") { s.center() }
            Divider()
            Button("隐藏并断开") { close() }
        } label: {
            Image(systemName: "ellipsis").frame(width: 27, height: 30)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("更多").help("设置与工具")
    }

    @ViewBuilder var row: some View {
        HStack(spacing: 3) {
            handle
            if !s.dot {
                if small {
                    Text(s.status).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onTapGesture { s.fold() }
                } else {
                    TextField("", text: $s.draft, prompt: Text(s.transcript.isEmpty ? (s.live ? (s.settings.conversation ? "实时对话 · 打字操作" : "说话或输入指令") : "想做什么？") : String(s.transcript.suffix(14)))
                        .foregroundStyle(s.transcript.isEmpty ? Color.primary.opacity(0.60) : Color.primary))
                        .textFieldStyle(.plain).focused($focused).onSubmit(submit)
                        .font(.system(size: 14.5)).padding(.leading, 3).frame(minWidth: 56, maxWidth: .infinity)
                        .accessibilityLabel("指令").help(s.transcript)
                    if s.settings.vision {
                        Image(systemName: "macwindow").font(.system(size: 12))
                            .foregroundStyle(s.sharing.isEmpty ? Color.secondary : Color.blue)
                            .help("已开启前台窗口共享").accessibilityLabel("已开启前台窗口共享")
                    }
                    if !s.busy { menu }
                }
                mic
                if s.hasDraft && !small { circle("发送", "arrow.up", action: submit) }
                if s.busy { circle(s.phase == .reading ? "停止朗读" : "停止任务", "stop.fill") { s.stop() } }
            }
        }
        .padding(.leading, s.dot ? 0 : 7).padding(.trailing, s.dot ? 0 : 8)
        .frame(width: s.span, height: Self.row)
    }

    var body: some View {
        VStack(spacing: 0) {
            row
            if s.extra > 0 {
                Detail(s: s)
                    .frame(width: s.span, height: s.extra)
                    .transition(.opacity)
            }
        }
        .modifier(Chrome(radius: s.extra > 0 ? 22 : 20, active: s.live || s.busy))
        .padding(Self.inset)
        .animation(reduced ? nil : .easeOut(duration: 0.15), value: s.phase)
        .onChange(of: s.hasDraft) { _, _ in if s.phase == .hearing || !s.spokenRequest.isEmpty { s.layout() } }
        .onChange(of: focus) { _, _ in focused = true }
        .onChange(of: small) { _, value in if value { focused = false } }
    }
}

struct Detail: View {
    @ObservedObject var s: Session
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Divider()
            if s.phase == .confirm {
                HStack {
                    Text(s.pending).foregroundStyle(.secondary)
                    Spacer()
                    Button("取消") { s.stop("已取消") }.buttonStyle(.plain)
                    Button("允许一次") { s.allow() }.buttonStyle(.borderedProminent).tint(.blue)
                }
                ScrollView { Text(s.details.isEmpty ? "标记位置" : s.details).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            } else if s.phase == .failed {
                HStack {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    ScrollView { Text(s.caption).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    dismiss
                }
                Button(s.recovery == nil ? "返回编辑" : s.recovery == .access ? "查看权限" : "服务设置") { s.recover() }.buttonStyle(.link)
            } else if !s.caption.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    ScrollView { Text(s.caption).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading) }
                    Button {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(s.caption, forType: .string)
                    } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
                        .buttonStyle(.plain).accessibilityLabel(copied ? "已复制" : "复制回复").help("复制")
                    dismiss
                }
                HStack {
                    if s.readingLong {
                        Button(s.expanded ? "收起全文" : "展开全文") { s.expanded.toggle(); s.layout() }.buttonStyle(.link)
                    }
                    if !s.spokenRequest.isEmpty && !s.hasDraft {
                        Button("将语音填入指令栏") {
                            if !s.composing() { s.draft = s.spokenRequest; s.closeResult() }
                        }.buttonStyle(.link)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    if s.busy { Circle().fill(.blue).frame(width: 6, height: 6) }
                    Text(s.status).lineLimit(1)
                    if s.hasDraft && !s.transcript.isEmpty { Text(s.transcript).lineLimit(1).truncationMode(.head) }
                    Spacer()
                    if s.busy && (previewing || AXIsProcessTrusted() || NSApp.keyWindow is Panel) { Text("Esc 停止") }
                }.font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16).padding(.bottom, s.extra == 31 ? 7 : 13)
        .onChange(of: s.caption) { _, _ in copied = false }
    }
    var dismiss: some View {
        Button { s.closeResult() } label: { Image(systemName: "xmark").frame(width: 18, height: 18) }
            .buttonStyle(.plain).accessibilityLabel("关闭回复").help("关闭")
    }
}
