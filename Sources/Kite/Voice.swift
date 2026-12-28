import Foundation
import KiteCore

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
        if route.provider == .step { field("response_format","json") }
        body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8)
        body.append(wave(pcm))
        body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
        let (data,response) = try await session.upload(for:req,from:body)
        try check(response, name:route.provider.rawValue + "听写")
        struct Result: Decodable { let text: String }
        return try JSONDecoder().decode(Result.self,from:data).text
    }

    static func synthesize(_ route: Route, _ text: String) async throws -> Data {
        let mini = route.provider == .mini
        var req = try route.request(mini ? "t2a_v2" : "audio/speech")
        var body: [String:Any] = ["model":route.model, "input":text, "voice":route.voice, "response_format":"wav"]
        if route.provider == .silicon { body["sample_rate"] = 24000 }
        if mini {
            body = ["model":route.model,"text":text,"stream":false,"output_format":"hex",
                    "voice_setting":["voice_id":route.voice],"audio_setting":["format":"wav","sample_rate":24000] as [String:Any]]
        }
        req.httpBody = try JSONSerialization.data(withJSONObject:body)
        let (data,response) = try await session.data(for:req)
        try check(response, name:route.provider.rawValue + "朗读")
        guard mini else { return data }
        let json = try JSONSerialization.jsonObject(with:data) as? [String:Any]
        guard (json?["base_resp"] as? [String:Any])?["status_code"] as? Int == 0,
              let hex = (json?["data"] as? [String:Any])?["audio"] as? String, !hex.isEmpty else {
            throw Issue.service("MiniMax 朗读失败，请检查密钥、额度与音色")
        }
        var audio = Data(capacity:hex.utf8.count / 2)
        var bytes = hex.utf8[...]
        while bytes.count >= 2 {
            guard let byte = UInt8(String(decoding:bytes.prefix(2),as:UTF8.self),radix:16) else { throw Issue.hint("音频格式错误") }
            audio.append(byte); bytes.removeFirst(2)
        }
        return audio
    }

    static func qwen(_ route: Route, input: Samples? = nil, update: (@MainActor (Speech.Transcript) -> Void)? = nil,
                     text: String = "", output: (@MainActor (Data) -> Void)? = nil) async throws -> String {
        var url = URLComponents()
        url.scheme = "wss"; url.host = route.host; url.path = "/api-ws/v1/realtime"
        url.queryItems = [URLQueryItem(name:"model",value:route.model)]
        guard let endpoint = url.url else { throw Issue.service("请检查百炼工作空间") }
        var req = URLRequest(url:endpoint)
        req.setValue("Bearer " + route.key, forHTTPHeaderField:"Authorization")
        if input != nil { req.setValue("realtime=v1", forHTTPHeaderField:"OpenAI-Beta") }
        let socket = session.webSocketTask(with:req)
        socket.resume()
        defer { socket.cancel(with:.goingAway, reason:nil) }
        let issue = Issue.service("百炼\(route.channel.rawValue)失败，请检查密钥、模型和工作空间")
        func send(_ type: String, _ fields: [String:Any] = [:]) async throws {
            var row = fields
            row["type"] = type; row["event_id"] = UUID().uuidString
            try Task.checkCancellation()
            try await socket.send(.string(String(decoding:try JSONSerialization.data(withJSONObject:row),as:UTF8.self)))
        }
        return try await withTaskCancellationHandler {
            var sender: Task<Void,Never>?
            let timeout = Task { try await Task.sleep(for:.seconds(45)); socket.cancel() }
            defer { sender?.cancel(); timeout.cancel() }
            var played = false
            while true {
                guard case .string(let line) = try await socket.receive(),
                      let row = try JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any] else { throw issue }
                try Task.checkCancellation()
                switch row["type"] as? String {
                case "session.created":
                    let options: [String:Any] = input != nil
                        ? ["input_audio_format":"pcm","sample_rate":16000,"turn_detection":NSNull()]
                        : ["mode":"commit","voice":route.voice,"response_format":"pcm","sample_rate":24000]
                    try await send("session.update",["session":options])
                case "session.updated":
                    sender = Task {
                        do {
                            if let input {
                                for await (pcm,last) in input {
                                    try await send("input_audio_buffer.append",["audio":pcm.base64EncodedString()])
                                    if last { break }
                                }
                                try await send("input_audio_buffer.commit")
                            } else {
                                try await send("input_text_buffer.append",["text":text])
                                try await send("input_text_buffer.commit")
                            }
                            try await send("session.finish")
                            try await Task.sleep(for:.seconds(input == nil ? 30 : 6))
                            socket.cancel()
                        } catch { socket.cancel() }
                    }
                case "conversation.item.input_audio_transcription.text":
                    let stable = row["text"] as? String ?? ""
                    let partial = stable + (row["stash"] as? String ?? "")
                    await update?(.init(text:partial,final:false,stable:stable))
                case "conversation.item.input_audio_transcription.completed":
                    guard let phrase = row["transcript"] as? String else { throw issue }
                    return phrase
                case "response.audio.delta":
                    guard let delta = row["delta"] as? String, let bytes = Data(base64Encoded:delta) else { throw issue }
                    played = true
                    await output?(bytes)
                case "session.finished":
                    guard played else { throw issue }
                    return ""
                case "error","conversation.item.input_audio_transcription.failed": throw issue
                default: continue
                }
            }
        } onCancel: { socket.cancel() }
    }
}
