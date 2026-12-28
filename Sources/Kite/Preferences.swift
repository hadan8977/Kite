import SwiftUI
import AVFoundation
import Security
import KiteCore

enum Vault {
    static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.kite.desktop",
         kSecAttrAccount as String: key]
    }
    static func load(_ key: String) -> String {
        var q = query(key)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let bytes = result as? Data else { return "" }
        return String(decoding: bytes, as: UTF8.self)
    }
    static func save(_ key: String, _ value: String) throws {
        var q = query(key)
        let bytes = [kSecValueData as String: Data(value.utf8)]
        var status: OSStatus
        if value.isEmpty {
            status = SecItemDelete(q as CFDictionary)
            if status == errSecItemNotFound { return }
        } else {
            status = SecItemUpdate(q as CFDictionary, bytes as CFDictionary)
            if status == errSecItemNotFound {
                q.merge(bytes) { _, new in new }
                status = SecItemAdd(q as CFDictionary, nil)
            }
        }
        guard status == errSecSuccess else { throw Issue.hint("钥匙串写入失败（\(status)）") }
    }
}

@MainActor final class Preferences: ObservableObject {
    var routes = Channel.allCases.map { Route($0) }
    private(set) var loadingKeys: Task<Void, Never>?
    @AppStorage("conversation") var conversation = false
    var asr: Route { routes[0] }
    var microphone: Route { conversation ? routes[3] : asr }
    var brain: Route { routes[1] }
    var tts: Route {
        var r = routes[2]
        if r.key.isEmpty && r.sharesSpeechKey(with:asr) { r.key = asr.key }
        return r
    }
    init() {
        guard !previewing else { return }
        let prefs = UserDefaults.standard
        if let data = prefs.data(forKey:"services"),
           let saved = try? JSONDecoder().decode([Route].self,from:data),
           saved.map(\.channel) == Channel.allCases { routes = saved }
        else if let old = prefs.string(forKey:"model"), !old.isEmpty { routes[1].model = old }
        let accounts = routes.map(\.account)
        loadingKeys = Task {
            let keys = await Task.detached(priority: .userInitiated) { accounts.map(Vault.load) }.value
            for i in routes.indices { routes[i].key = keys[i] }
            loadingKeys = nil
        }
    }
    @AppStorage("guideOnly") var guideOnly = false
    @AppStorage("vision") var vision = false
    @AppStorage("readAloud") var readAloud = false
    @AppStorage("early") var early = true
}

// Speech, decision and reply sit on one string. Realtime voice stands apart because it bypasses them.
struct RouteMap: View {
    struct Stop: Identifiable {
        let id: Channel
        let provider: String
        let ready: Bool
    }
    let stops: [Stop]
    let joined: [Bool]
    @Binding var lane: Channel
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast

