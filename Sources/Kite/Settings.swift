import SwiftUI
import Charts
import CoreAudio
import KiteCore

struct AccessRows: View {
    var rows = Access.allCases
    var body: some View {
        ForEach(rows, id: \.self) { access in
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

// The key, and whether it works. One real request answers that, once what was typed has rested for a second.
struct KeyRow: View {
    @ObservedObject var p: Preferences
    let lane: Channel
    var body: some View {
        let route = p.routes[lane.index], asked = route.trimmed, verdict = p.verdicts[asked]
        let open = asked.complete && verdict == nil ? asked : nil
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("API key") {
                HStack(spacing: 10) {
                    SecureField("API key", text: Binding(get: { p.routes[lane.index].key }, set: { p.setKey(lane.index, $0) }), prompt: Text("Paste API key"))
                        .labelsHidden().textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    if route.key.isEmpty, let page = route.console {
                        Link("Get key", destination: page).font(.label).foregroundStyle(.primary)
                    } else if asked.complete {
                        ZStack {
                            if verdict == nil { ProgressView().controlSize(.small).accessibilityLabel("Checking key").transition(.blurReplace) }
                            else if verdict == "" { Image(systemName: "checkmark").accessibilityLabel("Key verified").transition(.blurReplace) }
                            else {
                                Button { p.verdicts[asked] = nil } label: { Image(systemName: "arrow.clockwise") }
                                    .buttonStyle(.plain).accessibilityLabel("Try Again").help("Try Again").transition(.blurReplace)
                            }
                        }.font(.label).foregroundStyle(.secondary).frame(width: 16, height: 16).animation(.smooth, value: verdict)
                    }
                }
            }
            if let verdict, !verdict.isEmpty { Text(verdict).font(.callout).fixedSize(horizontal: false, vertical: true) }
        }
        .task(id: route.account) { await p.recall(lane.index) }
        .task(id: open) {
            guard let open, !previewing else { return }
            var verdict = ""
            do {
                try await Task.sleep(for: .seconds(1))
                try await Gateway.check(open)
            } catch { verdict = (error as? Issue)?.errorDescription ?? String(localized: "Couldn’t connect to \(open.lead)") }
            if !Task.isCancelled { p.verdicts[open] = verdict }
        }
    }
}

// A service, the same wherever one is chosen: whose it is, its key, and what else that choice needs.
struct ServiceRows: View {
    @ObservedObject var p: Preferences
    let lane: Channel
    var body: some View {
        let i = lane.index, route = p.routes[i]
        Picker("Provider", selection: Binding(get: { p.routes[i].provider }, set: { p.choose(i, $0) })) {
            ForEach(Provider.groups, id: \.self) { group in
                ForEach(group.filter { $0.supports(lane) }, id: \.self) { Text($0.name) }
                Divider()
            }
            Text(Provider.custom.name).tag(Provider.custom)
        }
        if route.provider == .custom {
            Picker("API format", selection: $p.routes[i].wire) {
                ForEach(lane.formats.filter { $0 != .mac }, id: \.self) { Text($0.name) }
            }
            TextField("Address", text: Binding(get: { p.routes[i].address }, set: { p.move(i, to: $0) }),
                      prompt: Text(verbatim: route.wire.socket ? "wss://" : "https://"), axis: .vertical).lineLimit(1...3)
        }
        if route.provider == .ali {
            TextField("Workspace", text: Binding(get: { p.routes[i].address }, set: { p.move(i, to: $0) }), prompt: Text("Optional"))
        }
        if route.provider != .mac {
            // A key belongs to an address.
            KeyRow(p: p, lane: lane).disabled(route.endpoint.isEmpty)
            if route.wire != .tts {
                HStack {
                    TextField("Model", text: $p.routes[i].model, prompt: Text("Required"))
                    if ![.sauc,.sse,.seedTTS,.seed].contains(route.wire) {
                        ModelList(route: route, model: $p.routes[i].model).id(route.account + route.wire.rawValue)
                    }
                }
            }
            if lane == .speak || lane == .talk { TextField("Voice ID", text: $p.routes[i].voice, prompt: Text("Required")) }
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
            // The system rings it in the user’s accent, which may be any colour.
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

private struct UsageChart: View {
    let data: Usage.Summary, today: Date, days: Int
    @State private var hover: Date?
    var body: some View {
        let calendar = Calendar.current, count = data.count
        let first = days == 0 ? calendar.startOfDay(for: data.hours.keys.min() ?? today) : calendar.date(byAdding: .day, value: 1 - days, to: today)!
        let span = calendar.dateComponents([.day], from: first, to: today).day! + 1
        let monthly = days == 0 && span > 60
        let unit: Calendar.Component = days == 1 ? .hour : monthly ? .month : .day
        let end = calendar.dateInterval(of: monthly ? .month : .day, for: today)!.end
        let start = calendar.dateInterval(of: unit, for: first)!.start
        let slots = calendar.dateComponents([unit], from: start, to: end).value(for: unit)!
        let width = min(0.6, CGFloat(slots) * 0.035)
        let format: Date.FormatStyle = days == 1 ? .dateTime.hour() : monthly ? .dateTime.month().year() : .dateTime.month().day()
        let bars = data.hours.reduce(into: [Date:Int]()) { bars, hour in
            bars[calendar.dateInterval(of: unit, for: hour.key)!.start, default: 0] += hour.value
        }
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text((hover.flatMap { bars[$0] } ?? count.total).formatted(.number.notation(.compactName).precision(.significantDigits(1...3))))
                    .font(.largeTitle.bold()).monospacedDigit()
                if let hover, bars[hover] != nil { Text(hover, format: format).foregroundStyle(.secondary) }
            }
            Text("\(count.input.formatted()) input (\(count.cached.formatted()) cached) · \(count.output.formatted()) output")
                .font(.callout).foregroundStyle(.secondary)
            Chart(bars.sorted { $0.key < $1.key }, id: \.key) { bar in
                BarMark(x: .value("Time", bar.key, unit: unit), y: .value("Tokens", bar.value), width: .ratio(width))
                    .foregroundStyle(KiteMark.blue).cornerRadius(4)
            }
            .chartXScale(domain: start...end)
            .chartXAxis {
                AxisMarks(values: .stride(by: unit, count: max(1, (slots + 4) / 5))) { _ in
                    AxisValueLabel(format: format).foregroundStyle(Color.secondary)
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Color.secondary.opacity(0.2))
                    if let n = value.as(Int.self) {
                        AxisValueLabel { Text(n.formatted(.number.notation(.compactName))) }.foregroundStyle(Color.secondary)
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        guard case .active(let point) = phase, let frame = proxy.plotFrame, geo[frame].contains(point),
                              let date = proxy.value(atX: point.x - geo[frame].minX, as: Date.self),
                              let slot = calendar.dateInterval(of: unit, for: date)
                        else { hover = nil; return }
                        hover = slot.start
                    }
                }
            }
            .frame(height: 122).padding(.top, 10)
        }.padding(.vertical, 4)
    }
}

struct SettingsView: View {
    @ObservedObject var s: Session
    @ObservedObject var p: Preferences
    let page: Session.Page
    @Environment(\.colorScheme) private var scheme
    private let fixture: Usage.Summary?
    @State private var missing: [Access]
    @State private var inputs: [(id: String, name: String)]
    @State private var days = 1
    @State private var usage = Usage.Summary()
    @State private var today = Calendar.current.startOfDay(for: .now)
    init(s: Session, page: Session.Page, missing: [Access] = Access.missing, usage: Usage.Summary? = nil) {
        self.s = s; p = s.settings; self.page = page
        fixture = usage
        _missing = State(initialValue: missing)
        _inputs = State(initialValue: page == .voice ? Sound.inputs() : [])
    }

    @ViewBuilder private var general: some View {
        // The screen needs no permission as long as Kite may not look at it.
        let rows = missing.filter { $0 != .screen || p.vision }
        if !rows.isEmpty { Section("Permissions") { AccessRows(rows: rows) } }
        Section {
            Picker("Language", selection: Binding(get: { p.language }, set: { (NSApp.delegate as? App)?.relaunch($0) })) {
                Text("Follow system").tag("")
                Divider()
                Text(verbatim: "English").tag("en")
                Text(verbatim: "简体中文").tag("zh-Hans")
            }
            Picker("Appearance", selection: $p.appearance) {
                Text("Follow system").tag(Appearance.auto)
                Text("Light").tag(Appearance.light)
                Text("Dark").tag(Appearance.dark)
            }.pickerStyle(.segmented)
        }
        Section {
            LabeledContent("Show Kite") { ShortcutRow(s: s) }
            LabeledContent("Stop") { missing.contains(.control) ? Text("⌥ Esc") : Text("Esc twice") }
        }
        Section {
            SightRow(p: p)
            Picker("Actions", selection: $p.actions) {
                Text("Explain only").tag(0)
                Text("Ask before sending, deleting or paying").tag(1)
                Text("Do everything without asking").tag(2)
            }
        }
        if let update = (NSApp.delegate as? App)?.update, update.available { Section { UpdateRow(update: update) } }
    }

    @ViewBuilder private var voice: some View {
        Section {
            // A microphone that is away gives its place to the system's, and takes it back when it returns.
            Picker("Microphone", selection: Binding(get: { inputs.contains { $0.id == p.input } ? p.input : "" }, set: { p.input = $0 })) {
                let current = try? AudioHardwareSystem.shared.defaultInputDevice?.name
                Text(verbatim: [String(localized: "Follow system"), current].compactMap(\.self).joined(separator: " · ")).tag("")
                Divider()
                ForEach(inputs, id: \.id) { Text($0.name) }
            }
            Picker("Mode", selection: $p.conversation) {
                Text("Standard").tag(false)
                Text("Live").tag(true)
            }.pickerStyle(.segmented)
        }
        if p.conversation { Section { ServiceRows(p: p, lane: .talk) } }
        else {
            Section("Dictation") {
                ServiceRows(p: p, lane: .listen)
                if p.asr.wire.streaming && !p.guideOnly { Toggle("Start before I finish", isOn: $p.early) }
            }
            Section {
                Toggle("Speak answers", isOn: $p.readAloud)
                if p.readAloud { ServiceRows(p: p, lane: .speak) }
            }
        }
    }

    private func list(_ title: LocalizedStringKey, clear: @escaping () -> Void, @ViewBuilder rows: () -> some View) -> some View {
        Section { rows() } header: { HStack { Text(title); Spacer(); Button("Clear", action: clear).controlSize(.small).font(.callout) } }
    }
    @ViewBuilder private var history: some View {
        if !s.history.isEmpty {
            list("History", clear: s.clearHistory) {
                ForEach(s.history) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.request).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Text(item.time, format: Calendar.current.isDateInToday(item.time) ? .dateTime.hour().minute() : .dateTime.month().day().hour().minute())
                                .font(.callout).foregroundStyle(.tertiary).fixedSize()
                        }
                        Text(item.result).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        if !item.steps.isEmpty {
                            Text(item.steps.joined(separator: "  →  ")).font(.callout).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(.vertical, 4)
                }
            }
        }
        if !s.notes.isEmpty {
            list("Memories", clear: { s.notes = [] }) {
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
    }

    @ViewBuilder private var statistics: some View {
        Picker("Usage", selection: $days) {
            Text("Today").tag(1); Text("7 Days").tag(7); Text("30 Days").tag(30); Text("All").tag(0)
        }.pickerStyle(.segmented).labelsHidden()
        if !usage.hours.isEmpty {
            Section { UsageChart(data: usage, today: today, days: days).id(days) }
            Section("Models") {
                ForEach(usage.models.sorted { $0.value > $1.value }, id: \.key) { model in
                    LabeledContent(model.key, value: model.value.formatted())
                }
            }
            Section("Sessions") {
                ForEach(usage.sessions) { item in
                    HStack(alignment: .firstTextBaseline) {
                        let title = item.title.isEmpty ? String(localized: "Watching and listening") : item.title
                        Text(title).fontWeight(.semibold).lineLimit(1).help(title)
                        if !item.id.isEmpty {
                            Text(item.time, format: days == 1 ? .dateTime.hour().minute() : .dateTime.month().day().hour().minute()).font(.callout).foregroundStyle(.tertiary).fixedSize()
                        }
                        Spacer()
                        Text(item.tokens.formatted()).foregroundStyle(.secondary).fixedSize()
                    }.padding(.vertical, 4)
                }
            }
        }
    }

    var body: some View {
        let scrolls = page == .history || page == .usage
        Form {
            switch page {
            case .general: general
            case .voice: voice
            case .model:
                Section { ServiceRows(p: p, lane: .decide) }
                Section {
                    Toggle("Decision model", isOn: $p.judging)
                    if p.judging { ServiceRows(p: p, lane: .judge) }
                }
            case .history: history
            case .usage: statistics
            }
        }
        .formStyle(.grouped)
        .overlay {
            if page == .history && s.history.isEmpty && s.notes.isEmpty { ContentUnavailableView("No history yet", systemImage: "clock") }
            if page == .usage && usage.hours.isEmpty { ContentUnavailableView("No usage yet", systemImage: "chart.bar").allowsHitTesting(false) }
        }
        // Permissions and microphones come and go outside Kite.
        .task {
            while !previewing, !Task.isCancelled {
                if page == .general { missing = Access.missing }
                if page == .voice { inputs = Sound.inputs() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task(id: days) {
            guard page == .usage else { return }
            while !Task.isCancelled {
                let calendar = Calendar.current
                let midnight = calendar.startOfDay(for: .now)
                let from = days == 0 ? Date.distantPast : calendar.date(byAdding: .day, value: 1 - days, to: midnight)!
                let result = if let fixture { fixture } else { await Usage.book.summary(since: from) }
                guard !Task.isCancelled else { return }
                today = midnight; usage = result
                if fixture != nil { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .tint(scheme == .dark ? Color(white: 0.56) : Color(white: 0.16))
        .fixedSize(horizontal: false, vertical: !scrolls)
        .frame(width: 540, height: scrolls ? 500 : nil)
        .onChange(of: p.vision) { _, on in s.syncScreen(); if on && !Access.screen.granted { Access.screen.request() } }
        .onChange(of: p.watch) { s.syncScreen() }
    }
}
