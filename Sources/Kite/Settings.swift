import SwiftUI

struct AccessRows: View {
    var body: some View {
        ForEach(Access.allCases, id: \.self) { access in
            // Permissions change in System Settings, so each row looks again every second while visible.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let granted = access.granted
                LabeledContent {
                    if granted {
                        Image(systemName: "checkmark").font(.label).foregroundStyle(.secondary).accessibilityLabel("Allowed")
                    } else {
                        Button("Allow") { access.request() }.accessibilityLabel("Allow \(access.name)")
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: access.symbol).frame(width: 20)
                        Text(access.name)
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
        let route = p.routes[lane], title: LocalizedStringKey = route.provider == .custom ? "API key" : "\(route.owner) API key"
        LabeledContent(title) {
            HStack(spacing: 12) {
                SecureField("", text: Binding(get: { p.routes[lane].key }, set: { p.setKey(lane, $0) }), prompt: Text("Paste API key"))
                    .labelsHidden().textFieldStyle(.plain).multilineTextAlignment(.trailing).accessibilityLabel(title)
                if route.key.isEmpty, let page = route.console {
                    Link("Get key", destination: page).font(.label).foregroundStyle(.primary)
                }
            }
        }
        .task(id: route.account) { await p.recall(lane) }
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
            let format: LocalizedStringKey = setup ? "Reasoning format" : "Format"
            Picker(format, selection: Binding(get: { route.wire }, set: { wire in
                if wire != route.wire { p.choose(i, wire == .mac ? .mac : .custom, format: wire) }
            })) {
                ForEach(lane.formats, id: \.self) { Text($0.name) }
            }
            if route.wire != .mac {
                TextField("Address", text: Binding(get: { route.endpoint }, set: { p.editEndpoint(i, $0) }),
                          prompt: route.wire.socket ? Text("wss://example.com") : Text("https://example.com/v1"), axis: .vertical)
                    .lineLimit(1...3).help(route.endpoint)
                if route.provider == .ali {
                    TextField("Workspace", text: Binding(get: { route.address }, set: { p.move(i, to: $0) }), prompt: Text("Optional"))
                }
                KeyRow(p: p, lane: i)
                if route.wire != .tts {
                    HStack {
                        TextField("Model", text: $p.routes[i].model)
                        if ![.sauc,.sse,.seedTTS,.seed].contains(route.wire) {
                            ModelList(route: route, model: $p.routes[i].model).id(route.account + route.wire.rawValue)
                        }
                    }
                }
                if lane == .speak || lane == .talk { TextField("Voice", text: $p.routes[i].voice) }
            }
        }
    }
}

struct ShortcutRow: View {
    @ObservedObject var s: Session
    @FocusState private var focused: Bool
    var body: some View {
        let key = s.shortcut ?? .saved, listening = s.recorder == .listening
        HStack(spacing: 10) {
            if !listening && (s.shortcut == nil || s.recorder == .rejected) {
                (s.shortcut == nil ? Text("Shortcut unavailable") : Text("Couldn’t change shortcut")).foregroundStyle(.secondary)
            }
            Button {
                s.recorder = listening ? .idle : .listening
            } label: {
                (listening ? Text("Press keys…") : Text(key.label)).frame(minWidth: 64)
            }
            // The system rings it in its accent, and blue belongs to the logo.
            .focused($focused).focusEffectDisabled()
            .overlay { if focused || listening { Capsule().strokeBorder(.primary.opacity(0.45), lineWidth: 1.5).padding(-3) } }
            .accessibilityLabel("Show Kite shortcut")
            .accessibilityValue(listening ? Text("Press keys…") : Text(key.spoken))
        }
        .onDisappear { s.recorder = .idle }
    }
}

// Whether Kite sees the screen, and whether it goes on looking while nobody asks for anything.
struct SightRow: View {
    @ObservedObject var p: Preferences
    var body: some View {
        Picker("See the screen", selection: Binding(get: { p.vision ? p.watch ? 2 : 1 : 0 }, set: { p.watch = $0 != 1; p.vision = $0 > 0 })) {
            Text("Always").tag(2)
            Text("While working").tag(1)
            Text("Never").tag(0)
        }
    }
}

private struct UpdateRow: View {
    @ObservedObject var update: Update
    var body: some View {
        Toggle(isOn: $update.automatic) { Text("Update automatically") }
        LabeledContent("Version") { HStack(spacing: 10) { Text(Update.version).foregroundStyle(.secondary); Button("Check now") { update.check() }.disabled(!update.free) } }
    }
}

struct SettingsView: View {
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
            LabeledContent("Show") { ShortcutRow(s: s) }
            LabeledContent("Stop") { Access.control.granted ? Text("Esc Esc") : Text("⌥ Esc") }
        }
        Section {
            SightRow(p: p)
            Toggle("Answers and annotations only", isOn: $p.guideOnly)
            Toggle("Send and delete without asking", isOn: $p.trusting).disabled(p.guideOnly)
            Toggle("Act while I speak", isOn: $p.early).disabled(p.guideOnly || p.conversation || !p.asr.wire.streaming)
            Toggle("Read aloud", isOn: $p.readAloud).disabled(!p.tts.ready && !p.readAloud)
        }
        Section("Permissions") { AccessRows() }
        if let update = (NSApp.delegate as? App)?.update, update.available { Section { UpdateRow(update: update) } }
    }

    @ViewBuilder private var service: some View {
        HStack {
            Picker("Channel", selection: $lane) {
                ForEach(Channel.allCases, id: \.self) { Text($0.name) }
            }.pickerStyle(.segmented).labelsHidden()
            Spacer()

            Menu("Presets") {
                ForEach(Provider.groups, id: \.self) { group in
                    if group != Provider.groups.first { Divider() }
                    ForEach(group.filter { $0.supports(lane) }, id: \.self) { provider in
                        Button(provider.name) { p.choose(lane.index, provider) }
                    }
                }
            }.fixedSize()
        }
        if lane == .talk { Toggle("Live", isOn: $p.conversation) }
        ServiceForm(p: p, lane: lane).id(lane)
    }

    @ViewBuilder private var history: some View {
        if !s.notes.isEmpty {
            Section("Memories") {
                ForEach(s.notes, id: \.self) { note in
                    HStack {
                        Text(note).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { s.forget(note) } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless).controlSize(.small).accessibilityLabel("Forget")
                    }
                }
            }
        }
        if !s.history.isEmpty {
            Section {
                ForEach(s.history) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.request).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Text(item.time, style: .time).font(.callout).foregroundStyle(.tertiary)
                        }
                        Text(item.result).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        if !item.steps.isEmpty {
                            Text(item.steps.joined(separator: "  →  ")).font(.callout).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(.vertical, 4)
                }
            } footer: {
                Button("Clear All") { s.clearHistory() }.frame(maxWidth: .infinity, alignment: .trailing)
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
        .overlay { if page == .history && s.history.isEmpty && s.notes.isEmpty { ContentUnavailableView("No history yet", systemImage: "clock") } }
        .tint(scheme == .dark ? Color(white: 0.56) : Color(white: 0.16))
        .fixedSize(horizontal: false, vertical: page != .history)
        .frame(width: 540, height: page == .history ? 500 : nil)
        .onChange(of: p.vision) { _, on in s.syncScreen(); if on && !Access.screen.granted { Access.screen.request() } }
        .onChange(of: p.watch) { s.syncScreen() }
    }
}