    private struct Tap: ButtonStyle {
        let selected: Bool
        @State private var over = false
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(.primary.opacity(configuration.isPressed ? 0.12 : selected ? 0.07 : over ? 0.04 : 0),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
                .onHover { over = $0 }
        }
    }
    private func node(_ stop: Stop) -> some View {
        let side: CGFloat = stop.id == lane ? 13 : 9
        let faint = contrast == .increased ? 0.9 : 0.5
        return Circle().fill(.primary.opacity(stop.ready ? 1 : 0))
            .overlay { Circle().strokeBorder(.primary.opacity(stop.ready ? 1 : faint), lineWidth: 1.6) }
            .frame(width: side, height: side).frame(height: 14)
    }
    private var string: some View {
        GeometryReader { geo in
            let step = geo.size.width / CGFloat(max(1, stops.count))
            ForEach(joined.indices, id: \.self) { i in
                Path { p in
                    p.move(to: CGPoint(x: step*(CGFloat(i)+0.5) + 12, y: 15))
                    p.addLine(to: CGPoint(x: step*(CGFloat(i)+1.5) - 12, y: 15))
                }.stroke(.primary.opacity(joined[i] ? 1 : contrast == .increased ? 0.8 : 0.35),
                         style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: joined[i] ? [] : [0.5, 5]))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    var body: some View {
        HStack(spacing: 0) {
            ForEach(stops) { stop in
                Button { lane = stop.id } label: {
                    VStack(spacing: 2) {
                        node(stop).padding(.bottom, 3)
                        Text(stop.id.rawValue).font(.system(size: 13, weight: stop.id == lane ? .semibold : .regular))
                        Text(stop.ready ? stop.provider : "未设置").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }.padding(.vertical, 8).frame(maxWidth: .infinity)
                }
                .buttonStyle(Tap(selected: stop.id == lane))
                .accessibilityLabel(stop.id.rawValue)
                .accessibilityValue(stop.provider + (stop.ready ? "，已设置" : "，未设置"))
                .accessibilityAddTraits(stop.id == lane ? .isSelected : [])
            }
        }
        .overlay { string }
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: lane)
        .accessibilityElement(children: .contain).accessibilityLabel("服务类型")
    }
}

struct SettingsView: View {
    static let size = CGSize(width: 468, height: 500)
    @ObservedObject var s: Session
    @State var page: Session.Page
    var dismiss: () -> Void
    @State private var routes = Channel.allCases.map { Route($0) }
    @State private var drafts: [String:Route] = [:]
    @State private var editedKeys: Set<String> = []
    @State private var ready = false
    @State private var lane: Channel = .listen
    @State private var error = ""
    @State private var mic = false
    @State private var screen = false
    @State private var control = false
    @State private var read = false
    @State private var talking = false
    @State private var early = false
    @State private var vision = false
    @State private var guide = false
    @Environment(\.colorScheme) private var scheme

    private var reusesSpeechKey: Bool { routes[2].sharesSpeechKey(with:routes[0]) && !routes[0].key.isEmpty }
    private var stops: [RouteMap.Stop] {
        routes.map { r in
            let keyed = !r.key.isEmpty || r.channel == .speak && reusesSpeechKey
            return .init(id: r.channel, provider: r.provider.rawValue, ready: keyed && (try? r.validate()) != nil)
        }
    }
    // A solid string means this stretch runs with the switches as they stand.
    private func joined(_ stops: [RouteMap.Stop]) -> [Bool] {
        [stops[0].ready && stops[1].ready && !talking, stops[1].ready && stops[2].ready && read]
    }

    func refresh() {
        guard !previewing else { return }
        mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        screen = CGPreflightScreenCaptureAccess()
        control = AXIsProcessTrusted()
    }

