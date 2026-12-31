import Foundation
import NaturalLanguage
import os
import KiteCore

struct Memo {
    enum Role { case user, kite }
    let role: Role
    var text: String
    // What only this round needs: the clock, the pointer and the picture.
    var scene = "", images = [Data]()
    let time = Date()
}

// Everything said and done, as text. Recent rounds stay whole. Older ones fold into one running account that
// keeps the words, the notes and the names of what was touched, and drops screens and coordinates.
struct Memory {
    static let look = "New screen.", watching = look + " If what you are waiting for is not there yet, write only > wait 30. If it is, > say so first, then go on or > wait again. If something came up for someone else or about something else, > note it and > wait, never > say it."
    private(set) var memos: [Memo] = [], past = ""
    // What went by while nobody asked, one line each. It stays in memory and is never written to disk.
    private var seen = [String]()
    mutating func saw(_ text: String) { seen = (seen + [Date().formatted(date: .omitted, time: .shortened) + " " + text]).suffix(60) }
    var sights: String { seen.isEmpty ? "" : "What you saw earlier:\n" + seen.joined(separator: "\n") + "\n" }
    init(_ past: String = "") { self.past = past }

    // Models answer in the language of the screen or of these instructions unless the last thing they read names another.
    private var tongue = systemLanguages.first ?? "en"
    mutating func add(_ role: Memo.Role, _ text: String, scene: String = "", images: [Data] = []) {
        if text.hasPrefix("User: "), let spoken = Self.tongue(String(text.dropFirst(6))), Locale(identifier: spoken).language.languageCode != Locale(identifier: tongue).language.languageCode { tongue = spoken }
        let name = Locale(identifier: "en").localizedString(forIdentifier: tongue) ?? tongue
        memos.append(Memo(role: role, text: text, scene: scene.isEmpty ? "" : scene + "\nWrite every > say, every mark and what you > wait for in \(name).", images: images))
        // Two screens are enough. Pictures that were read stay, a dozen of them.
        var screens = 2, pictures = 12
        for i in memos.indices.reversed() where !memos[i].images.isEmpty {
            if memos[i].scene.isEmpty { memos[i].images = Array(memos[i].images.prefix(pictures)); pictures -= memos[i].images.count }
            else if screens > 0 { screens -= 1 }
            else { memos[i].images = []; memos[i].scene = "" }
        }
        if memos.count > 48 { fold(24) }
    }
    // The language of a whole sentence. "OK", a name or a number tells nothing, and a few English words do not make Chinese English.
    private static func tongue(_ words: String) -> String? {
        let signs = words.matches(of: #/[\p{Han}\p{Hiragana}\p{Katakana}]/#).count, others = words.split(separator: " ").filter { $0.contains(#/^\p{Latin}/#) }.count
        guard signs > 2 || words.split(separator: " ").count > 2 else { return nil }
        return NLLanguageRecognizer.dominantLanguage(for: signs >= others ? words.replacing(#/\p{Latin}+/#, with: " ") : words)?.rawValue
    }
    var said: String { memos.last { $0.role == .kite }?.text ?? "" }
    // The beginning of a sentence that has gone on since.
    mutating func outgrow(_ words: String) {
        if let i = memos.lastIndex(where: { $0.role == .user }), memos[i].text.hasPrefix("User: " + words) { memos[i].text = "Heard so far: " + words }
    }
    // Takes back a picture nobody would look at.
    mutating func blind() { if let i = memos.lastIndex(where: { !$0.images.isEmpty }) { memos[i].images = [] } }
    // Once looking is switched off, nothing seen before goes out either.
    mutating func forgetScreens() { seen = []; for i in memos.indices where !memos[i].scene.isEmpty { memos[i].scene = ""; memos[i].images = [] } }
    // Waiting again replaces the last wait, so an hour of watching costs no more than a minute.
    mutating func stillWaiting() {
        let i = memos.count - 4
        if i >= 0, [Self.look, Self.watching].contains(memos[i].text), memos[i + 1].text.hasPrefix("> wait") { memos.removeSubrange(i...i + 1) }
    }
    mutating func fold(_ keep: Int, limit: Int = 8000) {
        var lines = past.isEmpty ? [] : past.components(separatedBy: "\n"), did = [String]()
        func flush() { if !did.isEmpty { lines.append("You did: " + did.joined(separator: ", ")); did = [] } }
        for memo in memos.dropLast(keep) {
            if memo.role == .user {
                guard memo.text.hasPrefix("User: ") || memo.text.hasPrefix("(") else { continue }
                flush()
                lines.append(memo.time.formatted(.dateTime.month().day().hour().minute()) + " " + memo.text.replacingOccurrences(of: "\n", with: " "))
                continue
            }
            var reply = Lines()
            for line in reply.feed(memo.text, last: true) {
                guard let a = Action.parse(line) else { flush(); lines.append("You said: " + line); continue }
                switch a.verb {
                case .say: flush(); lines.append("You said: " + a.text)
                case .note: flush(); lines.append("You noted: " + a.text)
                case .wait, .think, .read, .done, .move, .scroll: break
                default: did.append(a.verb.rawValue + " " + a.text.prefix { $0 != "\n" }.prefix(60))
                }
            }
        }
        flush()
        memos = memos.suffix(keep)
        var size = lines.reduce(0) { $0 + $1.count + 1 }
        while size > limit { size -= lines.removeFirst().count + 1 }
        past = lines.joined(separator: "\n")
    }
    func summary(_ limit: Int) -> String { var copy = self; copy.fold(0, limit: limit); return copy.past }
    var turns: [Memo] { (past.isEmpty ? [] : [Memo(role: .user, text: "Earlier:\n" + past)]) + memos }
}

// The service would not look at this screen. The task can go on from another one.
struct Refused: Error {}

extension Gateway {
    private static func unwelcome(_ answer: String) -> Bool {
        let text = answer.lowercased()
        return ["inspection", "inappropriate", "content_filter", "content policy", "sensitive"].contains(where: text.contains)
    }
    private static func answer(to request: URLRequest) async throws -> (URLSession.AsyncBytes, URLResponse) {
        do { return try await session.bytes(for: request) }
        catch let error as URLError where [.networkConnectionLost, .timedOut, .cannotConnectToHost].contains(error.code) {
            try await Task.sleep(for: .seconds(1)); return try await session.bytes(for: request)
        }
    }
    static func think(_ route: Route, rules: String, memory: Memory, deep: Bool, session: UUID? = nil, checking: Bool = false) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { stream in
            let state = OSAllocatedUnfairLock(initialState: (ended: false, request: Optional<URLSessionTask>.none))
            let task = Task {
                var sent = rules.utf8.count, pictures = 0, received = 0, report: Count?
                do {
                    let wire = route.wire, gemini = wire == .generate
                    var turns: [(role: String, parts: [JSON])] = []
                    for memo in memory.turns {
                        let user = memo.role == .user
                        let role = user ? "user" : (gemini ? "model" : "assistant")
                        if (!gemini && wire != .messages) || turns.last?.role != role { turns.append((role, [])) }
                        let index = turns.count - 1
                        for image in memo.images {
                            let jpeg = image.base64EncodedString()
                            switch wire {
                            case .chat: turns[index].parts.append(["type":"image_url","image_url":["url":"data:image/jpeg;base64," + jpeg]])
                            case .responses: turns[index].parts.append(["type":"input_image","image_url":"data:image/jpeg;base64," + jpeg])
                            case .messages: turns[index].parts.append(["type":"image","source":["type":"base64","data":jpeg,"media_type":"image/jpeg"]])
                            case .generate: turns[index].parts.append(["inlineData":["mimeType":"image/jpeg","data":jpeg]])
                            default: break
                            }
                        }
                        let text = memo.scene.isEmpty ? memo.text : memo.text + "\n" + memo.scene
                        sent += text.utf8.count; pictures += memo.images.count
                        let type = wire == .responses ? (user ? "input_text" : "output_text") : "text"
                        turns[index].parts.append(gemini ? ["text":text] : ["type":type,"text":text])
                    }
                    let messages: [JSON] = turns.map { ["role":$0.role, gemini ? "parts" : "content":$0.parts] }
                    var (request, body): (URLRequest, JSON) = switch wire {
                    case .chat: (try route.request("chat/completions"), ["messages":[["role":"system","content":rules] as JSON] + messages])
                    case .responses: (try route.request("responses"), ["input":messages,"instructions":rules,"store":false])
                    case .messages: (try route.request("messages"), ["messages":messages,"system":rules,"max_tokens":32000])
                    case .generate where route.model.contains("/"): throw Issue.service("Invalid Gemini model name")
                    case .generate: (try route.request("models/\(route.model):streamGenerateContent"),
                                     ["systemInstruction":["parts":[["text":rules]]],"contents":messages])
                    default: throw Issue.service("Invalid address or model for \(route.lead)")
                    }
                    if gemini { request.url?.append(queryItems: [URLQueryItem(name:"alt", value:"sse")]) }
                    else {
                        body["model"] = route.model
                        body["stream"] = true
                    }

                    let host = route.host.lowercased()
                    switch host {
                    case _ where host == "aliyuncs.com" || host.hasSuffix(".aliyuncs.com"):
                        let glm = route.model.lowercased().contains("glm")
                        if wire == .responses && !glm {
                            body["reasoning"] = ["effort":deep ? "low" : "none"]
                        } else if wire == .chat || glm {
                            body["enable_thinking"] = deep
                            if deep && !glm { body["reasoning_effort"] = "low" }
                        }
                    case _ where host == "api.deepseek.com" || host == "volces.com" || host.hasSuffix(".volces.com"):
                        body["thinking"] = ["type":deep ? "enabled" : "disabled"]
                    case "api.moonshot.cn", "api.moonshot.ai":
                        body["reasoning_effort"] = "low"
                    case "generativelanguage.googleapis.com":
                        let effort = !deep && route.model == Provider.gemini.template(.decide)?.model ? "minimal" : "low"
                        if gemini { body["generationConfig"] = ["thinkingConfig":["thinkingLevel":effort]] }
                        else { body["reasoning_effort"] = effort }
                    case "api.openai.com":
                        let effort = !deep && route.model == Provider.ai.template(.decide)?.model ? "none" : "low"
                        if wire == .chat { body["reasoning_effort"] = effort }
                        else { body["reasoning"] = ["effort":effort] }
                    case "api.anthropic.com": body["output_config"] = ["effort":"low"]
                    case "api.grok.com", "api.x.ai", "openrouter.ai": body["reasoning"] = ["effort":"low"]
                    default: break
                    }

                    if wire == .chat { body["stream_options"] = ["include_usage":true] }
                    if deep { request.timeoutInterval = 40 }
                    request.httpBody = try JSONSerialization.data(withJSONObject:body)
                    var (bytes, response) = checking ? try await Gateway.session.bytes(for: request) : try await answer(to: request)
                    // Busy or briefly down. One more try costs a second and saves the whole task.
                    if !checking, [429, 500, 502, 503, 504].contains((response as? HTTPURLResponse)?.statusCode) {
                        bytes.task.cancel(); try await Task.sleep(for: .seconds(1)); (bytes, response) = try await answer(to: request)
                    }
                    let connection = bytes.task
                    defer { connection.cancel() }
                    state.withLock { $0.request = connection }
                    try Task.checkCancellation()
                    if (response as? HTTPURLResponse)?.statusCode == 400 {
                        var text = ""
                        for try await line in bytes.lines where text.count < 2000 { text += line }
                        if unwelcome(text) { throw Refused() }
                    }
                    try check(response, name:route.lead)
                    var cut = false, event = ""
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        if line.hasPrefix("event:") {
                            event = line.dropFirst(6).trimmingCharacters(in:.whitespaces)
                            continue
                        }
                        guard line.hasPrefix("data:") else { continue }
                        let data = line.dropFirst(5).trimmingCharacters(in:.whitespaces)
                        if data == "[DONE]" { break }
                        guard let row = try? JSONSerialization.jsonObject(with:Data(data.utf8)) as? JSON else { continue }
                        let type = row["type"] as? String ?? event
                        event = ""
                        if let count = Count(row) {
                            // Anthropic sends the input first, and what came out only at the end.
                            if type == "message_delta", report != nil { report?.output = count.output }
                            else { report = count; if type == "message_start" { report?.output = 0 } }
                        }
                        if row["error"] != nil && !(row["error"] is NSNull) || type == "error" || type == "response.failed" { throw unwelcome(data) ? Refused() : Issue.service("The model failed") }
                        // A reply that ran out of room ends in half a line, and half a file must not be saved.
                        let choice = (row["choices"] as? [JSON])?.first, candidate = (row["candidates"] as? [JSON])?.first
                        let ending = choice?["finish_reason"] ?? candidate?["finishReason"] ?? (row["delta"] as? JSON)?["stop_reason"]
                        if type == "response.incomplete" || ["length", "max_tokens", "MAX_TOKENS"].contains(ending as? String) { cut = true }
                        let text: String?
                        switch (wire, type) {
                        case (.chat, _): text = (choice?["delta"] as? JSON)?["content"] as? String
                        case (.responses, "response.output_text.delta"): text = row["delta"] as? String
                        case (.messages, "content_block_delta"): text = (row["delta"] as? JSON)?["text"] as? String
                        case (.generate, _):
                            let parts = (candidate?["content"] as? JSON)?["parts"] as? [JSON]
                            text = parts?.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
                        default: continue
                        }
                        if let text, !text.isEmpty {
                            received += text.utf8.count
                            if !state.withLock({ $0.ended }) { stream.yield(text) }
                            if checking { break }
                        }
                    }
                    guard received > 0 else { throw Issue.service("No response") }
                    if cut { throw Issue.hint("The reply was cut short. Try smaller steps.") }
                    stream.finish()
                } catch { stream.finish(throwing:error) }
                if !checking && (report != nil || received > 0 || Task.isCancelled) {
                    await Usage.book.add(report, model: route.model, session: session, sent: sent, pictures: pictures, received: received)
                }
            }
            stream.onTermination = { reason in
                guard case .cancelled = reason else { return }
                state.withLock { $0.ended = true }
                // The last useful line often comes just before the usage report.
                Task {
                    if !checking { try? await Task.sleep(for: .seconds(1)) }
                    task.cancel()
                    state.withLock { $0.request }?.cancel()
                }
            }
        }
    }
}
