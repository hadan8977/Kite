import Foundation
import KiteCore
import os

// One JSON conversation over a socket. A refused key reads the same as it does over HTTP.
struct Line {
    let socket: URLSessionWebSocketTask
    let name: String
    let route: Route
    var lost: Issue { .service(name + "没有接通") }

    init(_ route: Route) throws {
        name = route.provider.lead + (route.channel == .talk ? "" : route.channel.name)
        self.route = route
        socket = Gateway.session.webSocketTask(with: try route.socket())
        socket.resume()
    }
    func close() { socket.cancel(with: .goingAway, reason: nil) }
    func send(_ row: Gateway.JSON) async throws {
        var row = row
        if [.qwenASR,.qwenTTS,.omni].contains(route.wire) { row["event_id"] = UUID().uuidString }
        try Task.checkCancellation()
        let text = String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self)
        do { try await socket.send(.string(text)) } catch { throw Gateway.explain(error, socket, name: name) }
    }
    func receive() async throws -> Gateway.JSON {
        let message: URLSessionWebSocketTask.Message
        do { message = try await socket.receive() } catch { throw Gateway.explain(error, socket, name: name) }
        try Task.checkCancellation()
        var data = Data()
        if case .data(let bytes) = message { data = bytes }
        if case .string(let text) = message { data = Data(text.utf8) }
        guard let row = try JSONSerialization.jsonObject(with: data) as? Gateway.JSON else { throw lost }
        let fault = row["error"].flatMap { $0 is NSNull ? nil : $0 }
        guard fault != nil || row["type"] as? String == "error" else { return row }
        let code = (fault as? Gateway.JSON)?["code"] as? String ?? row["message_type"] as? String ?? ""
        if code.contains("key") || code.contains("auth") { throw Gateway.refusal(name, 401) }
        if code.contains("quota") { throw Gateway.refusal(name, 402) }
        throw lost
    }
    func wait(for event: String) async throws {
        while true {
            let row = try await receive()
            if row["type"] as? String == event || row["message_type"] as? String == event || row[event] != nil { return }
        }
    }
    func configure(_ settings: Gateway.JSON) async throws {
        try await wait(for: "session.created")
        try await send(["type":"session.update","session":settings])
        try await wait(for: "session.updated")
    }
    func startLive(_ instructions: String? = nil) async throws {
        typealias JSON = Gateway.JSON
        var setup: JSON = ["model":"models/" + route.model,"generationConfig":["responseModalities":["TEXT"]],
                           "realtimeInputConfig":["automaticActivityDetection":["disabled":true]],"inputAudioTranscription":JSON()]
        if let instructions {
            setup["systemInstruction"] = ["parts":[["text":instructions]]]
            setup["generationConfig"] = ["responseModalities":["AUDIO"],
                "speechConfig":["voiceConfig":["prebuiltVoiceConfig":["voiceName":route.voice]]]] as JSON
            setup["outputAudioTranscription"] = JSON()
        }
        try await send(["setup":setup])
        try await wait(for: "setupComplete")
        try await send(["realtimeInput":["activityStart":JSON()]])
    }
    func upload(_ samples: Gateway.Samples, ended: OSAllocatedUnfairLock<Bool>? = nil) -> Task<Void, Never> {
        Task {
            do {
                for await (pcm,last) in samples {
                    try Task.checkCancellation()
                    switch route.wire {
                    case .live: try await send(["realtimeInput":["audio":["mimeType":"audio/pcm;rate=16000","data":pcm.base64EncodedString()]]])
                    case .stt: try await socket.send(.data(pcm))
                    case .scribe: try await send(["message_type":"input_audio_chunk","audio_base_64":pcm.base64EncodedString(),"commit":false,"sample_rate":16000])
                    default: try await send(["type":"input_audio_buffer.append","audio":pcm.base64EncodedString()])
                    }
                    if last { break }
                }
                ended?.withLock { $0 = true }
                switch route.wire {
                case .live: try await send(["realtimeInput":["activityEnd":Gateway.JSON()]])
                case .stt: try await send(["type":"audio.done"])
                case .scribe: try await send(["message_type":"input_audio_chunk","audio_base_64":"","commit":true,"sample_rate":16000])
                default:
                    try await send(["type":"input_audio_buffer.commit"])
                    if route.channel == .talk { try await send(["type":"response.create"]) }
                    if route.wire == .qwenASR { try await send(["type":"session.finish"]) }
                }
                if route.channel == .talk { return }
                try await Task.sleep(for:.seconds(6))
            } catch {}
            close()
        }
    }
}

