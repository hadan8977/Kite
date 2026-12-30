import Foundation
import KiteCore

@MainActor final class Talk {
    enum Event { case ready, began, heard(String), answer(String), audio(Data), act(String, String), over }
    private typealias JSON = Gateway.JSON
    private let route: Route
    private var wire: Wire { route.wire }
    private var line: Line?
    private var screen: Screen?
    private var changed: ContinuousClock.Instant?
    private var next = ContinuousClock.now
    private var frame: Task<Void, Error>?
    private var imageID: String?
    private var running = false, cut = false, resume = false
    private var pending = Set<String>()
    private var input: String?
    private var answer = ""

    init(_ route: Route) { self.route = route }

    private func setup(_ line: Line, _ rules: String) async throws {
        let lines = ["type":"string","description":"One action per line, in the form given in the instructions"]
        let parameters: JSON = ["type":"object","properties":["lines":lines],"required":["lines"]]
        var tool: JSON = ["name":"act","description":"Act on the Mac or point at things on it","parameters":parameters]
        let voice = route.voice
        if wire == .live {
            let config: JSON = ["responseModalities":["AUDIO"],"speechConfig":["voiceConfig":["prebuiltVoiceConfig":["voiceName":voice]]]]
            let setup: JSON = ["model":"models/" + route.model,"generationConfig":config,
                "systemInstruction":["parts":[["text":rules]]],"tools":[["functionDeclarations":[tool]]],
                "inputAudioTranscription":JSON(),"outputAudioTranscription":JSON(),"contextWindowCompression":["slidingWindow":JSON()]]
            return try await line.configure(setup)
        }
        let vad = ["type":"semantic_vad"]
        var settings: JSON = ["instructions":rules]
        if wire == .omni {
            settings["tools"] = [["type":"function","function":tool] as JSON]
            settings["voice"] = voice
            settings["modalities"] = ["text","audio"]
            settings["audio"] = ["input":["format":["type":"pcm","sample_rate":16000] as JSON],
                                 "output":["format":["type":"pcm","sample_rate":24000] as JSON]]
            settings["turn_detection"] = vad
            settings["input_audio_transcription"] = ["model":"qwen3-asr-flash-realtime"]
        } else {
            tool["type"] = "function"
            settings["tools"] = [tool]
            settings["tool_choice"] = "auto"
            var mic: JSON = ["format":["type":"audio/pcm","rate":route.rate] as JSON,
                             "transcription":["model":wire == .grok ? "grok-transcribe" : "gpt-transcribe"]]
            var speaker: JSON = ["format":["type":"audio/pcm","rate":24000] as JSON]
            if wire == .grok {
                settings["voice"] = voice
                settings["turn_detection"] = ["type":"server_vad"]
                settings["reasoning"] = ["effort":"none"]
            } else {
                settings["type"] = "realtime"
                mic["turn_detection"] = vad
                speaker["voice"] = voice
            }
            settings["audio"] = ["input":mic,"output":speaker]
        }
        try await line.configure(settings)
    }

    func close() {
        frame?.cancel()
        frame = nil
        line?.close()
        line = nil
    }

    func run(_ samples: Gateway.Samples, rules: String, screen: Screen?, event: @escaping @MainActor (Event) -> Void) async throws {
        let line = try Line(route)
        changed = nil; imageID = nil; next = .now
        running = false; cut = false
        drop()
        input = nil
        answer = ""
        self.line = line
        // Omni accepts frames only after its first successful audio send.
        self.screen = wire == .realtime || wire == .live ? screen : nil
        defer { close() }
        try await withTaskCancellationHandler {
            do { try await setup(line,rules) } catch is URLError { throw line.lost }
            let start = ContinuousClock.now
            event(.ready)
            // Cancelling a waiting AsyncStream iterator would finish the microphone across reconnects.
            Task {
                do {
                    for await (pcm,_) in samples {
                        guard self.line?.socket === line.socket else { return }
                        try await line.audio(pcm)
                        guard self.line?.socket === line.socket else { return }
                        if wire == .omni { self.screen = screen }
                        if (wire == .live || wire == .omni), ContinuousClock.now >= next {
                            scheduleFrame(line)
                        }
                    }
                    if self.line?.socket === line.socket { close() }
                } catch { line.close() }
            }
            while true {
                let row: JSON
                do {
                    row = try await line.receive()
                    if row["goAway"] != nil { throw URLError(.networkConnectionLost) }
                } catch {
                    try Task.checkCancellation()
                    guard self.line != nil else { return }
                    if start.duration(to:.now) > .seconds(5), error is URLError || line.socket.state != .running || line.socket.closeCode != .invalid {
                        throw URLError(.networkConnectionLost)
                    }
                    if error is URLError { throw line.lost }
                    throw error
                }
                if wire == .live { live(row,event) }
                else { try await receive(row,line,event) }
            }
        } onCancel: { line.close() }
    }

    func say(_ text: String) async throws {
        guard let line else { throw CancellationError() }
        cut = running
        if running { try await line.send(["type":"response.cancel"]) }
        drop()
        try await refresh(line)
        try await line.sendText(text)
    }

    func report(_ id: String, _ result: String) async throws {
        guard let line, pending.contains(id) else { return }
        try await refresh(line)
        guard pending.contains(id) else { return }
        if wire == .live {
            let response: JSON = ["id":id,"name":"act","response":["result":result]]
            try await line.send(["toolResponse":["functionResponses":[response]]])
        } else {
            try await line.send(["type":"conversation.item.create","item":["type":"function_call_output","call_id":id,"output":result]])
        }
        pending.remove(id)
        try await continueReply(line)
    }

