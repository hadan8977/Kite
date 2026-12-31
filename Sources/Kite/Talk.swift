import Foundation
import KiteCore

@MainActor final class Talk {
    // The voice only listens, talks and lets itself be interrupted. What has to be done goes to the reasoning model.
    enum Event { case ready, began, hearing(String), heard(String), answer(String), audio(Data), act(String), over }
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
    // Someone has spoken, or a result has come, so words are expected. Doubao also likes to speak up unasked, and then makes things up.
    private var due = false

    init(_ route: Route) { self.route = route }
    // Whether the screen may be sent right now.
    var looking: () -> Bool = { true }

    func check() async throws {
        let line = try Line(route)
        defer { line.close() }
        try await withTaskCancellationHandler {
            try await setup(line, "Listen.")
        } onCancel: { line.close() }
    }

    private func setup(_ line: Line, _ rules: String) async throws {
        let task = ["type":"string","description":"What the user said, word for word"]
        let parameters: JSON = ["type":"object","properties":["task":task],"required":["task"]]
        var tool: JSON = ["name":"act","description":"Does things on the Mac, points at things on the screen, works with files, keeps watch, remembers, and reports back. Not for questions you can answer yourself","parameters":parameters]
        let voice = route.voice
        if wire == .live {
            let config: JSON = ["responseModalities":["AUDIO"],"speechConfig":["voiceConfig":["prebuiltVoiceConfig":["voiceName":voice]]]]
            let setup: JSON = ["model":"models/" + route.model,"generationConfig":config,
                "systemInstruction":["parts":[["text":rules]]],"tools":[["functionDeclarations":[tool]]],
                "inputAudioTranscription":JSON(),"outputAudioTranscription":JSON(),"contextWindowCompression":["slidingWindow":JSON()]]
            return try await line.configure(setup)
        }
        if wire == .seed {
            tool["type"] = "function"
            let audio: JSON = ["input":["format":["type":"pcm","rate":16000] as JSON],
                               "output":["format":["type":"pcm_s16le","rate":24000] as JSON,"voice":voice] as JSON]
            try await line.send(["type":"session.create","session":["model":route.model,"instructions":rules,"audio":audio,"tools":[tool]] as JSON,
                                 "extension":["video":["frame_format":"JPEG","frame_rate":2] as JSON]])
            return try await line.wait(for:"session.created")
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

    // Words that began and never ended, an echo for one, must not hold the hands for good.
    private var pause: Task<Void, Never>?
    private func listening(_ event: @escaping @MainActor (Event) -> Void) {
        pause?.cancel()
        guard wire == .seed else { return }
        pause = Task { try? await Task.sleep(for:.seconds(5)); if !Task.isCancelled { event(.heard("")) } }
    }

    func close() {
        pause?.cancel()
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
        self.screen = wire == .grok || wire == .omni ? nil : screen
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
                        if [.live,.omni,.seed].contains(wire), ContinuousClock.now >= next {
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
                if wire == .live || row["type"] as? String == "response.done", let count = Count(row) {
                    Task { [model = route.model] in await Usage.book.add(count, model: model) }
                }
                if wire == .live { live(row,event) }
                else { try await receive(row,line,event) }
            }
        } onCancel: { line.close() }
    }

    // The user typed instead: whatever is being said ends here.
    func hush() async throws {
        drop()
        guard running, let line else { return }
        cut = true
        if wire != .live { try await line.send(["type":"response.cancel"]) }
    }

    // Answers every open request. False when none is waiting, so nobody will say it.
    func report(_ result: String) async throws -> Bool {
        guard let line, !pending.isEmpty else { return false }
        // What comes in meanwhile is not done yet.
        let done = pending
        try await refresh(line)
        let ids = pending.intersection(done)
        guard !ids.isEmpty else { return false }
        pending.subtract(ids)
        switch wire {
        case .live:
            let rows: [JSON] = ids.map { ["id":$0,"name":"act","response":["result":result]] }
            try await line.send(["toolResponse":["functionResponses":rows]])
        case .seed:
            let rows: [JSON] = ids.map { ["call_id":$0,"role":"tool","content":[["type":"input_text","text":result]]] }
            due = true
            try await line.send(["type":"conversation.item.create","items":rows])
        default:
            for id in ids { try await line.send(["type":"conversation.item.create","item":["type":"function_call_output","call_id":id,"output":result]]) }
        }
        try await continueReply(line)
        return true
    }

    // The user moved on: results still under way no longer matter. A spoken approval keeps them.
    func drop() { pending.removeAll(); resume = false }

    // Even an instant result can arrive before the last parallel call.
    private func continueReply(_ line: Line) async throws {
        guard resume, !running, pending.isEmpty else { return }
        resume = false
        try await line.send(["type":"response.create"])
    }

    private func receive(_ row: JSON, _ line: Line, _ event: @escaping @MainActor (Event) -> Void) async throws {
        let delta = row["delta"] as? String ?? ""
        switch row["type"] as? String {
        case "input_audio_buffer.speech_started","conversation.item.input_audio_transcription.started":
            event(.began); listening(event)
            cut = running
            if running && wire == .omni { try await line.send(["type":"response.cancel"]) }
            if wire == .realtime { scheduleFrame(line) }
        case "conversation.item.input_audio_transcription.completed":
            pause?.cancel()
            if let text = (row["transcript"] ?? row["text"]) as? String { due = due || !text.isEmpty; event(.heard(text)) }
        case "conversation.item.input_audio_transcription.failed": pause?.cancel(); event(.heard(""))
        case "conversation.item.input_audio_transcription.delta" where wire == .seed: due = due || !delta.isEmpty; event(.hearing(delta)); listening(event)
        // The server heard the user before the first word was written down.
        case "response.canceled":
            running = false
            if !cut { cut = true; event(.began) }
        case "response.created":
            running = true
            cut = wire == .seed && !due
            due = false
            answer = ""
            if cut { try await line.send(["type":"response.cancel"]) }
        case "response.done":
            running = false
            let status = (row["response"] as? JSON)?["status"] as? String
            if status == "failed" { throw line.lost }
            if status == "cancelled" { drop() }
            // A reply that only hands over a task is followed by the spoken one.
            if !resume { event(.over) }
            try await continueReply(line)
        case _ where cut: break
        case "response.output_audio_transcript.delta","response.audio_transcript.delta","response.output_text.delta":
            answer += delta
            event(.answer(answer))
        case "response.output_audio.delta","response.audio.delta":
            if let pcm = Data(base64Encoded:delta) { event(.audio(pcm)) }
        case "response.function_call_arguments.done":
            let tasks = (row["items"] as? [JSON] ?? [row]).compactMap { call -> String? in
                guard call["name"] as? String == "act", let id = call["call_id"] as? String,
                      let args = (call["arguments"] as? String).flatMap({ try? JSONSerialization.jsonObject(with:Data($0.utf8)) }) as? JSON,
                      let task = args["task"] as? String else { return nil }
                pending.insert(id)
                return task
            }
            guard !tasks.isEmpty else { throw line.lost }
            running = true
            resume = wire != .seed
            event(.act(tasks.joined(separator:"; ")))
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
                  let task = (call["args"] as? JSON)?["task"] as? String else { continue }
            pending.insert(id)
            event(.act(task))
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
        guard frame == nil, let screen, screen.changed != changed, looking() else { return }
        frame = Task {
            defer { if self.line?.socket === line.socket { frame = nil } }
            try await Task.sleep(until:next,clock:.continuous)
            guard looking() else { return }
            let stamp = screen.changed
            if wire != .realtime { next = .now.advanced(by:.seconds(1)) }
            let omni = wire == .omni || wire == .seed
            guard let jpeg = try? await Desktop.capture(screen, width: omni ? 1280 : 1920, height: omni ? 720 : .infinity,
                                                       under: omni ? 189_999 : .max).jpeg, !jpeg.isEmpty, looking() else { return }
            do {
                switch wire {
                case .omni, .seed:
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
