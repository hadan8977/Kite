import SwiftUI

@MainActor final class Tour: ObservableObject { @Published var step = 0 }

// Three steps: press the shortcut, connect one provider, open the permissions.
struct Welcome: View {
    static let size = CGSize(width: 400, height: 480)
    @ObservedObject var tour: Tour
    @ObservedObject var p: Preferences
    var shortcut: Bool
    var finish: () -> Void
    @State private var flap = -16.0
    @Environment(\.accessibilityReduceMotion) private var reduced
    // Domestic on the left, international on the right.
    private let choices: [Provider] = [.volc, .ai, .ali, .gemini, .deep, .claude, .kimi, .grok]

    private func next() {
        if tour.step == 2 { finish() } else { withAnimation(reduced ? nil : .spring(duration: 0.4)) { tour.step += 1 } }
    }
    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 22, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 28).padding(.top, 48)
    }

    private struct Cap: View {
        let text: String
        var width: CGFloat = 60
        var body: some View {
            Text(text).font(.system(size: 19, weight: .medium)).frame(width: width, height: 54)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.primary.opacity(0.12)) }
        }
    }
    private var hello: some View {
        VStack(spacing: 0) {
            KiteMark(flap: reduced ? 0 : flap).fill(KiteMark.blue).frame(width: 132, height: 132)
                .onAppear { withAnimation(.spring(duration: 0.9, bounce: 0.55).delay(0.15)) { flap = 0 } }
            if shortcut {
                Button(action: next) { HStack(spacing: 8) { Cap(text: "⌥"); Cap(text: "空格", width: 128) } }
                    .buttonStyle(.plain).padding(.top, 48).accessibilityLabel("按 ⌥ 空格唤起 Kite")
            }
            Text(shortcut ? "按一下，唤起 Kite" : "Kite 在菜单栏").font(.entry).foregroundStyle(.secondary).padding(.top, 18)
        }
        .frame(maxHeight: .infinity).padding(.top, 28)
    }

    private var service: some View {
        VStack(spacing: 0) {
            title("接入服务")
            LazyVGrid(columns: [GridItem(spacing: 8), GridItem()], spacing: 8) {
                ForEach(choices, id: \.self) { provider in
                    let chosen = p.brain.provider == provider, shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                    Button { p.adopt(provider) } label: {
                        Text(provider.name).font(.entry).fontWeight(chosen ? .semibold : .regular)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(.primary.opacity(chosen ? 0.08 : 0.04), in: shape)
                            .overlay { shape.strokeBorder(.primary.opacity(chosen ? 0.8 : 0), lineWidth: 1.5) }
                            .contentShape(shape)
                    }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }.padding(.horizontal, 20).padding(.top, 20)
            Form { ForEach(p.keyed([1, 0]), id: \.self) { KeyRow(p: p, lane: $0) } }
        }
    }
    private var access: some View {
        VStack(spacing: 0) {
            title("打开权限")
            Form { AccessRows(p: p, receiver: p.brain.receiver) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch tour.step {
                case 0: hello.transition(.blurReplace)
                case 1: service.transition(.blurReplace)
                default: access.transition(.blurReplace)
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).scrollDisabled(true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 7) {
                ForEach(0..<3) { Circle().fill(.primary.opacity($0 == tour.step ? 0.8 : 0.16)).frame(width: 6, height: 6) }
                Spacer()
                Button(tour.step == 2 ? "开始" : tour.step == 1 && !(p.asr.ready || p.brain.ready) ? "跳过" : "继续", action: next)
                    .buttonStyle(PillStyle(solid: true)).frame(width: 88).keyboardShortcut(.defaultAction)
            }.padding(.leading, 30).padding([.trailing, .bottom], 20).padding(.top, 12)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
    }
}
