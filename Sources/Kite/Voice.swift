import AVFoundation
import KiteCore
import Speech
import os

// One conversation over a socket. A refused key reads the same as it does over HTTP.
struct Line {
    let socket: URLSessionWebSocketTask
    let name: String
    let route: Route
    var lost: Issue { .service("Couldn’t connect to \(name)") }

    init(_ route: Route) throws {
        name = route.lead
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
    func receiveMessage() async throws -> URLSessionWebSocketTask.Message {
        do { return try await socket.receive() } catch { throw Gateway.explain(error, socket, name: name) }
    }
    func receive() async throws -> Gateway.JSON {
        let message = try await receiveMessage()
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
        if route.wire == .live {
            try await send(["setup":settings])
            return try await wait(for: "setupComplete")
        }
        try await wait(for: "session.created")
        try await send(["type":"session.update","session":settings])
        try await wait(for: "session.updated")
    }
    func sendText(_ text: String) async throws {
        switch route.wire {
        case .qwenTTS:
            try await send(["type":"input_text_buffer.append","text":text])
            try await send(["type":"input_text_buffer.commit"])
            try await send(["type":"session.finish"])
        default:
            let item: Gateway.JSON = ["type":"message","role":"user","content":[["type":"input_text","text":text]]]
            try await send(["type":"conversation.item.create","item":item])
            try await send(["type":"response.create"])
        }
    }
    func audio(_ pcm: Data) async throws {
        switch route.wire {
        case .live: try await send(["realtimeInput":["audio":["mimeType":"audio/pcm;rate=16000","data":pcm.base64EncodedString()]]])
        case .stt: try await socket.send(.data(pcm))
        case .scribe: try await send(["message_type":"input_audio_chunk","audio_base_64":pcm.base64EncodedString(),"commit":false,"sample_rate":16000])
        default: try await send(["type":"input_audio_buffer.append","audio":pcm.base64EncodedString()])
        }
    }
}

struct MacDictation {
    let input: AVAudioFormat
    private let locale: Locale
    private let format: AVAudioFormat

    init() async throws {
        let unavailable = Issue.service("Mac dictation unavailable")
        guard SpeechTranscriber.isAvailable else { throw unavailable }
        for language in Locale.preferredLanguages {
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else { continue }
            let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
            do {
                let request = try await AssetInventory.assetInstallationRequest(supporting: [module])
                try await request?.downloadAndInstall()
            } catch { throw Issue.service("Couldn’t install the dictation language") }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw unavailable }
            self.locale = locale
            self.format = format
            // Keep the gate in mono Int16 and let the tap do all resampling.
            input = format.channelCount == 1 && format.commonFormat == .pcmFormatInt16 ? format : Sound.pcm(format.sampleRate)
            return
        }
        throw Issue.service("Unsupported dictation language")
    }