extension Gateway {
    static func wave(_ pcm: Data) -> Data {
        var wav = Data("RIFF".utf8)
        func size(_ n: Int) { withUnsafeBytes(of: UInt32(n).littleEndian) { wav.append(contentsOf: $0) } }
        size(36 + pcm.count)
        wav.append(contentsOf: "WAVEfmt ".utf8)
        size(16)
        wav.append(contentsOf: [1,0,1,0])
        size(16000); size(32000)
        wav.append(contentsOf: [2,0,16,0])
        wav.append(contentsOf: "data".utf8)
        size(pcm.count)
        wav.append(pcm)
        return wav
    }

    static func transcribe(_ route: Route, _ input: Samples) async throws -> String {
        var pcm = Data()
        for await (bytes,last) in input {
            pcm.append(bytes)
            if last { break }
        }
        try Task.checkCancellation()
        var req = try route.request("audio/transcriptions")
        let boundary = UUID().uuidString
        req.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
        }
        field("model",route.model)
        body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8)
        body.append(wave(pcm))
        body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
        let (data,response) = try await session.upload(for:req,from:body)
        try check(response, name:route.provider.lead + "听写")
        struct Result: Decodable { let text: String }
        return try JSONDecoder().decode(Result.self,from:data).text
    }

    // Streaming dictation. Every service takes audio on a socket and sends text back. Only the words differ.
    static func dictate(_ route: Route, _ input: Samples, update: @escaping @MainActor (Speech.Transcript) -> Void) async throws -> String {
        let line = try Line(route), service = route.wire
        defer { line.close() }
        func show(_ text: String, stable: String = "") async { await update(.init(text: text, final: false, stable: stable)) }
        return try await withTaskCancellationHandler {
            switch service {
            case .qwenASR:
                try await line.configure(["input_audio_format":"pcm","sample_rate":16000,"turn_detection":NSNull()])
            case .realtime:
                var hearing: JSON = ["model":route.model]
                if route.preset { hearing["delay"] = "low" }
                let mic: JSON = ["format":["type":"audio/pcm","rate":route.rate] as JSON,"transcription":hearing,"turn_detection":NSNull()]
                try await line.configure(["type":"transcription","audio":["input":mic]])
            case .live: try await line.startLive()
            case .stt: try await line.wait(for: "transcript.created")
            default: try await line.wait(for: "session_started")
            }
            let ended = OSAllocatedUnfairLock(initialState: false)
            let sender = line.upload(input, ended: ended)
            defer { sender.cancel() }
            var text = "", settled = ""
            while true {
                let row: JSON
                do { row = try await line.receive() } catch {
                    try Task.checkCancellation()
                    if service == .live, !text.isEmpty, ended.withLock({ $0 }) { return text }
                    throw error
                }
                let words = row["text"] as? String ?? ""
                switch row["type"] as? String ?? row["message_type"] as? String {
                case "conversation.item.input_audio_transcription.text":
                    await show(words + (row["stash"] as? String ?? ""), stable: words)
                case "conversation.item.input_audio_transcription.delta":
                    text += row["delta"] as? String ?? ""
                    await show(text)
                case "partial_transcript": await show(words)
                case "transcript.partial":
                    if row["speech_final"] as? Bool == true { settled += words; text = "" }
                    else if row["is_final"] as? Bool == true { text += words }
                    else { await show(settled + text + words, stable: settled); continue }
                    await show(settled + text, stable: settled)
                case "conversation.item.input_audio_transcription.completed": return row["transcript"] as? String ?? ""
                case "committed_transcript","transcript.done": return words
                case "conversation.item.input_audio_transcription.failed": throw line.lost
                default:
                    guard let content = row["serverContent"] as? JSON else { continue }
                    if let open = (content["interimInputTranscription"] as? JSON)?["text"] as? String { await show(text + open) }
                    if let done = (content["inputTranscription"] as? JSON)?["text"] as? String {
                        text += done
                        await show(text)
                        // The text is complete once speech has ended. Don't hold the reply for a late goodbye.
                        if ended.withLock({ $0 }) { Task { try? await Task.sleep(for:.milliseconds(500)); line.close() } }
                    }
                    if content["turnComplete"] as? Bool == true { return text }
                }
            }
        } onCancel: { line.close() }
    }

    static func read(_ text: String, route: Route, output: @escaping @MainActor (Data) -> Void) async throws {
        try route.validate()
        let service = route.wire, broken = Issue.hint("朗读中断了")
        if service == .qwenTTS || service == .realtime { return try await recite(text, route, output) }
        var req: URLRequest
        let body: JSON
        switch service {
        case .sse:
            req = voiceRequest(route.endpoint, resource: route.model, key: route.key)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            body = ["req_params":["text":text,"speaker":route.voice,"audio_params":["format":"pcm","sample_rate":24000] as JSON] as JSON]
        case .interactions:
            req = try route.request("interactions")
            body = ["model":route.model,"input":text,"stream":true,"store":false,"response_format":["type":"audio"],
                    "generation_config":["speech_config":[["voice":route.voice]]]]
        case .tts:
            req = try route.request("tts")
            body = ["text":text,"voice_id":route.voice,"language":"auto","output_format":["codec":"pcm","sample_rate":24000] as JSON]
        case .eleven:
            req = try route.request("text-to-speech/\(route.voice)/stream")
            req.url?.append(queryItems: [URLQueryItem(name:"output_format",value:"pcm_24000")])
            body = ["text":text,"model_id":route.model]
        default:
            req = try route.request("audio/speech")
            body = ["model":route.model,"input":text,"voice":route.voice,"response_format":service == .wav ? "wav" : "pcm"]
        }
        req.httpBody = try JSONSerialization.data(withJSONObject:body)
        let (bytes,response) = try await session.bytes(for:req)
        try check(response, name:route.provider.lead + "朗读")
        if service == .sse {
            for try await line in bytes.lines {
                switch try Speech.tts(line) {
                case .audio(let pcm): await output(pcm)
                case .end: return
                case .skip: continue
                }
            }
            throw broken
        }
        if service == .interactions {
            var played = false
            for try await line in bytes.lines where line.hasPrefix("data:") {
                guard let row = try? JSONSerialization.jsonObject(with:Data(line.dropFirst(5).utf8)) as? JSON,
                      let delta = row["delta"] as? JSON, delta["type"] as? String == "audio",
                      let pcm = (delta["data"] as? String).flatMap({ Data(base64Encoded:$0) }) else { continue }
                await output(pcm)
                played = true
            }
            guard played else { throw broken }
            return
        }
        // Raw 24 kHz samples play as they arrive, a tenth of a second at a time. A custom service returns one WAV file.
        var audio = Data()
        for try await byte in bytes {
            audio.append(byte)
            if service != .wav && audio.count == 4800 { await output(audio); audio.removeAll(keepingCapacity:true) }
        }
        if audio.count > 1 { await output(audio) }
    }

    // Reading aloud over a socket. OpenAI's speech endpoint closes on 2027-01-06, and a realtime session replaces it.
    private static func recite(_ text: String, _ route: Route, _ output: @escaping @MainActor (Data) -> Void) async throws {
        let line = try Line(route), ai = route.wire == .realtime
        defer { line.close() }
        try await withTaskCancellationHandler {
            let timeout = Task { try await Task.sleep(for:.seconds(45)); line.close() }
            defer { timeout.cancel() }
            let settings: JSON = ai
                ? ["type":"realtime","output_modalities":["audio"],"instructions":"你是朗读器。逐字读出收到的文字，不回答，不增减。",
                   "audio":["output":["voice":route.voice,"format":["type":"audio/pcm","rate":24000] as JSON] as JSON]]
                : ["mode":"commit","voice":route.voice,"response_format":"pcm","sample_rate":24000]
            try await line.configure(settings)
            if ai {
                try await line.send(["type":"conversation.item.create","item":["type":"message","role":"user","content":[["type":"input_text","text":text]]] as JSON])
                try await line.send(["type":"response.create"])
            } else {
                try await line.send(["type":"input_text_buffer.append","text":text])
                try await line.send(["type":"input_text_buffer.commit"])
                try await line.send(["type":"session.finish"])
            }
            var played = false
            while true {
                let row = try await line.receive()
                switch row["type"] as? String {
                case "response.audio.delta","response.output_audio.delta":
                    guard let pcm = (row["delta"] as? String).flatMap({ Data(base64Encoded:$0) }) else { throw line.lost }
                    played = true
                    await output(pcm)
                case "response.done" where ai, "session.finished":
                    guard played else { throw line.lost }
                    return
                default: continue
                }
            }
        } onCancel: { line.close() }
    }
}
