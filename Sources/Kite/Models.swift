import SwiftUI
import KiteCore

extension Gateway {
    static func models(_ route: Route, using client: URLSession = session) async throws -> [String] {
        try route.validate(listing: true)
        guard var url = URLComponents(string: route.endpoint) else { throw Issue.service("检查服务地址") }
        // Catalogs are HTTP resources on the same host. No guessed fallback hosts.
        url.scheme = "https"
        var path = url.path
        if path.hasSuffix("/") { path.removeLast() }
        if route.provider == .ali { path = "/api/v1" }
        else if route.wire.socket {
            switch route.wire {
            case .live where path.hasSuffix("BidiGenerateContent"): path = "/v1beta"
            case .scribe where path.hasSuffix("/speech-to-text/realtime"): path.removeLast("/speech-to-text/realtime".count)
            default: path = (path as NSString).deletingLastPathComponent
            }
        }
        if route.provider == .router && route.channel != .decide {
            path += route.channel == .listen ? "/audio/transcriptions" : "/audio/speech"
        }
        url.path = (path == "/" ? "" : path) + "/models"
        var names = Set<String>(), cursors = Set<String>()
        repeat {
            try Task.checkCancellation()
            guard let endpoint = url.url else { throw Issue.service("检查服务地址") }
            var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
            route.authorize(&req)
            let (bytes, response) = try await client.data(for: req)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 401: throw Issue.service("检查密钥")
            case 403: throw Issue.service("密钥没有读取模型的权限")
            case 404,405: throw Issue.service("该地址未提供模型列表")
            default: try check(response, name: "模型列表")
            }
            let object = try JSONSerialization.jsonObject(with: bytes)
            let page = object as? JSON ?? [:], output = page["output"] as? JSON
            let rows = page["data"] ?? page["models"] ?? output?["models"] ?? object
            guard let items = rows as? [Any] else { throw Issue.service("无法读取模型列表") }
            for item in items {
                let row = item as? JSON ?? [:]
                let value = row["id"] ?? row["model_id"] ?? row["model"] ?? row["name"] ?? item
                guard var name = value as? String, !name.isEmpty else { continue }
                if name.hasPrefix("models/") && [.generate,.live,.interactions].contains(route.wire) { name.removeFirst(7) }
                names.insert(name)
            }
            let cursor: URLQueryItem
            if let token = page["nextPageToken"] as? String, !token.isEmpty {
                cursor = .init(name: "pageToken", value: token)
            } else if page["has_more"] as? Bool == true, let id = page["last_id"] as? String {
                cursor = .init(name: route.wire == .messages ? "after_id" : "after", value: id)
            } else if let total = output?["total"] as? Int, total > 0, let n = output?["page_no"] as? Int,
                      let size = output?["page_size"] as? Int, size > 0, n <= (total - 1) / size {
                cursor = .init(name: "page_no", value: String(n + 1))
            } else { break }
            guard !items.isEmpty, cursors.insert(cursor.value ?? "").inserted else { break }
            url.queryItems = [cursor]
        } while true
        guard !names.isEmpty else { throw Issue.service("没有可用模型") }
        return names.sorted()
    }
}

struct ModelList: View {
    let route: Route
    @Binding var model: String
    @State private var open = false
    @State private var search = ""
    @State private var models = [String]()
    @State private var error = ""

    var body: some View {
        Button("选择…") { search = ""; models = []; error = ""; open = true }
            .fixedSize().disabled(route.endpoint.isEmpty).accessibilityLabel("获取模型列表")
            .popover(isPresented: $open) {
                VStack {
                    if !error.isEmpty {
                        Text(error)
                    } else if models.isEmpty {
                        ProgressView("正在获取模型").controlSize(.small)
                    } else {
                        TextField("搜索模型", text: $search).textFieldStyle(.roundedBorder)
                        let matches = models.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
                        if matches.isEmpty { Text("没有匹配的模型").foregroundStyle(.secondary) }
                        else {
                            List(matches, id: \.self) { id in
                                Button {
                                    model = id
                                    open = false
                                } label: {
                                    HStack {
                                        Text(id).lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                        if id == model { Image(systemName: "checkmark") }
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain).help(id)
                            }.listStyle(.plain).frame(height: min(256, CGFloat(matches.count) * 30 + 12))
                        }
                    }
                }
                .padding(12).frame(width: 320)
                .task {
                    do {
                        let ids = try await Gateway.models(route)
                        try Task.checkCancellation()
                        models = ids
                    } catch where !Task.isCancelled {
                        self.error = (error as? Issue)?.errorDescription ?? "获取失败，可手动填写"
                    } catch {}
                }
            }
    }
}
