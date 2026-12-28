import Foundation
import KiteCore

extension Gateway {
    // A voice turn owns its socket. Closing it discards unplayed output at the provider boundary.
    enum Chunk { case heard(String), answer(String), audio(Data) }

    static func converse(_ route: Route, samples: Samples, context: String,
                         deliver: @escaping @MainActor (Chunk) throws -> Void) async throws {
        let line = try Line(route), service = route.provider, gemini = service == .gemini
        defer { line.close() }
        let rules = "你是 Kite，简短自然地用中文回答。只能语音问答，无法查看或操作桌面。操作请求请提示键入指令。用户要求停止时不要继续。"
        let instructions = rules + (context.isEmpty ? "" : "\n上一轮问答，仅供参考：\n" + context)
        try await withTaskCancellationHandler {
            let timeout = Task { try await Task.sleep(for:.seconds(65)); line.close() }
            defer { timeout.cancel() }
            if gemini {
                let config: JSON = ["responseModalities":["AUDIO"],
                    "speechConfig":["voiceConfig":["prebuiltVoiceConfig":["voiceName":route.voice]]]]
                let setup: JSON = ["model":"models/" + route.model,"generationConfig":config,
                    "systemInstruction":["parts":[["text":instructions]]],
                    "realtimeInputConfig":["automaticActivityDetection":["disabled":true]],
                    "inputAudioTranscription":JSON(),"outputAudioTranscription":JSON()]
                try await line.send(["setup":setup])
                try await line.wait(for: "setupComplete")
                try await line.send(["realtimeInput":["activityStart":JSON()]])
            } else {
                var settings: JSON = ["instructions":instructions]
                if service == .ali {
                    settings["voice"] = route.voice
                    settings["modalities"] = ["text","audio"]
                    settings["audio"] = ["input":["format":["type":"pcm","sample_rate":16000] as JSON],
                                         "output":["format":["type":"pcm","sample_rate":24000] as JSON]]
                    settings["turn_detection"] = NSNull()
                    settings["input_audio_transcription"] = ["model":"qwen3-asr-flash-realtime"]
                } else {
                    let grok = service == .grok
                    var mic: JSON = ["format":["type":"audio/pcm","rate":route.rate] as JSON,
                                     "transcription":["model":grok ? "grok-transcribe" : "gpt-transcribe"]]
                    var speaker: JSON = ["format":["type":"audio/pcm","rate":24000] as JSON]
                    if grok {
                        settings["voice"] = route.voice
                        settings["turn_detection"] = ["type":NSNull()]
                        settings["reasoning"] = ["effort":"none"]
                    } else {
                        settings["type"] = "realtime"
                        mic["turn_detection"] = NSNull()
                        speaker["voice"] = route.voice
                    }
                    settings["audio"] = ["input":mic,"output":speaker]
                }
                try await line.wait(for: "session.created")
                try await line.send(["type":"session.update","session":settings])
                try await line.wait(for: "session.updated")
            }
            let sender = Task {
                do {
                    for await (pcm,last) in samples {
                        let data = pcm.base64EncodedString()
                        if gemini { try await line.send(["realtimeInput":["audio":["mimeType":"audio/pcm;rate=16000","data":data]]]) }
                        else { try await line.send(["type":"input_audio_buffer.append","audio":data]) }
                        if last { break }
                    }
                    if gemini { try await line.send(["realtimeInput":["activityEnd":JSON()]]) }
                    else {
                        try await line.send(["type":"input_audio_buffer.commit"])
                        try await line.send(["type":"response.create"])
                    }
                } catch { line.close() }
            }
            defer { sender.cancel() }
            var input = "", answer = "", played = false
            while true {
                let row = try await line.receive()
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
                        if let state = (row["response"] as? JSON)?["status"] as? String, state != "completed" { throw line.lost }
                        done = true
                    default: break
                    }
                }
                if lastInput != input { try await deliver(.heard(input)) }
                if lastAnswer != answer { try await deliver(.answer(answer)) }
                for encoded in bytes {
                    guard let audio = Data(base64Encoded:encoded), !audio.isEmpty else { throw line.lost }
                    try await deliver(.audio(audio))
                    played = true
                }
                if done {
                    guard played || !answer.isEmpty else { throw line.lost }
                    // The transcript of the question is independent of response.done.
                    if !gemini && input.isEmpty {
                        let grace = Task { try await Task.sleep(for: .milliseconds(1500)); line.close() }
                        defer { grace.cancel() }
                        while let event = try? await line.receive() {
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
        } onCancel: { line.close() }
    }
}
