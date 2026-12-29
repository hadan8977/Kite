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
        let route = p.routes[lane], title = route.provider == .custom ? "密钥" : route.owner + " 密钥"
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

struct Templates: View {
    let lane: Channel
    let apply: (Provider) -> Void
    var body: some View {
        Menu("模板") {
            ForEach(Provider.groups, id: \.self) { group in
                if group != Provider.groups.first { Divider() }
                ForEach(group.filter { $0.supports(lane) }, id: \.self) { provider in
                    Button(provider.name) { apply(provider) }
                }
            }
        }.fixedSize()
    }
}

struct ServiceForm: View {
    @ObservedObject var p: Preferences
    let lane: Channel
    var setup = false
    private var i: Int { lane.index }
    private var route: Route { p.routes[i] }
    var body: some View {
        Section {
            Picker(setup ? "推理格式" : "格式", selection: Binding(get: { route.wire }, set: { wire in
                if wire != route.wire { p.choose(i, .custom, format: wire) }
            })) {
                ForEach(lane.formats, id: \.self) { Text($0.rawValue).tag($0) }
            }
            TextField("地址", text: Binding(get: { route.endpoint }, set: { p.editEndpoint(i, $0) }),
                      prompt: Text(route.wire.socket ? "wss://…" : "https://…/v1"), axis: .vertical)
                .lineLimit(1...3).help(route.endpoint)
            if route.provider == .ali {
                TextField("工作空间", text: Binding(get: { route.address }, set: { p.move(i, to: $0) }), prompt: Text("可选"))
            }
            KeyRow(p: p, lane: i)
            if route.wire != .tts {
                HStack {
                    TextField("模型", text: $p.routes[i].model)
                    if ![.sauc,.sse].contains(route.wire) {
                        ModelList(route: route, model: $p.routes[i].model).id(route.account + route.wire.rawValue)
                    }
                }
            }
            if lane == .speak || lane == .talk { TextField("音色", text: $p.routes[i].voice) }
        }
        if setup && !route.shares(p.asr) { Section { KeyRow(p: p, lane: 0) } }
    }
}

struct SettingsView: View {
    static let size = CGSize(width: 500, height: 500)
    @ObservedObject var s: Session
    @ObservedObject var p: Preferences
    let page: Session.Page
    @State private var lane: Channel
    @Environment(\.colorScheme) private var scheme
    init(s: Session, page: Session.Page, lane: Channel = .decide) {
        self.s = s; p = s.settings; self.page = page
        _lane = State(initialValue: lane)
    }

    @ViewBuilder private var general: some View {
        Section {
            LabeledContent("唤起", value: s.shortcut ? "⌥ 空格" : "菜单栏")
            LabeledContent("停止", value: Access.control.granted ? "Esc" : "⌥ Esc")
        }
        Section {
            Toggle(isOn: $p.vision) { Text("共享前台窗口"); Text("发送给\(p.brain.receiver)") }
            Toggle("只回答和标注", isOn: $p.guideOnly)
            Toggle("边说边打开应用", isOn: $p.early).disabled(p.guideOnly || p.conversation || !p.asr.wire.streaming)
            Toggle("朗读回答", isOn: $p.readAloud).disabled(!p.tts.ready && !p.readAloud)
        }
        Section("权限") { AccessRows(p: p) }
    }

    @ViewBuilder private var service: some View {
        HStack {
            Picker("用途", selection: $lane) {
                ForEach(Channel.allCases, id: \.self) { Text($0.name).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            Spacer()
            Templates(lane: lane) { p.choose(lane.index, $0) }
        }
        if lane == .talk { Toggle("实时对话", isOn: $p.conversation) }
        ServiceForm(p: p, lane: lane).id(lane)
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
