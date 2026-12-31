import SwiftUI
import AVFoundation
import Security
import KiteCore

var systemLanguages: [String] {
    UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String] ?? ["en"]
}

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
    // Doubao's dictation once had a key of its own. It goes when the one that took its place does.
    static func key(_ account: String) -> String { let key = load(account); return key.isEmpty && account == Route(.speak).account ? load("Speech") : key }
    static func save(_ key: String, _ value: String) throws {
        var q = query(key)
        let bytes = [kSecValueData as String: Data(value.utf8)]
        var status = value.isEmpty ? SecItemDelete(q as CFDictionary) : SecItemUpdate(q as CFDictionary, bytes as CFDictionary)
        if status == errSecItemNotFound {
            if !value.isEmpty { q.merge(bytes) { _, new in new } }
            status = value.isEmpty ? errSecSuccess : SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Issue.hint("Couldn’t save to Keychain (\(Int(status)))") }
        if key == Route(.speak).account { SecItemDelete(query("Speech") as CFDictionary) }
    }
}

enum Appearance: String {
    case auto, light, dark

    @MainActor func apply() {
        switch self {
        case .auto: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor final class Preferences: ObservableObject {
    @AppStorage("appearance") var appearance: Appearance = .auto {
        didSet { appearance.apply() }
    }
    @Published var routes = Channel.allCases.map { Route($0, $0 == .listen ? .mac : .volc) }
    @AppStorage("conversation") var conversation = false
    @AppStorage("judging") var judging = false
    @AppStorage("input") var input = ""
    @AppStorage("guideOnly") var guideOnly = false
    @AppStorage("trusting") var trusting = false
    var actions: Int {
        get { guideOnly ? 0 : trusting ? 2 : 1 }
        set { guideOnly = newValue == 0; trusting = newValue == 2 }
    }
    @AppStorage("sight") var vision = true
    @AppStorage("watch") var watch = true
    @AppStorage("readAloud") var readAloud = false
    @AppStorage("early") var early = true
    // Chosen for Kite alone, here or in the system's own settings.
    var language: String {
        let own = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0)?["AppleLanguages"] as? [String] }
        return ["en", "zh-Hans"].first { own?.first?.hasPrefix($0) == true } ?? ""
    }
    // What a service said when it was last tried. Nothing means that it works.
    @Published var verdicts: [Route: String] = [:]
    private(set) var loadingKeys: Task<Void, Never>?
    private var vault: [String: String] = [:]
    private var changed = Set<String>()
    private var parked: [String: Route] = [:]

    var asr: Route { routes[0] }
    var brain: Route { routes[1] }
    var tts: Route { routes[2] }
    var microphone: Route { conversation ? routes[3] : asr }
    // The decision model, for small questions with few answers.
    var judge: Route? { judging && routes[4].ready ? routes[4] : nil }
    // The services that receive earlier turns as context.
    var minds: [Route] { [routes[1], routes[3]] }

    init() {
        guard !previewing else { return }
        let prefs = UserDefaults.standard
        if let data = prefs.data(forKey: "services") {
            let saved = Self.restore(data)
            routes = saved.routes
            if saved.removed.contains(.speak) { readAloud = false }
            if saved.removed.contains(.talk) { conversation = false }
        } else if let old = prefs.string(forKey: "model"), !old.isEmpty {
            routes[0] = Route(.listen, .volc)
            routes[1].model = old
        }
        let accounts = routes.filter { $0.wire != .mac }.map { ($0.channel.index, $0.account) }
        loadingKeys = Task {
            let keys = await Task.detached(priority: .userInitiated) { accounts.map { Vault.key($0.1) } }.value
            for ((i, account), key) in zip(accounts, keys) {
                guard vault[account] == nil else { continue }
                vault[account] = key
                if routes[i].account == account && routes[i].key.isEmpty { routes[i].key = key }
            }
            for i in routes.indices { borrow(i) }
            loadingKeys = nil
        }
    }

    // Retiring a preset must never redirect a recording or a screenshot to a different provider.
    static func restore(_ data: Data) -> (routes: [Route], removed: Set<Channel>) {
        enum Saved: Decodable {
            case route(Route), old([String: String])
            init(from decoder: Decoder) {
                if let route = try? Route(from: decoder) { self = .route(route) }
                else { self = .old((try? [String: String](from: decoder)) ?? [:]) }
            }
        }
        let endpoints = ["硅基流动":"api.siliconflow.cn/v1", "智谱":"open.bigmodel.cn/api/paas/v4",
                         "阶跃星辰":"api.stepfun.com/v1", "MiniMax":"api.minimax.cn/anthropic/v1", "Groq":"api.groq.com/openai/v1"]
        let saved = (try? JSONDecoder().decode([Saved].self, from: data)) ?? []
        var removed = Set<Channel>()
        var routes = Channel.allCases.map { channel -> Route in
            let item = saved.indices.contains(channel.index) ? saved[channel.index] : nil
            if channel == .judge && item == nil { return Route(.judge) }
            if case .route(var route)? = item, route.channel == channel, route.provider.supports(channel) {
                // Before 0.4.4 all audio routes stored the unused Chat default.
                if channel != .decide && route.wire == .chat { route.wire = Route(channel, route.provider).wire }
                if route.wire == .sse && route.model == "seed-tts-2.0" && route.voice == "zh_female_vv_uranus_bigtts" { return Route(.speak, .volc) }
                return route.provider == .ai && ["gpt-5-mini", "gpt-transcribe"].contains(route.model) ? Route(channel, .ai) : route
            }
            removed.insert(channel)
            if channel == .talk || channel == .judge { return Route(channel) }
            var route = Route(channel, .custom)
            guard case .old(let old)? = item, old["channel"] == channel.rawValue, let name = old["provider"],
                  let endpoint = endpoints[name], !(name == "MiniMax" && channel == .speak) else { return route }
            route.address = "https://" + endpoint
            route.model = old["model"] ?? ""
            route.voice = old["voice"] ?? ""
            if name == "MiniMax" { route.wire = .messages }
            return route
        }
        if saved.count == Channel.judge.index, let workspace = routes.first(where: { $0.provider == .ali }) {
            routes[4].address = workspace.address
        }
        return (routes, removed)
    }
    // Credentials belong to an address.
    private func borrow(_ i: Int) {
        guard routes[i].key.isEmpty, let lender = routes.first(where: { !$0.key.isEmpty && $0.shares(routes[i]) }) else { return }
        routes[i].key = lender.key
        vault[routes[i].account] = lender.key; changed.insert(routes[i].account)
    }
    func setKey(_ i: Int, _ value: String) {
        let route = routes[i]
        for j in routes.indices where j == i || routes[j].shares(route) { routes[j].key = value }
        for r in routes + parked.values where r.account == route.account || r.shares(route) {
            vault[r.account] = value
            changed.insert(r.account)
        }
    }
    func choose(_ i: Int, _ provider: Provider) {
        let old = routes[i]
        guard old.provider != provider else { return }
        var next = Route(old.channel, provider)
        // A service of one's own starts from what is on show, all but its address: a new key would be tried there at once.
        if provider == .custom && old.wire != .mac { next = old; next.address = ""; next.key = ""; next.provider = .custom }
        parked[old.slot] = old; parked[old.slot]?.key = ""
        next = parked[next.slot] ?? next
        if provider == .ali, let workspace = routes.first(where: { $0.provider == .ali }) { next.address = workspace.address }
        routes[i] = next
        borrow(i)
        if routes[i].key.isEmpty { routes[i].key = vault[routes[i].account] ?? "" } else { setKey(i, routes[i].key) }
    }
    func adopt(_ provider: Provider) {
        choose(1, provider)
        let shared = provider.template(.listen)?.wire.streaming == true && Route(.listen, provider).shares(brain)
        choose(0, shared ? provider : .mac)
        if provider == .custom { return }
        if provider.supports(.speak) { choose(2, provider) }
        else if tts.key.isEmpty { choose(2, Provider.groups[0].contains(provider) ? .volc : .eleven) }
    }
    func move(_ i: Int, to address: String) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard routes[i].address != address else { return }
        let provider = routes[i].provider
        for j in routes.indices where j == i || provider == .ali && routes[j].provider == .ali {
            routes[j].address = address
            routes[j].key = vault[routes[j].account] ?? ""
        }
        if provider == .ali { for j in routes.indices where routes[j].provider == .ali { borrow(j) } }
    }
    // Finds the key kept for a newly chosen service.
    func recall(_ i: Int) async {
        let account = routes[i].account
        guard !previewing, routes[i].key.isEmpty else { return }
        await loadingKeys?.value
        if vault[account] == nil {
            if !routes[i].address.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            let key = await Task.detached { Vault.key(account) }.value
            if vault[account] == nil { vault[account] = key }
        }
        guard !Task.isCancelled, routes[i].account == account, routes[i].key.isEmpty else { return }
        routes[i].key = vault[account] ?? ""
        for j in routes.indices { borrow(j) }
    }
    // Returns what went wrong, if anything did.
    @discardableResult func commit() -> LocalizedStringResource? {
        guard !previewing else { return nil }
        var failure: LocalizedStringResource?
        routes = routes.map(\.trimmed)
        verdicts = verdicts.filter { $0.value.isEmpty }
        for account in changed {
            do {
                let key = vault[account, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
                try Vault.save(account, key)
                vault[account] = key
                changed.remove(account)
            } catch { failure = (error as? Issue)?.message }
        }
        if let data = try? JSONEncoder().encode(routes) { UserDefaults.standard.set(data, forKey: "services") }
        return failure
    }
}

enum Access: String, CaseIterable {
    case voice = "麦克风", screen = "录屏", control = "辅助功能"
    var name: String {
        switch self {
        case .voice: String(localized: "Microphone")
        case .screen: String(localized: "Screen Recording")
        case .control: String(localized: "Accessibility")
        }
    }
    static var missing: [Access] { allCases.filter { !$0.granted } }
    var symbol: String { self == .voice ? "mic" : self == .screen ? "macwindow" : "cursorarrow" }
    var granted: Bool {
        guard !previewing else { return self == .voice }
        switch self {
        case .voice: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .screen: return CGPreflightScreenCaptureAccess()
        case .control: return AXIsProcessTrusted()
        }
    }
    // The system asks once. After that its own settings page is the only way.
    func request() {
        let asked = "asked" + rawValue, first = !UserDefaults.standard.bool(forKey: asked)
        UserDefaults.standard.set(true, forKey: asked)
        switch self {
        case .voice where AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        case .screen where first: _ = CGRequestScreenCaptureAccess()
        case .control where first: _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        default:
            let pane = self == .voice ? "Microphone" : self == .screen ? "ScreenCapture" : "Accessibility"
            let path = "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane
            if let url = URL(string: path) { NSWorkspace.shared.open(url) }
        }
    }
}
