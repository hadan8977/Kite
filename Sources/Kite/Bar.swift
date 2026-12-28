import SwiftUI
import AppKit

struct Sail: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: w*0.06, y: h*0.42))
        path.addLine(to: CGPoint(x: w*0.93, y: h*0.05))
        path.addLine(to: CGPoint(x: w*0.61, y: h*0.95))
        path.addLine(to: CGPoint(x: w*0.44, y: h*0.59))
        path.addLine(to: CGPoint(x: w*0.73, y: h*0.27))
        path.addLine(to: CGPoint(x: w*0.37, y: h*0.53))
        path.closeSubpath()
        return path
    }
}

struct Grip: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}

struct IconButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .frame(width: 34, height: 34)
            .background(Circle().fill(.primary.opacity(configuration.isPressed ? 0.15 : 0)))
            .contentShape(Circle())
            .scaleEffect(!reduced && configuration.isPressed ? 0.91 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct MaterialPlate<Outline: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) var solid
    @Environment(\.colorSchemeContrast) var contrast
    let shape: Outline
    var opaque: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["KITE_PREVIEW_DIR"] != nil { return true }
        #endif
        return solid || contrast == .increased
    }
    @ViewBuilder func body(content: Content) -> some View {
        if opaque {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.stroke(.primary.opacity(contrast == .increased ? 0.5 : 0.14), lineWidth: 1))
        } else {
            content.background { shape.fill(.clear).glassEffect(.regular, in: shape) }
        }
    }
}

struct Bar: View {
    @ObservedObject var session: Session
    @Environment(\.accessibilityReduceMotion) var reduced
    @FocusState private var focused: Bool
    var focus: Int
    var close: () -> Void

