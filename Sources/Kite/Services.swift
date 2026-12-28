import Foundation
import KiteCore

enum Channel: String, CaseIterable, Codable {
    case listen = "听写", decide = "决策", speak = "朗读", talk = "实时对话"
    var name: String { self == .decide ? "思考" : rawValue }
    var index: Int { Self.allCases.firstIndex(of: self)! }
}

enum Wire: String, Codable, CaseIterable {
    case chat = "OpenAI Chat Completions", responses = "OpenAI Responses", messages = "Anthropic Messages", generate = "Gemini generateContent"
}

enum Provider: String, CaseIterable, Codable {
    case volc = "豆包", ali = "阿里云百炼", deep = "DeepSeek", kimi = "Kimi"
    case ai = "OpenAI", gemini = "Gemini", claude = "Anthropic", grok = "Grok", eleven = "ElevenLabs", router = "OpenRouter"
    case custom = "自定义兼容接口"
    static let groups: [[Provider]] = [[.volc, .ali, .deep, .kimi], [.ai, .gemini, .claude, .grok, .eleven, .router], [.custom]]

    // Base address, one model per channel, voice. An empty model means the service doesn't do that job.
    var defaults: (String, [String], String) {
        switch self {
        case .volc: return ("ark.cn-beijing.volces.com/api/v3", ["volc.seedasr.sauc.duration", "doubao-seed-2-2-turbo-261215", "seed-tts-2.0", ""], "zh_female_vv_uranus_bigtts")
        case .ali: return ("dashscope.aliyuncs.com/compatible-mode/v1", ["qwen3-asr-flash-realtime", "qwen3.7-plus", "qwen3-tts-flash-realtime", "qwen3.5-omni-flash-realtime"], "Cherry")
        case .deep: return ("api.deepseek.com", ["", "deepseek-flash", "", ""], "")
        case .kimi: return ("api.moonshot.cn/v1", ["", "kimi-k3.2-flash", "", ""], "")
        case .ai: return ("api.openai.com/v1", ["gpt-live-transcribe", "gpt-6.1-terra", "gpt-realtime-2.1-mini", "gpt-realtime-2.1"], "marin")
        case .gemini: return ("generativelanguage.googleapis.com/v1beta", ["gemini-transcribe-live-1", "gemini-helium", "gemini-3.8-flash-tts", "gemini-live-1"], "Kore")
        case .claude: return ("api.anthropic.com/v1", ["", "claude-opus-5-6", "", ""], "")
        case .grok: return ("api.grok.com/v1", ["grok-voice-transcribe-2.0", "grok-4.7", "grok-tts", "grok-voice-latest"], "eve")
        case .eleven: return ("api.elevenlabs.io/v1", ["scribe_v3_live", "", "eleven_flash_v2_5", ""], "JBFqnCBsd6RMkjVDRZzb")
        case .router: return ("openrouter.ai/api/v1", ["openai/gpt-transcribe", "google/gemini-helium", "google/gemini-3.8-flash-tts", ""], "Kore")
        case .custom: return ("", ["", "", "", ""], "")
        }
    }
    // The stored value stays fixed because saved services refer to it.
    var name: String { self == .custom ? "自定义" : self == .claude ? "Claude" : rawValue }
    // The name as it opens a Chinese sentence.
    var lead: String { name.last!.isASCII ? name + " " : name }
    // Turns speech into text while it is still arriving.
    var streaming: Bool { self != .router && self != .custom }
    func supports(_ c: Channel) -> Bool { self == .custom ? c != .talk : !defaults.1[c.index].isEmpty }
}

