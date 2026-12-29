import Foundation
import KiteCore

enum Channel: String, CaseIterable, Codable {
    case listen = "听写", decide = "决策", speak = "朗读", talk = "实时对话"
    var name: String { self == .decide ? "推理" : rawValue }
    var index: Int { Self.allCases.firstIndex(of: self)! }
}

enum Wire: String, Codable, CaseIterable {
    case chat = "OpenAI Chat Completions", responses = "OpenAI Responses", messages = "Anthropic Messages", generate = "Gemini generateContent"
    case multipart = "Audio Transcriptions", wav = "Audio Speech · WAV", pcm = "Audio Speech · PCM"
    case realtime = "OpenAI Realtime", live = "Gemini Live", interactions = "Gemini Interactions"
    case sauc = "豆包 SAUC", sse = "豆包 TTS · SSE", qwenASR = "Qwen ASR", qwenTTS = "Qwen TTS", omni = "Qwen Omni"
    case stt = "Grok STT", tts = "Grok TTS", grok = "Grok Voice", scribe = "ElevenLabs Scribe", eleven = "ElevenLabs TTS"

    var socket: Bool { [.realtime,.live,.sauc,.qwenASR,.qwenTTS,.omni,.stt,.grok,.scribe].contains(self) }
    var streaming: Bool { self != .multipart }
}

struct Template {
    let wire: Wire, endpoint: String, model: String, voice: String
    init(_ wire: Wire, _ endpoint: String, _ model: String, _ voice: String = "") {
        self.wire = wire; self.endpoint = endpoint; self.model = model; self.voice = voice
    }
}

enum Provider: String, CaseIterable, Codable {
    case volc = "豆包", ali = "阿里云百炼", deep = "DeepSeek", kimi = "Kimi"
    case ai = "OpenAI", gemini = "Gemini", claude = "Anthropic", grok = "Grok", eleven = "ElevenLabs", router = "OpenRouter"
    case custom = "自定义兼容接口"
    static let groups: [[Provider]] = [[.volc, .ali, .deep, .kimi], [.ai, .gemini, .claude, .grok, .eleven, .router]]

    func template(_ lane: Channel) -> Template? {
        let qwen = "wss://dashscope.aliyuncs.com/api-ws/v1/realtime"
        let openAI = "wss://api.openai.com/v1/realtime"
        let live = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
        let router = "https://openrouter.ai/api/v1"
        switch (self, lane) {
        case (.volc, .listen): return Template(.sauc, "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async", "volc.seedasr.sauc.duration")
        case (.volc, .decide): return Template(.chat, "https://ark.cn-beijing.volces.com/api/v3", "doubao-seed-2-2-turbo-261215")
        case (.volc, .speak): return Template(.sse, "https://openspeech.bytedance.com/api/v3/tts/unidirectional/sse", "seed-tts-2.0", "zh_female_vv_uranus_bigtts")
        case (.ali, .listen): return Template(.qwenASR, qwen, "qwen3-asr-flash-realtime")
        case (.ali, .decide): return Template(.chat, "https://dashscope.aliyuncs.com/compatible-mode/v1", "qwen3.7-plus")
        case (.ali, .speak): return Template(.qwenTTS, qwen, "qwen3-tts-flash-realtime", "Cherry")
        case (.ali, .talk): return Template(.omni, qwen, "qwen3.5-omni-flash-realtime", "Tina")
        case (.deep, .decide): return Template(.chat, "https://api.deepseek.com", "deepseek-flash")
        case (.kimi, .decide): return Template(.chat, "https://api.moonshot.cn/v1", "kimi-k3.2-flash")
        case (.ai, .listen): return Template(.realtime, openAI, "gpt-live-transcribe")
        case (.ai, .decide): return Template(.responses, "https://api.openai.com/v1", "gpt-6.1-terra")
        case (.ai, .speak): return Template(.realtime, openAI, "gpt-realtime-2.1-mini", "marin")
        case (.ai, .talk): return Template(.realtime, openAI, "gpt-realtime-2.1", "marin")
        case (.gemini, .listen): return Template(.live, live, "gemini-transcribe-live-1")
        case (.gemini, .decide): return Template(.chat, "https://generativelanguage.googleapis.com/v1beta/openai", "gemini-helium")
        case (.gemini, .speak): return Template(.interactions, "https://generativelanguage.googleapis.com/v1beta", "gemini-3.8-flash-tts", "Kore")
        case (.gemini, .talk): return Template(.live, live, "gemini-live-1", "Kore")
        case (.claude, .decide): return Template(.messages, "https://api.anthropic.com/v1", "claude-opus-5-6")
        case (.grok, .listen): return Template(.stt, "wss://api.grok.com/v1/stt", "grok-voice-transcribe-2.0")
        case (.grok, .decide): return Template(.responses, "https://api.grok.com/v1", "grok-4.7")
        case (.grok, .speak): return Template(.tts, "https://api.grok.com/v1", "grok-tts", "eve")
        case (.grok, .talk): return Template(.grok, "wss://api.grok.com/v1/realtime", "grok-voice-latest", "eve")
        case (.eleven, .listen): return Template(.scribe, "wss://api.elevenlabs.io/v1/speech-to-text/realtime", "scribe_v3_live")
        case (.eleven, .speak): return Template(.eleven, "https://api.elevenlabs.io/v1", "eleven_flash_v2_5", "JBFqnCBsd6RMkjVDRZzb")
        case (.router, .listen): return Template(.multipart, router, "openai/gpt-transcribe")
        case (.router, .decide): return Template(.chat, router, "google/gemini-helium")
        case (.router, .speak): return Template(.pcm, router, "google/gemini-3.8-flash-tts", "Kore")
        default: return nil
        }
    }
    func supports(_ lane: Channel) -> Bool { self == .custom || template(lane) != nil }
    // The stored value stays fixed because saved services refer to it.
    var name: String { self == .custom ? "自定义" : self == .claude ? "Claude" : rawValue }
    // The name as it opens a Chinese sentence.
    var lead: String { name.last!.isASCII ? name + " " : name }
}