    static let width: CGFloat = 404
    static let mini: CGFloat = 164
    static let height: CGFloat = 52
    static let inset: CGFloat = 6
    @MainActor static func extra(_ session: Session) -> CGFloat {
        if session.compact { return 0 }
        if session.phase == .confirm { return session.pending.count < 21 ? 72 : 128 }
        let text = session.caption
        if text.isEmpty { return 0 }
        let height = (text as NSString).boundingRect(with: NSSize(width: width-56, height: 900),
              options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: NSFont.systemFont(ofSize: 14)]).height
        return min(168, max(56, ceil(height) + 39))
    }

    var placeholder: String {
        if !session.transcript.isEmpty { return session.transcript }
        switch session.phase {
        case .starting: return "正在连接麦克风…"
        case .hearing: return "在听…"
        case .thinking: return "正在理解…"
        case .acting: return "正在操作…"
        case .reading: return "正在朗读…"
        default: return session.live ? "说点什么…" : "想做什么？"
        }
    }
    var soundButton: some View {
        Button { session.toggleMic() } label: {
            if session.live {
                HStack(spacing: 2.2) {
                    ForEach(0..<5, id: \.self) { i in
                        let amp = [0.34,0.75,1,0.63,0.27][i]
                        Capsule().frame(width: 2.4, height: 4 + amp * (reduced ? 9 : 6 + 15 * session.level))
                    }
                }
                .animation(reduced ? nil : .easeOut(duration: 0.08), value: session.level)
                .foregroundStyle(.blue)
            } else if session.phase == .starting {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "mic.fill")
            }
        }
        .buttonStyle(IconButton())
        .background(Circle().fill(session.live ? Color.blue.opacity(0.12) : .clear))
        .help(session.live ? "关闭麦克风" : "开启语音")
        .accessibilityLabel(session.live ? "关闭麦克风" : "开启语音")
    }

    @ViewBuilder var input: some View {
        ZStack(alignment: .leading) {
            if session.draft.isEmpty && (!focused || session.phase == .idle && session.transcript.isEmpty) {
                Text(placeholder)
                    .foregroundStyle(session.transcript.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .lineLimit(1).truncationMode(.head).allowsHitTesting(false).padding(.leading, 2)
            }
            TextField("", text: $session.draft)
                .textFieldStyle(.plain)
                .focused($focused)
                .accessibilityLabel("输入指令")
                .onSubmit {
                    guard !session.draft.isEmpty else { return }
                    focused = false; session.submit()
                }
        }
        .font(.system(size: 15))
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, minHeight: 34)
    }

    @ViewBuilder var action: some View {
        if session.busy {
            Button { session.stop() } label: {
                ZStack {
                    Circle().fill(Color(red: 0.88, green: 0.18, blue: 0.22))
                    RoundedRectangle(cornerRadius: 2.6).fill(.white).frame(width: 12, height: 12)
                }.frame(width: 32, height: 32)
            }
            .buttonStyle(IconButton())
            .help("停止当前任务 · Esc").accessibilityLabel("停止当前任务")
        } else if !session.draft.isEmpty && !session.compact {
            Button { focused = false; session.submit() } label: {
                Image(systemName: "arrow.up").foregroundStyle(.white)
            }.buttonStyle(IconButton()).background(Circle().fill(.blue))
                .help("发送").accessibilityLabel("发送")
        } else {
            Menu {
                Button("设置…") { session.openSettings() }
                Button("清空本次对话") { session.endSession(); session.draft = "" }
                Button("隐藏并断开") { close() }
                Divider()
                Button("退出 Kite") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis").frame(width: 32, height: 34).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("更多").help("更多")
        }
    }

    var body: some View {
        let small = session.compact
        let extra = Self.extra(session)
        VStack(spacing: 8) {
            HStack(spacing: 2) {
                Sail().fill(.secondary).frame(width: 16, height: 16)
                    .frame(width: 25, height: 34)
                    .overlay(Grip()).help("拖动 Kite").accessibilityLabel("拖动窗口")
                if !small { input }
                else { Spacer(minLength: 0) }
                if session.phase == .thinking && !small { ProgressView().controlSize(.small).padding(.trailing, 5) }
                soundButton
                Button {
                    focused = false
                    session.compact.toggle()
                    session.layout()
                } label: {
                    Image(systemName: small ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
                .buttonStyle(IconButton()).help(small ? "展开" : "收起")
                .accessibilityLabel(small ? "展开" : "收起")
                action
            }
            .padding(.horizontal, 9)
            .frame(width: small ? Self.mini : Self.width, height: Self.height)
            .modifier(MaterialPlate(shape: Capsule()))
            if extra > 0 {
                HStack(spacing: 10) {
                    if session.phase == .failed { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
                    ScrollView {
                        Text(session.pending.isEmpty ? session.caption : session.pending)
                            .font(.system(size: 14))
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.defaultScrollAnchor(.center, for: .alignment)
                    if session.phase == .confirm {
                        Button("允许一次") { session.allow() }.buttonStyle(.borderedProminent)
                    } else {
                        Button {
                            if session.phase == .reading { session.stop("") }
                            else { session.caption = ""; session.clearMarker(); session.layout() }
                        } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .medium)) }
                            .buttonStyle(.plain).accessibilityLabel("关闭回复")
                    }
                }
                .padding(.horizontal, 17).padding(.vertical, 12)
                .frame(width: Self.width, height: extra - 8)
                .modifier(MaterialPlate(shape: RoundedRectangle(cornerRadius: 21, style: .continuous)))
            }
        }
        .padding(Self.inset)
        .foregroundStyle(Color(nsColor: .labelColor))
        .onChange(of: focus) { _, _ in focused = true }
        .onChange(of: session.phase) { _, phase in if phase == .hearing { focused = false } }
    }
}

struct Pointer: View {
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var landed = false
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.9), lineWidth: 4).frame(width: 22, height: 22)
            Circle().stroke(.blue, lineWidth: 2).frame(width: 22, height: 22)
            Image(systemName: "cursorarrow").font(.system(size: 24, weight: .bold))
                .foregroundStyle(.blue).shadow(color: .white, radius: 1.4)
                .offset(x: landed || reduced ? 12 : 22, y: landed || reduced ? 17 : 28)
        }
        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
        .frame(width: 88, height: 88)
        .onAppear { withAnimation(reduced ? nil : .snappy(duration: 0.17)) { landed = true } }
    }
}
