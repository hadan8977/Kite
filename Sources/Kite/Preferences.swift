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
    @Published var routes = Channel.allCases.map { Route($0) }
    @AppStorage("conversation") var conversation = false
    @AppStorage("guideOnly") var guideOnly = false
    @AppStorage("vision") var vision = false
    @AppStorage("readAloud") var readAloud = false
    @AppStorage("early") var early = true
    private(set) var loadingKeys: Task<Void, Never>?
    private var vault: [String: String] = [:]
    private var changed = Set<String>()
    private var parked: [String: Route] = [:]

    var asr: Route { routes[0] }
    var brain: Route { routes[1] }
    var tts: Route { routes[2] }
    var microphone: Route { conversation ? routes[3] : asr }
    // The services that receive earlier turns as context.
    var minds: [Route] { [routes[1], routes[3]] }

    init() {
        guard !previewing else { return }
        let prefs = UserDefaults.standard
        if let data = prefs.data(forKey: "services") {
            let saved = Self.restore(data)
            routes = saved.routes
            if saved.removed.contains(.decide) { vision = false }
            if saved.removed.contains(.speak) { readAloud = false }
            if saved.removed.contains(.talk) { conversation = false }
        } else if let old = prefs.string(forKey: "model"), !old.isEmpty { routes[1].model = old }
        let accounts = routes.map(\.account)
        loadingKeys = Task {
            let keys = await Task.detached(priority: .userInitiated) { accounts.map(Vault.load) }.value
            for i in routes.indices {
                guard vault[accounts[i]] == nil else { continue }
                vault[accounts[i]] = keys[i]
                if routes[i].account == accounts[i] && routes[i].key.isEmpty { routes[i].key = keys[i] }
            }
            for i in routes.indices { borrow(i) }
            loadingKeys = nil
        }
    }

    // Retiring a preset must never redirect a recording or a screenshot to a different provider.
    static func restore(_ data: Data) -> (routes: [Route], removed: Set<Channel>) {
        struct Saved: Decodable {
            let route: Route?
            let old: [String: String]
            init(from decoder: Decoder) {
                route = try? Route(from: decoder)
                old = route == nil ? (try? [String: String](from: decoder)) ?? [:] : [:]
            }
        }
        let endpoints = ["硅基流动":"api.siliconflow.cn/v1", "智谱":"open.bigmodel.cn/api/paas/v4",
                         "阶跃星辰":"api.stepfun.com/v1", "MiniMax":"api.minimax.cn/anthropic/v1", "Groq":"api.groq.com/openai/v1"]
        let saved = (try? JSONDecoder().decode([Saved].self, from: data)) ?? []
        var removed = Set<Channel>()
        let routes = Channel.allCases.map { channel -> Route in
            let item = saved.indices.contains(channel.index) ? saved[channel.index] : nil
            if var route = item?.route, route.channel == channel, route.provider.supports(channel) {
                // Before 0.4.4 all audio routes stored the unused Chat default.
                if channel != .decide && route.wire == .chat { route.wire = Route(channel, route.provider).wire }
                return route.provider == .ai && ["gpt-5-mini", "gpt-transcribe"].contains(route.model) ? Route(channel, .ai) : route
            }
            removed.insert(channel)
            if channel == .talk { return Route(.talk) }
            var route = Route(channel, .custom)
            guard let old = item?.old, old["channel"] == channel.rawValue, let name = old["provider"],
                  let endpoint = endpoints[name], !(name == "MiniMax" && channel == .speak) else { return route }
            route.address = "https://" + endpoint
            route.model = old["model"] ?? ""
            route.voice = old["voice"] ?? ""
            if name == "MiniMax" { route.wire = .messages }
            return route
        }
        return (routes, removed)
    }
    // Keep each template and manual format separate. Credentials belong to an address.
    private func borrow(_ i: Int) {
        guard routes[i].key.isEmpty, let lender = routes.first(where: { !$0.key.isEmpty && $0.shares(routes[i]) }) else { return }
        routes[i].key = lender.key
    }
    func setKey(_ i: Int, _ value: String) {
        let route = routes[i]
        for j in routes.indices where j == i || routes[j].shares(route) { routes[j].key = value }
        for r in routes + parked.values where r.account == route.account || r.shares(route) {
            vault[r.account] = value
            changed.insert(r.account)
        }
    }
    func choose(_ i: Int, _ provider: Provider, format: Wire? = nil) {
        var next = Route(routes[i].channel, provider)
        if let format { next.wire = format }
        if next.wire == .tts { next.model = "grok-tts" }
        var old = routes[i]
        guard old.slot != next.slot else { return }
        old.key = ""
        parked[old.slot] = old
        routes[i] = parked[next.slot] ?? next
        if i == 1 && !previewing { vision = false }
        borrow(i)
        if routes[i].key.isEmpty { routes[i].key = vault[routes[i].account] ?? "" }
    }
    func adopt(_ provider: Provider) {
        for i in 0...2 {
            if provider.supports(routes[i].channel) { choose(i, provider) }
            else if routes[i].key.isEmpty { choose(i, Provider.groups[0].contains(provider) ? .volc : .eleven) }
        }
    }
    func editEndpoint(_ i: Int, _ value: String) {
        let route = routes[i]
        guard route.endpoint != value else { return }
        if route.provider != .custom {
            choose(i, .custom, format: route.wire)
            routes[i].model = route.model
            routes[i].voice = route.voice
        }
        move(i, to: value)
    }
    func move(_ i: Int, to address: String) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard routes[i].address != address else { return }
        let provider = routes[i].provider
        for j in routes.indices where j == i || provider == .ali && routes[j].provider == .ali {
            routes[j].address = address
            routes[j].key = vault[routes[j].account] ?? ""
            if j == 1 && !previewing { vision = false }
        }
    }
    // Finds the key kept for a newly chosen service.
    func recall(_ i: Int) async {
        let account = routes[i].account
        guard !previewing, routes[i].key.isEmpty else { return }
        await loadingKeys?.value
        if vault[account] == nil {
            if !routes[i].address.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            let key = await Task.detached { Vault.load(account) }.value
            if vault[account] == nil { vault[account] = key }
        }
        guard !Task.isCancelled, routes[i].account == account, routes[i].key.isEmpty else { return }
        routes[i].key = vault[account] ?? ""
        for j in routes.indices { borrow(j) }
    }
    // Returns what went wrong, if anything did.
    @discardableResult func commit() -> String? {
        guard !previewing else { return nil }
        var failure: String?
        for i in routes.indices {
            for field in [\Route.key, \Route.model, \Route.voice, \Route.address] {
                routes[i][keyPath: field] = routes[i][keyPath: field].trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        for account in changed {
            do {
                let key = vault[account, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
                try Vault.save(account, key)
                vault[account] = key
                changed.remove(account)
            } catch { failure = error.localizedDescription }
        }
        if let data = try? JSONEncoder().encode(routes) { UserDefaults.standard.set(data, forKey: "services") }
        return failure
    }
}

enum Access: String, CaseIterable {
    case voice = "麦克风", screen = "录屏", control = "辅助功能"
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
        let pane: String
        switch self {
        case .voice:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
                return
            }
            pane = "Microphone"
        case .screen:
            if first { _ = CGRequestScreenCaptureAccess(); return }
            pane = "ScreenCapture"
        case .control:
            if first { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary); return }
            pane = "Accessibility"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) { NSWorkspace.shared.open(url) }
    }
}
