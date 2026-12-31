import Foundation
import KiteCore
import zlib
import os

enum Gateway {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 14
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config, delegate: Direct(), delegateQueue: nil)
    }()

    fileprivate static func gunzip(_ bytes: Data) throws -> Data {
        var z = z_stream()
        let bad = Issue.hint("Couldn’t read the speech response")
        guard inflateInit2_(&z, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw bad }
        defer { inflateEnd(&z) }
        var output = Data(count: 1 << 20)
        try bytes.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            try output.withUnsafeMutableBytes { (target: UnsafeMutableRawBufferPointer) in
                z.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                z.avail_in = uInt(input.count)
                z.next_out = target.bindMemory(to: Bytef.self).baseAddress
                z.avail_out = uInt(target.count)
                guard inflate(&z, Z_FINISH) == Z_STREAM_END else { throw bad }
            }
        }
        output.count = Int(z.total_out)
        return output
    }

    typealias Samples = AsyncStream<(Data, Bool)>

    @MainActor static func check(_ route: Route) async throws {
        switch route.channel {
        case .listen:
            let silence = Samples { stream in
                stream.yield((Data(count: Int(route.rate)), true))
                stream.finish()
            }
            _ = try await listen(route: route, mac: nil, input: silence) { _ in }
        case .decide:
            var memory = Memory()
            memory.add(.user, "Hi")
            for try await word in think(route, rules: "Reply OK.", memory: memory, deep: false, checking: true) {
                if !word.isEmpty { return }
            }
            throw Issue.service("No response")
        case .speak:
            var heard = false
            try await read("Hi", route: route) { if $0.count >= 2 { heard = true } }
            guard heard else { throw Issue.hint("Read aloud was interrupted") }
        case .talk:
            try await Talk(route).check()
        case .judge:
            let hello = Question(id: "hello", ask: "Is this a greeting?", options: ["true": "a greeting", "false": "anything else"])
            guard try await judge(route, ["text": "Hi"], [hello])["hello"]?.isEmpty == false else { throw Issue.service("No response") }
        }
    }

    // A question to a decision model. It writes nothing: every option comes back with its odds. "true" and "false" make it a yes or a no, and "true" comes back.
    struct Question { let id: String, ask: String, options: KeyValuePairs<String, String> }
    static func judge(_ route: Route, _ state: [String: String], _ questions: [Question], session bill: UUID? = nil) async throws -> [String: [String: Double]] {
        let openAI = route.wire == .decisions, gemini = route.wire == .geminiDecisions, plain = openAI || gemini
        var asked = [(id: String, row: JSON)]()
        for q in questions {
            let options = q.options.map { ($0.key, $0.value) }, both = options.map(\.0) == ["true", "false"]
            var row: JSON = ["type": both ? openAI ? "predicate" : "noul" : "choice", "instructions": q.ask]
            if !openAI { row["criteria"] = Dictionary(uniqueKeysWithValues: options.map { (both && gemini ? $0.0 + "_description" : $0.0, $0.1) }) }
            else {
                row["name"] = q.id
                if both { row["instructions"] = q.ask + "\n\nYes: \(options[0].1)\nNo: \(options[1].1)" }
                else { row["choices"] = options.map { ["value": $0.0, "description": $0.1] } }
            }
            asked.append((q.id, row))
        }
        let facts: Any = plain ? String(decoding: try JSONSerialization.data(withJSONObject: state, options: .sortedKeys), as: UTF8.self) : state
        let body: JSON = ["model": route.model, plain ? "input" : "state": facts,
                          "questions": openAI ? asked.map(\.row) as Any : Dictionary(uniqueKeysWithValues: asked.map { ($0.id, $0.row) })]
        var request = try route.request(plain ? "decisions" : "systemone")
        // Late or incomplete it is no answer, and there is still time to ask the main model.
        request.timeoutInterval = 0.8
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        try check(response, name: route.lead)
        let answer = try JSONSerialization.jsonObject(with: data) as? JSON ?? [:]
        await Usage.book.add(Count(answer), model: route.model, session: bill, sent: request.httpBody?.count ?? 0)
        let named = (answer["answers"] as? [JSON] ?? []).compactMap { row in (row["name"] as? String).map { ($0, row) } }
        let odds: [String: [String: Double]] = (answer["answers"] as? [String: JSON] ?? Dictionary(named) { first, _ in first }).mapValues { row in
            if let yes = (row["noul"] ?? row["probability"]) as? Double { return ["true": yes] }
            let listed = (row["probabilities"] as? [JSON] ?? []).compactMap { odds in (odds["value"] as? String).map { ($0, odds["probability"] as? Double ?? 0) } }
            return row["probabilities"] as? [String: Double] ?? Dictionary(listed) { first, _ in first }
        }
        guard questions.allSatisfy({ odds[$0.id]?.isEmpty == false }) else { throw Issue.service("No answer from \(route.lead)") }
        return odds
    }

    static func refusal(_ name: String, _ code: Int) -> Issue {
        switch code {
        case 400: .service("Invalid API key or model for \(name)")
        case 401: .service("Invalid API key for \(name)")
        case 402: .service("Insufficient credits for \(name)")
        case 403: .service("API key lacks access to \(name)")
        case 404: .service("Model unavailable on \(name)")
        case 429: .service("Too many requests to \(name)")
        default: .service("Error \(code) from \(name)")
        }
    }
    static func check(_ response: URLResponse, name: String) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else { throw refusal(name, code) }
    }
    // Why a socket failed. The handshake answer or the closing words say more than the error does.
    static func explain(_ error: Error, _ socket: URLSessionWebSocketTask, name: String) -> Error {
        if Task.isCancelled { return CancellationError() }
        if let answer = socket.response as? HTTPURLResponse, answer.statusCode != 101 { return refusal(name, answer.statusCode) }
        guard let words = socket.closeReason.flatMap({ String(data: $0, encoding: .utf8) }), !words.isEmpty else { return error }
        return words.lowercased().contains("api key") ? refusal(name, 401) : Issue.service("Couldn’t connect to \(name)")
    }

    typealias JSON = [String:Any]
}

