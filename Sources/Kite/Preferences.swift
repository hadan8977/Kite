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
        if let data = prefs.data(forKey: "services"), let saved = Self.restore(data) { routes = saved }
        else if let old = prefs.string(forKey: "model"), !old.isEmpty { routes[1].model = old }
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

    // A lane whose service or model is gone starts over, and the others stay.
    static func restore(_ data: Data) -> [Route]? {
        struct Saved: Decodable { let route: Route?; init(from decoder: Decoder) { route = try? Route(from: decoder) } }
        guard let saved = try? JSONDecoder().decode([Saved].self, from: data), saved.count == Channel.allCases.count else { return nil }
        return zip(Channel.allCases, saved).map { channel, item in
            guard let route = item.route, route.channel == channel else { return Route(channel) }
            return route.provider == .ai && ["gpt-5-mini", "gpt-transcribe"].contains(route.model) ? Route(channel, .ai) : route
        }
    }
    // The first lane of each group that shares a key.
    func keyed(_ lanes: [Int]) -> [Int] {
        lanes.filter { i in !lanes.contains { $0 < i && routes[$0].shares(routes[i]) } }
    }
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
    func choose(_ i: Int, _ provider: Provider) {
        var old = routes[i]
        guard provider != old.provider else { return }
        old.key = ""
        parked["\(i)\(old.provider.rawValue)"] = old
        routes[i] = parked["\(i)\(provider.rawValue)"] ?? Route(old.channel, provider)
        if i == 1 && !previewing { vision = false }
        borrow(i)
        if routes[i].key.isEmpty { routes[i].key = vault[routes[i].account] ?? "" }
    }
    // One service for everything. A job it doesn't do keeps its service if that has a key, or takes a companion.
    func adopt(_ provider: Provider) {
        for i in 0...2 {
            if provider.supports(routes[i].channel) { choose(i, provider) }
            else if routes[i].key.isEmpty { choose(i, Provider.groups[0].contains(provider) ? .volc : .eleven) }
        }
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