    // The user moved on: results still under way no longer matter. A spoken approval keeps them.
    func drop() { pending.removeAll(); resume = false }

    // Even an instant result can arrive before the last parallel call.
    private func continueReply(_ line: Line) async throws {
        guard resume, !running, pending.isEmpty else { return }
        resume = false
        try await line.send(["type":"response.create"])
    }

    private func receive(_ row: JSON, _ line: Line, _ event: (Event) -> Void) async throws {
        let delta = row["delta"] as? String ?? ""
        switch row["type"] as? String {
        case "input_audio_buffer.speech_started":
            event(.began)
            cut = running
            if running && wire == .omni { try await line.send(["type":"response.cancel"]) }
            if wire == .realtime { scheduleFrame(line) }
        case "conversation.item.input_audio_transcription.completed":
            if let text = row["transcript"] as? String { event(.heard(text)) }
        case "response.created":
            running = true
            cut = false
            answer = ""
        case "response.done":
            running = false
            let status = (row["response"] as? JSON)?["status"] as? String
            if status == "failed" { throw line.lost }
            if status == "cancelled" { drop() }
            event(.over)
            try await continueReply(line)
        case _ where cut: break
        case "response.output_audio_transcript.delta","response.audio_transcript.delta":
            answer += delta
            event(.answer(answer))
        case "response.output_audio.delta","response.audio.delta":
            if let pcm = Data(base64Encoded:delta) { event(.audio(pcm)) }
        case "response.function_call_arguments.done":
            guard row["name"] as? String == "act", let id = row["call_id"] as? String,
                  let json = row["arguments"] as? String,
                  let args = try JSONSerialization.jsonObject(with:Data(json.utf8)) as? JSON,
                  let lines = args["lines"] as? String else { throw line.lost }
            running = true
            pending.insert(id)
            resume = true
            event(.act(id,lines))
        default: break
        }
    }

    private func live(_ row: JSON, _ event: (Event) -> Void) {
        let content = row["serverContent"] as? JSON ?? [:]
        let interrupted = content["interrupted"] as? Bool == true
        let transcription = content["inputTranscription"] as? JSON
        let words = transcription?["text"] as? String ?? ""
        if input == nil && (interrupted || (row["voiceActivity"] as? JSON)?["type"] as? String == "ACTIVITY_START" || !words.isEmpty) {
            input = ""
            answer = ""
            event(.began)
        }
        input?.append(words)
        if interrupted {
            answer = ""
            cut = true
            event(.over)
        }
        if let ids = (row["toolCallCancellation"] as? JSON)?["ids"] as? [String] { pending.subtract(ids) }
        let calls = (row["toolCall"] as? JSON)?["functionCalls"] as? [JSON] ?? []
        let done = content["turnComplete"] as? Bool == true
        if transcription?["finished"] as? Bool == true || content["modelTurn"] != nil || content["outputTranscription"] != nil || !calls.isEmpty || (done && !cut) {
            if let input, !input.isEmpty { event(.heard(input)) }
            input = nil
        }
        for call in calls {
            guard call["name"] as? String == "act", let id = call["id"] as? String,
                  let lines = (call["args"] as? JSON)?["lines"] as? String else { continue }
            pending.insert(id)
            event(.act(id,lines))
        }
        if let text = (content["outputTranscription"] as? JSON)?["text"] as? String {
            answer += text
            event(.answer(answer))
        }
        for part in (content["modelTurn"] as? JSON)?["parts"] as? [JSON] ?? [] {
            if let data = (part["inlineData"] as? JSON)?["data"] as? String, let pcm = Data(base64Encoded:data) {
                event(.audio(pcm))
            }
        }
        if done {
            if !cut { event(.over) }
            cut = false
            answer = ""
        }
    }

    private func refresh(_ line: Line) async throws {
        try await frame?.value
        scheduleFrame(line)
        try await frame?.value
    }

    private func scheduleFrame(_ line: Line) {
        guard frame == nil, let screen, screen.changed != changed else { return }
        frame = Task {
            defer { if self.line?.socket === line.socket { frame = nil } }
            try await Task.sleep(until:next,clock:.continuous)
            let stamp = screen.changed
            if wire != .realtime { next = .now.advanced(by:.seconds(1)) }
            let omni = wire == .omni
            guard let jpeg = try? await Desktop.capture(screen, width: omni ? 1280 : 1920, height: omni ? 720 : .infinity,
                                                       under: omni ? 189_999 : .max).jpeg, !jpeg.isEmpty else { return }
            do {
                switch wire {
                case .omni:
                    try await line.send(["type":"input_image_buffer.append","image":jpeg.base64EncodedString()])
                case .live:
                    try await line.send(["realtimeInput":["video":["mimeType":"image/jpeg","data":jpeg.base64EncodedString()]]])
                default:
                    if let imageID { try await line.send(["type":"conversation.item.delete","item_id":imageID]) }
                    let id = UUID().uuidString.replacingOccurrences(of:"-",with:"")
                    let image = ["type":"input_image","image_url":"data:image/jpeg;base64," + jpeg.base64EncodedString()]
                    try await line.send(["type":"conversation.item.create","item":["id":id,"type":"message","role":"user","content":[image]] as JSON])
                    imageID = id
                }
                changed = stamp
                if wire != .realtime { next = .now.advanced(by:.seconds(1)) }
            } catch { line.close(); throw error }
        }
    }
}