extension Line {
    func cancel() {
        if route.wire == .sauc { socket.cancel() } else { close() }
    }
    func transcript() async throws -> Speech.Transcript {
        guard case .data(let frame) = try await receiveMessage() else { throw Issue.hint("Couldn’t read the speech response") }
        return try Speech.decode(frame, gunzip: Gateway.gunzip)
    }
    func upload(_ samples: Gateway.Samples, ended: OSAllocatedUnfairLock<Bool>) -> Task<Void, Never> {
        Task {
            do {
                var index: Int32 = 2
                for await (pcm,last) in samples {
                    if route.wire == .sauc {
                        for offset in stride(from: 0, to: pcm.count, by: 640) {
                            try Task.checkCancellation()
                            let end = min(offset + 640, pcm.count)
                            let packet = Speech.packet(pcm.subdata(in: offset..<end), number: last && end == pcm.count ? -index : index)
                            try await socket.send(.data(packet))
                            index += 1
                        }
                    } else { try await audio(pcm) }
                }
                ended.withLock { $0 = true }
                switch route.wire {
                case .sauc: break
                case .live: try await send(["realtimeInput":["activityEnd":Gateway.JSON()]])
                case .stt: try await send(["type":"audio.done"])
                case .scribe: try await send(["message_type":"input_audio_chunk","audio_base_64":"","commit":true,"sample_rate":16000])
                default:
                    try await send(["type":"input_audio_buffer.commit"])
                    if route.wire == .qwenASR { try await send(["type":"session.finish"]) }
                }
                try await Task.sleep(for: route.wire == .sauc ? .seconds(5) : .seconds(6))
            } catch {}
            cancel()
        }
    }
}