extension Channel {
    var formats: [Wire] {
        switch self {
        case .decide: [.chat,.responses,.messages,.generate]
        case .listen: [.multipart,.realtime,.sauc,.qwenASR,.live,.stt,.scribe]
        case .speak: [.wav,.pcm,.realtime,.sse,.qwenTTS,.interactions,.tts,.eleven]
        case .talk: [.realtime,.live,.omni,.grok]
        }
    }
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
        let template = provider.template(channel)
        wire = template?.wire ?? channel.formats[0]
        model = template?.model ?? ""
        voice = template?.voice ?? ""
    }
    var preset: Bool { model == provider.template(channel)?.model }
    var rate: Double { wire == .realtime ? 24000 : 16000 }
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
    var endpoint: String {
        guard let base = provider.template(channel)?.endpoint else { return address }
        if provider == .ali && !address.isEmpty {
            return base.replacingOccurrences(of: "dashscope.aliyuncs.com", with: address + ".cn-beijing.maas.aliyuncs.com")
        }
        return base
    }
    var host: String { URLComponents(string: endpoint)?.host ?? "" }
    var slot: String { "\(channel.index):" + (provider == .custom ? wire.rawValue : provider.rawValue) }
    var account: String {
        if provider == .volc && channel == .listen { return "Speech" }
        if provider == .volc && channel == .decide { return "Ark" }
        return "\(channel.index):\(provider.rawValue):\(address)"
    }
    func validate(listing: Bool = false) throws {
        let issue = Issue.service("\(channel.name)的地址或模型不对")
        if provider == .ali && !address.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) { throw issue }
        guard let url = URLComponents(string: endpoint), url.scheme == (wire.socket ? "wss" : "https"), !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              channel.formats.contains(wire), !key.contains(where: \.isNewline) else { throw issue }
        if listing { return }
        guard !model.isEmpty, !model.contains(where: \.isNewline), ![.speak,.talk].contains(channel) || !voice.isEmpty else { throw issue }
    }
    func authorize(_ request: inout URLRequest) {
        guard !key.isEmpty else { return }
        switch wire {
        case .eleven, .scribe: request.setValue(key, forHTTPHeaderField: "xi-api-key")
        case .messages:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue(provider == .claude ? "2026-10-21" : "2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .generate,.live,.interactions: request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        default: request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
    }
    func request(_ path: String) throws -> URLRequest {
        try validate()
        guard let url = URL(string: endpoint)?.appendingPathComponent(path) else { throw Issue.service("服务地址不对") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        authorize(&req)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return req
    }
    func socket() throws -> URLRequest {
        try validate()
        guard var url = URLComponents(string: endpoint) else { throw Issue.service("服务地址不对") }
        let query: [String:String]
        switch wire {
        case .live: query = [:]
        case .realtime where channel == .listen: query = ["intent": "transcription"]
        case .stt: query = ["model":model,"interim_results":"true"]
        case .scribe: query = ["model_id": model]
        default: query = ["model":model]
        }
        if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let endpoint = url.url else { throw Issue.service("服务地址不对") }
        var req = URLRequest(url: endpoint)
        authorize(&req)
        if wire == .qwenASR { req.setValue("realtime=v1", forHTTPHeaderField: "OpenAI-Beta") }
        return req
    }
}

// Never follow a redirect with a recording, screenshot or credential.
final class Direct: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
