import Foundation

public enum Speech {
    public static func configuration() throws -> Data {
        let params: [String: Any] = [
            "user": ["uid": "kite"],
            "audio": ["format": "pcm", "codec": "raw", "rate": 16000, "bits": 16, "channel": 1] as [String: Any],
            "request": ["model_name": "bigmodel", "result_type": "full", "show_utterances": true,
                        "enable_itn": true, "enable_punc": true, "enable_nonstream": false,
                        "enable_accelerate_text": true, "end_window_size": 400] as [String: Any]
        ]
        return packet(try JSONSerialization.data(withJSONObject: params), number: 1, header: true)
    }

    public static func packet(_ data: Data, number: Int32, header: Bool = false) -> Data {
        var frame = Data([0x11, header ? 0x11 : (number < 0 ? 0x23 : 0x21), header ? 0x10 : 0, 0])
        withUnsafeBytes(of: number.bigEndian) { frame.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(data.count).bigEndian) { frame.append(contentsOf: $0) }
        frame.append(data)
        return frame
    }

    public typealias Transcript = (text: String, final: Bool, stable: String)

    public static func decode(_ frame: Data, gunzip: (Data) throws -> Data) throws -> Transcript {
        let bad = Issue.hint("Couldn’t read the speech response")
        guard frame.count >= 8, frame[0] >> 4 == 1 else { throw bad }
        let kind = frame[1] >> 4
        var offset = Int(frame[0] & 15) * 4
        guard kind == 15 || (kind == 9 && offset >= 4) else { throw bad }
        // Sequence (bit 0) and event (bit 2) each precede the size by one word.
        if kind == 9 { offset += (frame[1] & 5).nonzeroBitCount * 4 }
        guard offset + 4 <= frame.count else { throw bad }
        let number = frame.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        if kind == 15 { throw Issue.hint("Dictation returned \(Int(number))") }
        let size = Int(number)
        offset += 4
        guard size <= frame.count - offset else { throw bad }
        var bytes = frame.subdata(in: offset..<(offset + size))
        if frame[2] & 15 == 1 { bytes = try gunzip(bytes) }
        let json = bytes.isEmpty ? [:] : try JSONSerialization.jsonObject(with: bytes) as? [String: Any] ?? [:]
        if let code = json["code"] as? Int, code != 0 { throw Issue.hint("Speech service returned \(code)") }
        let data = (json["payload_msg"] as? [String: Any] ?? json)["result"]
        let result = data as? [String: Any] ?? (data as? [[String: Any]])?.first
        let sentences = result?["utterances"] as? [[String: Any]] ?? []
        let stable = sentences.prefix { $0["definite"] as? Bool == true }.compactMap { $0["text"] as? String }.joined()
        return (text: result?["text"] as? String ?? "", final: frame[1] & 2 != 0, stable: stable)
    }

    public enum AudioChunk { case audio(Data), end, skip }
    public static func tts(_ line: String) throws -> AudioChunk {
        let row = try JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any]
        let code = row?["code"] as? Int ?? -1
        if code == 20000000 { return .end }
        if code == 45000010 { throw Issue.service("Invalid Doubao Speech API key") }
        guard code == 0 else { throw Issue.hint("Read aloud returned \(code)") }
        if let raw = row?["data"] as? String, let audio = Data(base64Encoded: raw), !audio.isEmpty { return .audio(audio) }
        return .skip
    }
}
