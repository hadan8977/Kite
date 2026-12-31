import SwiftUI

@MainActor final class Tour: ObservableObject { @Published var step = 0 }

// Three steps: press the shortcut, connect one provider, open the permissions.
struct Welcome: View {
    static let size = CGSize(width: 440, height: 480)
    @ObservedObject var tour: Tour
    @ObservedObject var p: Preferences
    @ObservedObject var s: Session
    var finish: () -> Void
    @State private var flap = -16.0
    @Environment(\.accessibilityReduceMotion) private var reduced
    private func next() {
        if tour.step == 2 { finish() } else { withAnimation(reduced ? nil : .spring(duration: 0.4)) { tour.step += 1 } }
    }
    private func title(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.system(size: 22, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 30).padding(.top, 48)
    }

    private func keyCap(_ text: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Text(text).font(.system(size: 19, weight: .medium)).frame(width: text.count > 1 ? 128 : 60, height: 54)
            .background(.primary.opacity(0.05), in: shape).overlay { shape.strokeBorder(.primary.opacity(0.12)) }
    }
    private var hello: some View {
        VStack(spacing: 0) {
            KiteMark(flap: reduced ? 0 : flap).fill(KiteMark.blue).frame(width: 132, height: 132)
                .onAppear { withAnimation(.spring(duration: 0.9, bounce: 0.55).delay(0.15)) { flap = 0 } }
            if let shortcut = s.shortcut {
                Button(action: next) {
                    HStack(spacing: 8) {
                        ForEach(shortcut.symbols, id: \.self) { keyCap($0) }
                        keyCap(shortcut.name)
                    }
                }
                .buttonStyle(.plain).padding(.top, 48).accessibilityLabel("Press \(shortcut.spoken) to show Kite")
                Text("Press to show Kite").font(.entry).foregroundStyle(.secondary).padding(.top, 18)
            } else {
                ShortcutRow(s: s).padding(.top, 48)
            }
        }
        .frame(maxHeight: .infinity).padding(.top, 28)
    }

    // Most people pick a name and paste a key. Addresses and formats wait behind 自定义, whose first row leads back.
    private var custom: Bool { p.brain.provider == .custom }
    private var service: some View {
        VStack(spacing: 0) {
            HStack {
                title("Connect a service")
                if !custom {
                    Button("Custom") { p.choose(1, .custom) }
                        .buttonStyle(.plain).font(.label).foregroundStyle(.secondary).padding(.top, 52).padding(.trailing, 30)
                }
            }
            if !custom {
                LazyVGrid(columns: Array(repeating: GridItem(spacing: 8), count: 3), spacing: 8) {
                    ForEach(Provider.groups.joined().filter { $0.supports(.decide) }, id: \.self) { provider in
                        let on = p.brain.provider == provider
                        Button(provider.name) { p.choose(1, provider) }
                            .buttonStyle(PillStyle(solid: on)).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(.horizontal, 20).padding(.top, 24)
            }
            Form {
                Section { if custom { ServiceRows(p: p, lane: .decide) } else { KeyRow(p: p, lane: .decide) } }
            }
        }
        .onChange(of: p.brain.provider) { p.adopt(p.brain.provider) }
    }
    private var access: some View {
        VStack(spacing: 0) {
            title("Grant access")
            Form {
                Section { SightRow(p: p) }
                Section { AccessRows() }
            }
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
            .formStyle(.grouped).scrollContentBackground(.hidden).scrollDisabled(tour.step != 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 7) {
                ForEach(0..<3) { Circle().fill(.primary.opacity($0 == tour.step ? 0.8 : 0.16)).frame(width: 6, height: 6) }
                Spacer()
                let nextStep: LocalizedStringKey = tour.step == 2 ? "Start" : tour.step == 1 && !p.brain.ready ? "Skip" : "Continue"
                Button(nextStep, action: next)
                    .buttonStyle(PillStyle(solid: true)).frame(width: 88).keyboardShortcut(.defaultAction)
            }.padding(.leading, 30).padding([.trailing, .bottom], 20).padding(.top, 12)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
