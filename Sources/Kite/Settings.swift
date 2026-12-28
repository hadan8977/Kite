import SwiftUI

struct AccessRows: View {
    @ObservedObject var p: Preferences
    var receiver: String?
    var body: some View {
        ForEach(Access.allCases, id: \.self) { access in
            // Permissions change in System Settings, so each row looks again every second while visible.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let granted = access.granted
                let share = access == .screen && receiver != nil && granted
                LabeledContent {
                    if share {
                        Toggle("共享前台窗口", isOn: $p.vision).labelsHidden()
                            .toggleStyle(.switch).tint(.primary)
                    } else if granted {
                        Image(systemName: "checkmark").font(.label).foregroundStyle(.secondary).accessibilityLabel("已允许")
                    } else {
                        Button("允许") { access.request() }.accessibilityLabel("允许\(access.rawValue)")
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: access.symbol).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            if share, let receiver {
                                Text("共享前台窗口")
                                Text("发送给" + receiver).font(.callout).foregroundStyle(.secondary)
                            } else { Text(access.rawValue) }
                        }
                    }
                }.frame(minHeight: 24)
            }
        }
    }
}

struct KeyRow: View {
    @ObservedObject var p: Preferences
    let lane: Int
    var body: some View {
        let route = p.routes[lane], title = route.provider == .custom ? "密钥" : route.owner
        LabeledContent(title) {
            HStack(spacing: 12) {
                SecureField("", text: Binding(get: { p.routes[lane].key }, set: { p.setKey(lane, $0) }), prompt: Text("粘贴密钥"))
                    .labelsHidden().textFieldStyle(.plain).multilineTextAlignment(.trailing).accessibilityLabel(title)
                if route.key.isEmpty, let page = route.console {
                    Link("获取", destination: page).font(.label).foregroundStyle(.primary)
                }
            }
        }
        .task(id: route.account) { await p.recall(lane) }
    }
}

struct SettingsView: View {
    static let size = CGSize(width: 500, height: 500)
    @ObservedObject var s: Session
    @ObservedObject var p: Preferences
    let page: Session.Page
    @Environment(\.colorScheme) private var scheme
    init(s: Session, page: Session.Page) { self.s = s; p = s.settings; self.page = page }

    @ViewBuilder private var general: some View {
        Section {
            LabeledContent("唤起", value: s.shortcut ? "⌥ 空格" : "菜单栏")
            LabeledContent("停止", value: Access.control.granted ? "Esc" : "⌥ Esc")
        }
        Section {
            Toggle(isOn: $p.vision) { Text("共享前台窗口"); Text("发送给\(p.brain.receiver)") }
            Toggle("只回答和标注", isOn: $p.guideOnly)
            Toggle("边说边打开应用", isOn: $p.early).disabled(p.guideOnly || p.conversation || !p.asr.provider.streaming)
            Toggle("朗读回答", isOn: $p.readAloud).disabled(!p.tts.ready && !p.readAloud)
        }
        Section("权限") { AccessRows(p: p) }
    }

    // Pick who does each job, then paste each key once.
    @ViewBuilder private var service: some View {
        let lanes = p.conversation ? [0, 1, 2, 3] : [0, 1, 2]
        let known = lanes.filter { p.routes[$0].provider != .custom }
        Section {
            ForEach([Channel.listen, .decide, .speak], id: \.self) { lane in
                Picker(lane.name, selection: Binding(get: { p.routes[lane.index].provider }, set: { p.choose(lane.index, $0) })) {
                    options(lane) { $0 }
                }.disabled(lane == .listen && p.conversation)
            }
            Picker(Channel.talk.name, selection: talk) {
                Text("关闭").tag(Provider?.none)
                Divider()
                options(.talk) { Provider?.some($0) }
            }
        }
        ForEach(lanes.filter { p.routes[$0].provider == .custom }, id: \.self) { i in
            Section(p.routes[i].channel.name) {
                if i == 1 { Picker("协议", selection: $p.routes[i].wire) { ForEach(Wire.allCases, id: \.self) { Text($0.rawValue).tag($0) } } }
                TextField("地址", text: address(i), prompt: Text(p.routes[i].wire == .generate ? "https://…/v1beta" : "https://…/v1"))
                TextField("模型", text: $p.routes[i].model)
                if i > 1 { TextField("音色", text: $p.routes[i].voice) }
                KeyRow(p: p, lane: i)
            }
        }
        if !known.isEmpty {
            Section("密钥") { ForEach(p.keyed(known), id: \.self) { KeyRow(p: p, lane: $0) } }
            Section {
                DisclosureGroup("模型") {
                    ForEach(known, id: \.self) { i in
                        // Grok reads aloud with its only voice model.
                        if i != 2 || p.tts.provider != .grok { TextField(p.routes[i].channel.name, text: $p.routes[i].model) }
                        if i > 1 { TextField(p.routes[i].channel.name + "音色", text: $p.routes[i].voice) }
                    }
                    if let i = known.first(where: { p.routes[$0].provider == .ali }) {
                        TextField("百炼工作空间", text: address(i), prompt: Text("可选"))
                    }
                }
            }
        }
    }
    // Domestic, international, then your own.
    @ViewBuilder private func options<T: Hashable>(_ lane: Channel, _ tag: @escaping (Provider) -> T) -> some View {
        let groups = Provider.groups.map { $0.filter { $0.supports(lane) } }.filter { !$0.isEmpty }
        ForEach(groups, id: \.self) { group in
            if group != groups.first { Divider() }
            ForEach(group, id: \.self) { Text($0.name).tag(tag($0)) }
        }
    }
    private var talk: Binding<Provider?> {
        Binding(get: { p.conversation ? p.routes[3].provider : nil }, set: { choice in
            if let choice { p.choose(3, choice) }
            p.conversation = choice != nil
        })
    }
    private func address(_ i: Int) -> Binding<String> {
        Binding(get: { p.routes[i].address }, set: { p.move(i, to: $0) })
    }

    @ViewBuilder private var history: some View {
        if !s.history.isEmpty {
            Section {
                ForEach(s.history) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.request).fontWeight(.semibold).lineLimit(2)
                            Spacer()
                            Text(item.time, style: .time).font(.callout).foregroundStyle(.tertiary)
                        }
                        Text(item.result).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        if !item.steps.isEmpty {
                            Text(item.steps.joined(separator: "  →  ")).font(.callout).foregroundStyle(.tertiary)
                        }
                    }.padding(.vertical, 4)
                }
            } footer: {
                Button("清空") { s.clearHistory() }.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    var body: some View {
        Form {
            switch page {
            case .general: general
            case .service: service
            case .history: history
            }
        }
        .formStyle(.grouped)
        .overlay { if page == .history && s.history.isEmpty { ContentUnavailableView("还没有记录", systemImage: "clock") } }
        .tint(scheme == .dark ? Color(white: 0.56) : Color(white: 0.16))
        .frame(width: Self.size.width, height: Self.size.height)
        .onChange(of: p.vision) { _, on in if on && !Access.screen.granted { Access.screen.request() } }
    }
}