    func save() {
        do {
            let prefs = s.settings
            for i in routes.indices {
                if !editedKeys.contains(routes[i].account) && routes[i].key.isEmpty {
                    let old = prefs.routes[i]
                    routes[i].key = routes[i].account == old.account ? old.key : Vault.load(routes[i].account)
                }
                routes[i].key = routes[i].key.trimmingCharacters(in:.whitespacesAndNewlines)
                routes[i].model = routes[i].model.trimmingCharacters(in:.whitespacesAndNewlines)
                routes[i].voice = routes[i].voice.trimmingCharacters(in:.whitespacesAndNewlines)
                do { try routes[i].validate() }
                catch { page = .service; lane = routes[i].channel; throw error }
            }
            if talking && routes[3].key.isEmpty {
                page = .service; lane = .talk
                throw Issue.service("请填写实时对话密钥")
            }
            if read && routes[2].key.isEmpty && !reusesSpeechKey {
                page = .service; lane = .speak
                throw Issue.service("请填写朗读密钥，或关闭朗读")
            }
            for r in routes where editedKeys.contains(r.account) { try Vault.save(r.account,r.key) }
            if prefs.brain != routes[1] || prefs.routes[3] != routes[3] || prefs.conversation != talking {
                s.forgetContext()
            }
            prefs.conversation = talking
            UserDefaults.standard.set(try JSONEncoder().encode(routes),forKey:"services")
            prefs.routes = routes
            prefs.guideOnly = guide; prefs.early = early
            prefs.readAloud = read; prefs.vision = vision
            if s.phase == .failed { s.closeResult() }
            s.objectWillChange.send()
            s.layout()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func permission(_ title: String, _ reason: String, _ granted: Bool, _ anchor: String) -> some View {
        LabeledContent {
            if granted { Label("已允许", systemImage: "checkmark").foregroundStyle(.secondary) }
            else {
                Button("设置…") {
                    if anchor == "Microphone", AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                        AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { refresh() } }
                    } else if anchor == "Accessibility" && !UserDefaults.standard.bool(forKey: "requestedAX") {
                        UserDefaults.standard.set(true, forKey: "requestedAX")
                        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)
                        refresh()
                    } else if anchor == "ScreenCapture" && !UserDefaults.standard.bool(forKey: "requestedScreen") {
                        UserDefaults.standard.set(true, forKey: "requestedScreen")
                        _ = CGRequestScreenCaptureAccess()
                        refresh()
                    } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + anchor) {
                        NSWorkspace.shared.open(url)
                    }
                }.accessibilityLabel("设置\(title)权限")
            }
        } label: { Text(title); Text(reason) }
    }

    @ViewBuilder private var services: some View {
        let i = lane.index
        let r = routes[i]
        let reusable = lane == .speak && reusesSpeechKey
        Section {
            if lane == .talk { Toggle("用麦克风直接对话",isOn:$talking) }
            if lane == .speak { Toggle("朗读回答",isOn:$read) }
            Picker("服务商",selection:Binding(get:{ r.provider },set:{ provider in
                drafts["\(i)\(r.provider.rawValue)"] = routes[i]
                routes[i] = drafts["\(i)\(provider.rawValue)"] ?? Route(r.channel,provider)
                error = ""
            })) {
                ForEach(Provider.allCases.filter { $0.supports(lane) },id:\.self) { provider in
                    Text(provider.rawValue).tag(provider)
                }
            }
            if lane == .decide && r.provider == .custom {
                Picker("协议",selection:$routes[i].wire) {
                    ForEach(Wire.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
            }
            if r.provider == .custom || r.provider == .ali {
                let custom = r.provider == .custom
                TextField(custom ? "接口地址" : "工作空间 ID",text:Binding(get:{ routes[i].address },set:{ value in
                    guard routes[i].address != value else { return }
                    routes[i].address = value
                    routes[i].key = ""
                    editedKeys.remove(routes[i].account)
                }),prompt:Text(custom ? (r.wire == .generate ? "https://…/v1beta" : "https://…/v1") : "可选 · 北京"))
            }
            SecureField("API Key", text:Binding(get:{ routes[i].key },set:{ value in
                editedKeys.insert(routes[i].account)
                routes[i].key = value
            }), prompt:Text(reusable ? "留空使用听写密钥" : "输入密钥"))
            .task(id: r.account) {
                guard ready, !previewing, r.key.isEmpty, !editedKeys.contains(r.account) else { return }
                if r.account == s.settings.routes[i].account {
                    routes[i].key = s.settings.routes[i].key
                    return
                }
                if r.provider == .custom || r.provider == .ali { try? await Task.sleep(for: .milliseconds(300)) }
                guard !Task.isCancelled else { return }
                let key = await Task.detached { Vault.load(r.account) }.value
                if !Task.isCancelled && routes[i].account == r.account && !editedKeys.contains(r.account) { routes[i].key = key }
            }
            TextField(r.provider == .volc && i != 1 ? "资源 ID" : "模型",text:$routes[i].model)
            if lane == .speak || lane == .talk { TextField("音色",text:$routes[i].voice) }
        } footer: {
            VStack(alignment:.leading,spacing:5) {
                Text(r.hint)
                if !r.host.isEmpty { Text(r.host).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                if r.provider == .volc {
                    Link(destination: URL(string: i == 1
                        ? "https://console.volcengine.com/ark/region:cn-beijing/apiKey"
                        : "https://console.volcengine.com/speech/app")!) {
                        Text(i == 1 ? "获取方舟密钥" : "获取语音密钥").underline()
                    }.foregroundStyle(.primary)
                }
            }
        }
    }

    @ViewBuilder private var sections: some View {
        switch page {
        case .general:
            Section {
                LabeledContent("唤起 Kite", value: s.shortcut ? "⌥ 空格" : "快捷键被占用，请用菜单栏")
                LabeledContent("停止当前任务", value: control ? "Esc" : "⌥ Esc")
                Toggle("仅指引", isOn: $guide)
            } footer: { Text(guide ? "可以回答和标注，不会打开应用或操作桌面。" : "点击、按键和输入前，每一步都由你确认。") }
            Section {
                Toggle("朗读回答", isOn: $read)
                Toggle("边说边打开应用", isOn: $early).disabled(guide || talking || !routes[0].streaming)
            } header: { Text("语音") } footer: { Text(talking ? "麦克风用于实时问答。键入指令可操作桌面，朗读开关只影响文字回复。" : routes[0].streaming ? "听清第一句后可提前打开应用。再次开口会中断上一轮。" : "整句听写在说完后执行。再次开口仍可中断上一轮。") }
        case .service: services
        case .access:
            Section {
                Toggle("共享前台窗口", isOn: $vision)
            } footer: { Text("每次提问和后续每一步的截图将发往\(routes[1].provider.rawValue)。语音发往\(routes[talking ? 3 : 0].provider.rawValue)，朗读文本发往\(routes[2].provider.rawValue)。") }
            Section {
                permission("麦克风", "使用语音时需要", mic, "Microphone")
                permission("录屏", "查看窗口时需要", screen, "ScreenCapture")
                permission("辅助功能", "桌面操作和全局按键接管", control, "Accessibility")
            } header: { Text("系统权限") } footer: { Text("修改权限后如系统提示，请重新打开 Kite。") }
        case .history:
            if s.history.isEmpty {
                ContentUnavailableView("还没有记录", systemImage: "clock", description: Text("本次会话结束时自动清空"))
            } else {
                Section {
                    ForEach(s.history) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(item.request).lineLimit(2).fontWeight(.medium)
                                Spacer()
                                Text(item.time, style: .time).foregroundStyle(.secondary)
                            }
                            Text(item.result).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            if !item.steps.isEmpty {
                                DisclosureGroup("\(item.steps.count) 步操作") { Text(item.steps.joined(separator: "\n")).foregroundStyle(.secondary) }
                            }
                        }.padding(.vertical, 3)
                    }
                } footer: { Button("清空记录与上下文", role: .destructive) { s.clearHistory() } }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("设置分类", selection: $page) {
                ForEach(Session.Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).padding(.horizontal, 22).padding(.vertical, 14)
            if page == .service {
                let route = stops
                RouteMap(stops: route, joined: joined(route), lane: $lane).padding(.horizontal, 20).disabled(!ready)
            }
            Form { sections }.formStyle(.grouped).id(page)
                .disabled(!ready)
                .tint(scheme == .dark ? Color(white: 0.56) : Color(white: 0.16))
            Divider()
            HStack {
                if error.isEmpty {
                    Text(page == .service ? "密钥保存在本机钥匙串" : "麦克风已关闭").font(.callout).foregroundStyle(.secondary)
                } else {
                    Label(error, systemImage: "exclamationmark.circle.fill").font(.callout.weight(.medium)).lineLimit(2)
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(PillStyle()).frame(width: 64)
                Button("完成", action: save).keyboardShortcut(.defaultAction)
                    .buttonStyle(PillStyle(solid: true)).frame(width: 64).disabled(!ready)
            }.padding(16)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .task {
            let prefs = s.settings
            await prefs.loadingKeys?.value
            routes = prefs.routes; lane = s.servicePage; vision = prefs.vision; talking = prefs.conversation
            guide = prefs.guideOnly; early = prefs.early; read = prefs.readAloud
            ready = true
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }
}
