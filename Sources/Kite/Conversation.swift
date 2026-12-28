import Foundation
import KiteCore

extension Gateway {
    // A voice turn owns its socket. Closing it discards unplayed output at the provider boundary.
    enum Chunk { case heard(String), answer(String), audio(Data) }

    static func converse(_ route: Route, samples: Samples, context: String,
                         deliver: @escaping @MainActor (Chunk) throws -> Void) async throws {
        try route.validate()
        let gemini = route.provider == .gemini, step = route.provider == .step
        let issue = Issue.service("\(route.provider.rawValue) 实时对话失败，请检查密钥、模型和音色")
        var url = URLComponents()
        url.scheme = "wss"; url.host = route.host
        url.path = gemini ? "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent" : "/v1/realtime"
        if !gemini { url.queryItems = [URLQueryItem(name:"model",value:route.model)] }
        guard let endpoint = url.url else { throw issue }
        var req = URLRequest(url:endpoint)
        if gemini { req.setValue(route.key,forHTTPHeaderField:"x-goog-api-key") }
        else { req.setValue("Bearer " + route.key,forHTTPHeaderField:"Authorization") }
        let socket = session.webSocketTask(with:req)
        socket.resume()
        defer { socket.cancel(with:.goingAway,reason:nil) }
        func send(_ row: JSON) async throws {
            try Task.checkCancellation()
            try await socket.send(.string(String(decoding:try JSONSerialization.data(withJSONObject:row),as:UTF8.self)))
        }
        func receive() async throws -> JSON {
            let data: Data
            switch try await socket.receive() {
            case .data(let bytes): data = bytes
            case .string(let text): data = Data(text.utf8)
            @unknown default: throw issue
            }
            try Task.checkCancellation()
            guard let row = try JSONSerialization.jsonObject(with:data) as? JSON, row["error"] == nil else { throw issue }
            return row
        }
        let rules = "你是 Kite，简短自然地用中文回答。只能语音问答，无法查看或操作桌面。操作请求请提示键入指令。用户要求停止时不要继续。"
        let instructions = rules + (context.isEmpty ? "" : "\n上一轮问答，仅供参考：\n" + context)
        try await withTaskCancellationHandler {
            let timeout = Task { try await Task.sleep(for:.seconds(65)); socket.cancel() }
            defer { timeout.cancel() }
            if gemini {
                let config: JSON = ["responseModalities":["AUDIO"],
                    "speechConfig":["voiceConfig":["prebuiltVoiceConfig":["voiceName":route.voice]]]]
                let setup: JSON = ["model":"models/" + route.model,"generationConfig":config,
                    "systemInstruction":["parts":[["text":instructions]]],
                    "realtimeInputConfig":["automaticActivityDetection":["disabled":true]],
                    "inputAudioTranscription":JSON(),"outputAudioTranscription":JSON()]
                try await send(["setup":setup])
                guard try await receive()["setupComplete"] != nil else { throw issue }
                try await send(["realtimeInput":["activityStart":JSON()]])
            } else {
                guard try await receive()["type"] as? String == "session.created" else { throw issue }
                var settings: JSON = ["instructions":instructions]
                if step {
                    settings["voice"] = route.voice
                    settings["modalities"] = ["text","audio"]
                    settings["input_audio_format"] = "pcm16"; settings["output_audio_format"] = "pcm16"
                    settings["turn_detection"] = NSNull()
                } else {
                    settings["type"] = "realtime"
                    let format: JSON = ["type":"audio/pcm","rate":24000]
                    let mic: JSON = ["format":format,"turn_detection":NSNull(),"transcription":["model":"gpt-transcribe"]]
                    settings["audio"] = ["input":mic,"output":["voice":route.voice,"format":format] as JSON]
                }
                try await send(["type":"session.update","session":settings])
                guard try await receive()["type"] as? String == "session.updated" else { throw issue }
            }
            let sender = Task {
                do {
                    for await (pcm,last) in samples {
                        let data = pcm.base64EncodedString()
                        if gemini { try await send(["realtimeInput":["audio":["mimeType":"audio/pcm;rate=16000","data":data]]]) }
                        else { try await send(["type":"input_audio_buffer.append","audio":data]) }
                        if last { break }
                    }
                    if gemini { try await send(["realtimeInput":["activityEnd":JSON()]]) }
                    else {
                        try await send(["type":"input_audio_buffer.commit"])
                        try await send(["type":"response.create"])
                    }
                } catch { socket.cancel() }
            }
            defer { sender.cancel() }
            var input = "", answer = "", played = false
            while true {
                let row = try await receive()
                var done = false, bytes: [String] = []
                let lastInput = input, lastAnswer = answer
                if let event = row["serverContent"] as? JSON {
                    input += (event["inputTranscription"] as? JSON)?["text"] as? String ?? ""
                    answer += (event["outputTranscription"] as? JSON)?["text"] as? String ?? ""
                    let parts = (event["modelTurn"] as? JSON)?["parts"] as? [JSON] ?? []
                    bytes = parts.compactMap { ($0["inlineData"] as? JSON)?["data"] as? String }
                    done = event["turnComplete"] as? Bool == true
                } else {
                    let delta = row["delta"] as? String ?? ""
                    switch row["type"] as? String {
                    case "conversation.item.input_audio_transcription.completed": input = row["transcript"] as? String ?? ""
                    case "response.output_audio_transcript.delta","response.audio_transcript.delta": answer += delta
                    case "response.output_audio.delta","response.audio.delta": bytes = [delta]
                    case "response.done":
                        if let state = (row["response"] as? JSON)?["status"] as? String, state != "completed" { throw issue }
                        done = true
                    default: break
                    }
                }
                if lastInput != input { try await deliver(.heard(input)) }
                if lastAnswer != answer { try await deliver(.answer(answer)) }
                for encoded in bytes {
                    guard let audio = Data(base64Encoded:encoded), !audio.isEmpty else { throw issue }
                    try await deliver(.audio(audio))
                    played = true
                }
                if done {
                    guard played || !answer.isEmpty else { throw issue }
                    // OpenAI's input transcript is independent of response.done.
                    if route.provider == .ai && input.isEmpty {
                        let grace = Task { try await Task.sleep(for: .milliseconds(1500)); socket.cancel() }
                        defer { grace.cancel() }
                        while let event = try? await receive() {
                            let type = event["type"] as? String
                            if type == "conversation.item.input_audio_transcription.failed" { break }
                            if type == "conversation.item.input_audio_transcription.completed" {
                                if let text = event["transcript"] as? String { try await deliver(.heard(text)) }
                                break
                            }
                        }
                        try Task.checkCancellation()
                    }
                    return
                }
            }
        } onCancel: { socket.cancel() }
    }
}
