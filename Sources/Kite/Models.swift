import SwiftUI
import KiteCore

extension Gateway {
    static func models(_ route: Route) async throws -> [String] {
        var url = try route.validate(listing: true)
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
            guard let endpoint = url.url else { throw Issue.service("Check the service address") }
            let req = route.authorizedRequest(endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
            let (bytes, response) = try await session.data(for: req)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 401: throw Issue.service("Check the API key")
            case 403: throw Issue.service("This API key can’t list models")
            case 404,405: throw Issue.service("No model list at this address")
            default: try check(response, name: String(localized: "the model list"))
            }
            let object = try JSONSerialization.jsonObject(with: bytes)
            let page = object as? JSON ?? [:], output = page["output"] as? JSON
            let rows = page["data"] ?? page["models"] ?? output?["models"] ?? object
            guard let items = rows as? [Any] else { throw Issue.service("Couldn’t read the model list") }
            for item in items {
                let row = item as? JSON ?? [:]
                let value = row["id"] ?? row["model_id"] ?? row["model"] ?? row["name"] ?? item
                guard var name = value as? String, !name.isEmpty else { continue }
                if name.hasPrefix("models/") && [.generate,.live,.interactions,.geminiDecisions].contains(route.wire) { name.removeFirst(7) }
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
        guard !names.isEmpty else { throw Issue.service("No models available") }
        return names.sorted()
    }
}

struct ModelList: View {
    let route: Route
    @Binding var model: String
    @State private var open = false
    @State private var search = ""
    @State private var result: Result<[String], Error>?

    var body: some View {
        Button("Choose") { search = ""; result = nil; open = true }
            .fixedSize().disabled(route.endpoint.isEmpty).accessibilityLabel("Get model list")
            .popover(isPresented: $open) {
                VStack {
                    switch result {
                    case .failure(let error)?: Text((error as? Issue)?.errorDescription ?? String(localized: "Couldn’t load models. Enter a model ID."))
                    case nil: ProgressView("Loading models").controlSize(.small)
                    case .success(let models)?:
                        TextField("Search models", text: $search).textFieldStyle(.roundedBorder)
                        let matches = models.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
                        if matches.isEmpty { Text("No matching models").foregroundStyle(.secondary) }
                        else {
                            List(matches, id: \.self) { id in
                                Button {
                                    model = id
                                    open = false
                                } label: {
                                    HStack {
                                        Text(id).fixedSize(horizontal: false, vertical: true)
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
                        result = .success(ids)
                    } catch where !Task.isCancelled {
                        result = .failure(error)
                    } catch {}
                }
            }
    }
}