    func listen(_ samples: Gateway.Samples, _ update: @escaping @MainActor (KiteCore.Speech.Transcript) -> Void) async throws -> String {
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let analyzer = SpeechAnalyzer(modules: [module])
        let failure = Issue.service("Mac dictation failed")
        let converter = input == format ? nil : AVAudioConverter(from: input, to: format)
        let audio = samples.map { (data, _) -> AnalyzerInput in
            let count = AVAudioFrameCount(data.count / 2)
            guard let pcm = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: count) else { throw failure }
            pcm.frameLength = count
            data.copyBytes(to: UnsafeMutableBufferPointer(start: pcm.int16ChannelData![0], count: Int(count)))
            if input == format { return AnalyzerInput(buffer: pcm) }
            guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { throw failure }
            try converter.convert(to: out, from: pcm)
            return AnalyzerInput(buffer: out)
        }
        // A final segment settles a prefix. Only the gate ends the utterance.
        async let words = module.results.reduce(into: "") { stable, result in
            try Task.checkCancellation()
            let text = stable + String(result.text.characters)
            if result.isFinal { stable = text }
            await update((text, false, stable))
        }
        do {
            guard let end = try await analyzer.analyzeSequence(audio) else { throw failure }
            try Task.checkCancellation()
            try await analyzer.finalizeAndFinish(through: end)
            return try await words
        } catch {
            await analyzer.cancelAndFinishNow()
            throw failure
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
        var req = try route.request("audio/transcriptions")
        let pcm = await input.reduce(into: Data()) { $0.append($1.0) }
        try Task.checkCancellation()
        let boundary = UUID().uuidString
        req.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\n\(route.model)\r\n".utf8)
        body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8)
        body.append(wave(pcm))
        body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
        let (data,response) = try await session.upload(for:req,from:body)
        try check(response, name:route.lead)
        struct Result: Decodable { let text: String }
        return try JSONDecoder().decode(Result.self,from:data).text
    }

    static func listen(route: Route, mac: MacDictation?, input: Samples, update: @escaping @MainActor (KiteCore.Speech.Transcript) -> Void) async throws -> String {
        if let mac { return try await mac.listen(input, update) }
        guard route.wire.streaming else { return try await transcribe(route, input) }
        let line = try Line(route), service = route.wire
        defer { line.close() }
        func show(_ text: String, stable: String = "") async { await update((text, false, stable)) }
        return try await withTaskCancellationHandler {
            switch service {
            case .sauc:
                do { try await line.socket.send(.data(try KiteCore.Speech.configuration())) }
                catch { throw explain(error, line.socket, name: line.name) }
                _ = try await line.transcript()
            case .qwenASR:
                try await line.configure(["input_audio_format":"pcm","sample_rate":16000,"turn_detection":NSNull()])
            case .realtime:
                var hearing: JSON = ["model":route.model]
                if route.preset { hearing["delay"] = "low" }
                let mic: JSON = ["format":["type":"audio/pcm","rate":route.rate] as JSON,"transcription":hearing,"turn_detection":NSNull()]
                try await line.configure(["type":"transcription","audio":["input":mic]])
            case .live:
                try await line.configure(["model":"models/" + route.model,"generationConfig":["responseModalities":["TEXT"]],
                    "realtimeInputConfig":["automaticActivityDetection":["disabled":true]],"inputAudioTranscription":JSON()])
                try await line.send(["realtimeInput":["activityStart":JSON()]])
            case .stt: try await line.wait(for: "transcript.created")
            default: try await line.wait(for: "session_started")
            }
            let ended = OSAllocatedUnfairLock(initialState: false)
            let sender = line.upload(input, ended: ended)
            defer { sender.cancel() }
            var text = "", settled = ""
            while true {
                if service == .sauc {
                    let result = try await line.transcript()
                    try Task.checkCancellation()
                    if !result.text.isEmpty { text = result.text; await update(result) }
                    if result.final { return text }
                    continue
                }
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
        } onCancel: { line.cancel() }
    }

    static func read(_ text: String, route: Route, output: @escaping @MainActor (Data) -> Void) async throws {
        let service = route.wire, broken = Issue.hint("Read aloud was interrupted")
        var req: URLRequest
        let body: JSON
        switch service {
        case .qwenTTS, .realtime: return try await recite(text, route, output)
        case .sse:
            req = try route.request()
            body = ["req_params":["text":text,"speaker":route.voice,"audio_params":["format":"pcm","sample_rate":24000] as JSON] as JSON]
        case .seedTTS:
            req = try route.request("text-to-speech/\(route.voice)/streaming")
            body = ["text":text,"model_id":route.model,"output_format":["format":"pcm","sample_rate":24000] as JSON]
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
        try check(response, name:route.lead)
        if service == .seedTTS {
            var played = false
            for try await line in bytes.lines {
                guard let row = try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? JSON else { continue }
                if row["event"] as? String == "error" { throw broken }
                if let pcm = (row["audio"] as? String).flatMap({ Data(base64Encoded:$0) }) { await output(pcm); played = true }
            }
            guard played else { throw broken }
            return
        }
        if service == .sse || service == .interactions {
            var played = false
            for try await line in bytes.lines where line.hasPrefix("data:") {
                if service == .sse {
                    switch try KiteCore.Speech.tts(line) {
                    case .audio(let pcm): await output(pcm)
                    case .end: return
                    case .skip: continue
                    }
                } else {
                    guard let row = try? JSONSerialization.jsonObject(with:Data(line.dropFirst(5).utf8)) as? JSON,
                          let delta = row["delta"] as? JSON, delta["type"] as? String == "audio",
                          let pcm = (delta["data"] as? String).flatMap({ Data(base64Encoded:$0) }) else { continue }
                    await output(pcm)
                    played = true
                }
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
                ? ["type":"realtime","output_modalities":["audio"],"instructions":"You read aloud. Say the text you receive word for word, in its language. Do not answer it, add nothing, leave nothing out.",
                   "audio":["output":["voice":route.voice,"format":["type":"audio/pcm","rate":24000] as JSON] as JSON]]
                : ["mode":"commit","voice":route.voice,"response_format":"pcm","sample_rate":24000]
            try await line.configure(settings)
            try await line.sendText(text)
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