struct Route: Codable, Equatable {
    var channel: Channel
    var provider: Provider
    var model: String
    var voice: String
    var address = ""
    var key = ""
    var wire = Wire.chat
    enum CodingKeys: CodingKey { case channel, provider, model, voice, address, wire }
    init(_ channel: Channel, _ provider: Provider = .volc) {
        let provider = channel == .talk && !provider.supports(.talk) ? .ali : provider
        self.channel = channel; self.provider = provider
        if channel == .decide {
            if provider == .claude { wire = .messages }
            if provider == .ai || provider == .grok { wire = .responses }
        }
        model = provider.defaults.1[channel.index]
        voice = provider == .ali && channel == .talk ? "Tina" : provider.defaults.2
    }
    // The provider's own choice, whose limits are known.
    var preset: Bool { model == provider.defaults.1[channel.index] }
    // OpenAI only listens at 24 kHz.
    var rate: Double { provider == .ai ? 24000 : 16000 }
    var ready: Bool { !key.isEmpty && (try? validate()) != nil }
    // One key covers every route of the same provider. Doubao keeps speech and Ark apart; custom hosts never share.
    func shares(_ other: Route) -> Bool {
        provider != .custom && provider == other.provider && address == other.address &&
            (provider != .volc || (channel == .decide) == (other.channel == .decide))
    }
    var receiver: String { provider == .custom && !host.isEmpty ? " " + host : (provider.name.first!.isASCII ? " " : "") + provider.name }
    // Whose key this is.
    var owner: String { provider == .volc ? (channel == .decide ? "火山方舟" : "豆包语音") : provider == .eleven ? "ElevenLabs 语音" : provider.name }
    var console: URL? {
        let page: String
        switch provider {
        case .volc: page = channel == .decide ? "console.volcengine.com/ark/region:cn-beijing/apiKey" : "console.volcengine.com/speech/app"
        case .ali: page = "bailian.console.aliyun.com/?tab=model#/api-key"
        case .deep: page = "platform.deepseek.com/api_keys"
        case .kimi: page = "platform.kimi.com/console/api-keys"
        case .ai: page = "platform.openai.com/api-keys"
        case .gemini: page = "aistudio.google.com/apikey"
        case .claude: page = "platform.claude.com/settings/keys"
        case .grok: page = "console.x.ai/team/default/api-keys"
        case .eleven: page = "elevenlabs.io/app/developers/api-keys"
        case .router: page = "openrouter.ai/settings/keys"
        case .custom: return nil
        }
        return URL(string: "https://" + page)
    }
    var host: String {
        if provider == .volc && channel != .decide { return "openspeech.bytedance.com" }
        if provider == .ali && !address.isEmpty { return address + ".cn-beijing.maas.aliyuncs.com" }
        if provider == .custom { return URL(string: address)?.host ?? "" }
        return String(provider.defaults.0.prefix { $0 != "/" })
    }
    var account: String {
        if provider == .volc && channel == .listen { return "Speech" }
        if provider == .volc && channel == .decide { return "Ark" }
        return "\(channel.index):\(provider.rawValue):\(address)"
    }
    func validate() throws {
        let issue = Issue.service("\(channel.name)的地址或模型不对")
        if provider == .ali && !address.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) { throw issue }
        if provider == .custom {
            guard let url = URLComponents(string: address), url.scheme == "https", !host.isEmpty,
                  url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { throw issue }
        }
        guard provider.supports(channel), !key.contains(where: \.isNewline), !model.isEmpty, !model.contains(where: \.isNewline), ![.speak,.talk].contains(channel) || !voice.isEmpty else { throw issue }
    }
    private func authorize(_ request: inout URLRequest) {
        if provider == .eleven { request.setValue(key, forHTTPHeaderField: "xi-api-key") }
        else if wire == .messages {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue(provider == .claude ? "2026-10-21" : "2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        else if wire == .generate || provider == .gemini && channel != .decide { request.setValue(key, forHTTPHeaderField: "x-goog-api-key") }
        else { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
    }
    func request(_ path: String) throws -> URLRequest {
        try validate()
        let base: String
        switch provider {
        case .custom: base = address
        case .ali: base = "https://\(host)/compatible-mode/v1"
        case .gemini where channel == .decide: base = "https://\(provider.defaults.0)/openai"
        default: base = "https://" + provider.defaults.0
        }
        guard let url = URL(string: base)?.appendingPathComponent(path) else { throw Issue.service("服务地址不对") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        authorize(&req)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return req
    }
    // The live endpoint of a service that talks JSON over a socket.
    func socket() throws -> URLRequest {
        try validate()
        var url = URLComponents(), query = ["model": model]
        url.scheme = "wss"; url.host = host; url.path = "/v1/realtime"
        switch provider {
        case .ali: url.path = "/api-ws/v1/realtime"
        case .gemini: url.path = "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"; query = [:]
        case .ai where channel == .listen: query = ["intent": "transcription"]
        case .grok where channel == .listen: url.path = "/v1/stt"; query["interim_results"] = "true"
        case .eleven: url.path = "/v1/speech-to-text/realtime"; query = ["model_id": model]
        default: break
        }
        if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let endpoint = url.url else { throw Issue.service("服务地址不对") }
        var req = URLRequest(url: endpoint)
        authorize(&req)
        if provider == .ali && channel == .listen { req.setValue("realtime=v1", forHTTPHeaderField: "OpenAI-Beta") }
        return req
    }
}

// Never follow a redirect with a recording, screenshot or credential.
final class Direct: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
