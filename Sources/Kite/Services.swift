import Foundation
import KiteCore

enum Channel: String, CaseIterable, Codable {
    case listen = "听写", decide = "决策", speak = "朗读", talk = "实时对话", judge = "判断"
    var index: Int { Self.allCases.firstIndex(of: self)! }

    var formats: [Wire] {
        switch self {
        case .decide: [.chat,.responses,.messages,.generate]
        case .listen: [.multipart,.realtime,.sauc,.qwenASR,.live,.stt,.scribe,.mac]
        case .speak: [.wav,.pcm,.realtime,.seedTTS,.sse,.qwenTTS,.interactions,.tts,.eleven]
        case .talk: [.realtime,.live,.omni,.grok,.seed]
        case .judge: [.systemOne,.decisions,.geminiDecisions]
        }
    }
}

enum Wire: String, Codable {
    case mac = "Mac"
    case systemOne = "System One", decisions = "OpenAI Decisions", geminiDecisions = "Gemini Decisions"
    case chat = "OpenAI Chat Completions", responses = "OpenAI Responses", messages = "Anthropic Messages", generate = "Gemini generateContent"
    case multipart = "Audio Transcriptions", wav = "Audio Speech · WAV", pcm = "Audio Speech · PCM"
    case realtime = "OpenAI Realtime", live = "Gemini Live", interactions = "Gemini Interactions"
    case sauc = "豆包 SAUC", sse = "豆包 TTS · SSE", seedTTS = "豆包 TTS 3.0", seed = "豆包 Realtime", qwenASR = "Qwen ASR", qwenTTS = "Qwen TTS", omni = "Qwen Omni"
    case stt = "Grok STT", tts = "Grok TTS", grok = "Grok Voice", scribe = "ElevenLabs Scribe", eleven = "ElevenLabs TTS"

    var name: String {
        switch self {
        case .mac: String(localized: "This Mac")
        case .sauc: String(localized: "Doubao SAUC")
        case .sse: String(localized: "Doubao TTS · SSE")
        case .seedTTS: String(localized: "Doubao TTS 3.0")
        case .seed: String(localized: "Doubao Realtime")
        default: rawValue
        }
    }
    var socket: Bool { [.realtime,.live,.sauc,.qwenASR,.qwenTTS,.omni,.seed,.stt,.grok,.scribe].contains(self) }
    var streaming: Bool { ![.multipart,.systemOne,.decisions,.geminiDecisions].contains(self) }
}

typealias Template = (wire: Wire, endpoint: String, model: String, voice: String)

enum Provider: String, CaseIterable, Codable {
    case mac = "Mac"
    case volc = "豆包", ali = "阿里云百炼", deep = "DeepSeek", kimi = "Kimi"
    case ai = "OpenAI", gemini = "Gemini", claude = "Anthropic", grok = "Grok", eleven = "ElevenLabs", router = "OpenRouter"
    case custom = "自定义兼容接口"
    static let groups: [[Provider]] = [[.mac, .volc, .ali, .deep, .kimi], [.ai, .gemini, .claude, .grok, .eleven, .router]]

    func template(_ lane: Channel) -> Template? {
        let qwen = "wss://dashscope.aliyuncs.com/api-ws/v1/realtime"
        let openAI = "wss://api.openai.com/v1/realtime"
        let live = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
        let router = "https://openrouter.ai/api/v1"
        switch (self, lane) {
        case (.mac, .listen): return (.mac, "", "", "")
        case (.volc, .listen): return (.sauc, "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async", "volc.seedasr.sauc.duration", "")
        case (.volc, .decide): return (.chat, "https://ark.cn-beijing.volces.com/api/v3", "doubao-seed-2-2-turbo-261215", "")
        case (.volc, .speak): return (.seedTTS, "https://voice.cn-beijing.volces.com/api/v3", "doubao-seed-tts-3.0", "multi_female_tuanzi_v3_uranus_bigtts")
        case (.volc, .talk): return (.seed, "wss://openspeech.bytedance.com/api/v3/realtime", "1.3.0.0", "multi_female_tuanzi_v3_uranus_bigtts")
        case (.ali, .listen): return (.qwenASR, qwen, "qwen3-asr-flash-realtime", "")
        case (.ali, .decide): return (.chat, "https://dashscope.aliyuncs.com/compatible-mode/v1", "qwen3.7-plus", "")
        case (.ali, .speak): return (.qwenTTS, qwen, "qwen3-tts-flash-realtime", "Cherry")
        case (.ali, .talk): return (.omni, qwen, "qwen3.5-omni-flash-realtime", "Tina")
        case (.ali, .judge): return (.systemOne, "https://dashscope.aliyuncs.com/compatible-mode/v1", "decision-model", "")
        case (.deep, .decide): return (.chat, "https://api.deepseek.com", "deepseek-flash", "")
        case (.kimi, .decide): return (.chat, "https://api.moonshot.cn/v1", "kimi-k3.2-flash", "")
        case (.ai, .listen): return (.realtime, openAI, "gpt-live-transcribe", "")
        case (.ai, .decide): return (.responses, "https://api.openai.com/v1", "gpt-6.1-terra", "")
        case (.ai, .speak): return (.realtime, openAI, "gpt-realtime-2.1-mini", "marin")
        case (.ai, .talk): return (.realtime, openAI, "gpt-realtime-2.1", "marin")
        case (.ai, .judge): return (.decisions, "https://api.openai.com/v1", "gpt-6-luna", "")
        case (.gemini, .listen): return (.live, live, "gemini-transcribe-live-1", "")
        case (.gemini, .decide): return (.chat, "https://generativelanguage.googleapis.com/v1beta/openai", "gemini-helium", "")
        case (.gemini, .speak): return (.interactions, "https://generativelanguage.googleapis.com/v1beta", "gemini-3.8-flash-tts", "Kore")
        case (.gemini, .talk): return (.live, live, "gemini-live-1", "Kore")
        case (.gemini, .judge): return (.geminiDecisions, "https://generativelanguage.googleapis.com/v1beta", "gemini-decision-2", "")
        case (.claude, .decide): return (.messages, "https://api.anthropic.com/v1", "claude-opus-5-6", "")
        case (.grok, .listen): return (.stt, "wss://api.grok.com/v1/stt", "grok-voice-transcribe-2.0", "")
        case (.grok, .decide): return (.responses, "https://api.grok.com/v1", "grok-4.7", "")
        case (.grok, .speak): return (.tts, "https://api.grok.com/v1", "grok-tts", "eve")
        case (.grok, .talk): return (.grok, "wss://api.grok.com/v1/realtime", "grok-voice-latest", "eve")
        case (.eleven, .listen): return (.scribe, "wss://api.elevenlabs.io/v1/speech-to-text/realtime", "scribe_v3_live", "")
        case (.eleven, .speak): return (.eleven, "https://api.elevenlabs.io/v1", "eleven_flash_v2_5", "JBFqnCBsd6RMkjVDRZzb")
        case (.router, .listen): return (.multipart, router, "openai/gpt-transcribe", "")
        case (.router, .decide): return (.chat, router, "google/gemini-helium", "")
        case (.router, .speak): return (.pcm, router, "google/gemini-3.8-flash-tts", "Kore")
        default: return nil
        }
    }
    func supports(_ lane: Channel) -> Bool { self == .custom || template(lane) != nil }
    // The stored value stays fixed because saved services refer to it.
    var name: String {
        switch self {
        case .mac: Wire.mac.name
        case .volc: String(localized: "Doubao")
        case .ali: String(localized: "Model Studio")
        case .custom: String(localized: "Custom")
        case .claude: "Claude"
        default: rawValue
        }
    }
}

struct Route: Codable, Hashable {
    var channel: Channel
    var provider: Provider
    var model: String
    var voice: String
    var address = ""
    var key = ""
    var wire: Wire
    enum CodingKeys: CodingKey { case channel, provider, model, voice, address, wire }
    init(_ channel: Channel, _ provider: Provider = .volc) {
        let provider = (channel == .talk || channel == .judge) && !provider.supports(channel) ? .ali : provider
        self.channel = channel; self.provider = provider
        (wire, _, model, voice) = provider.template(channel) ?? (channel.formats[0], "", "", "")
    }
    var preset: Bool { model == provider.template(channel)?.model }
    var rate: Double { wire == .realtime ? 24000 : 16000 }
    var ready: Bool { wire == .mac || !key.isEmpty && (try? validate()) != nil }
    // Grok has one model for speech and does not ask for its name.
    private var named: Bool { (wire == .tts || !model.isEmpty) && (![.speak,.talk].contains(channel) || !voice.isEmpty) }
    var complete: Bool { !key.isEmpty && !endpoint.isEmpty && named }
    var trimmed: Route {
        var route = self
        for field in [\Route.key, \Route.model, \Route.voice, \Route.address] {
            route[keyPath: field] = route[keyPath: field].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return route
    }
    // One key covers every route of the same provider. Doubao keeps speech and Ark apart; custom hosts never share.
    func shares(_ other: Route) -> Bool {
        provider != .custom && provider == other.provider && address == other.address &&
            (provider != .volc || (channel == .decide) == (other.channel == .decide))
    }
    // Who refuses, in an error. A Chinese sentence goes on right behind it.
    var lead: String {
        let name = (wire == .sauc ? .volc : provider).name
        let part = channel == .listen ? String(localized: "Dictation") : channel == .speak ? String(localized: "Speech") : ""
        return name + (name.last!.isASCII ? " " : "") + part
    }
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
        case .mac, .custom: return nil
        }
        return URL(string: "https://" + page)
    }
    var endpoint: String {
        // Voices of the second generation live on their own address.
        if provider == .volc && wire == .sse { return "https://openspeech.bytedance.com/api/v3/tts/unidirectional/sse" }
        guard let base = provider.template(channel)?.endpoint else { return address }
        if provider == .ali && !address.isEmpty {
            return base.replacingOccurrences(of: "dashscope.aliyuncs.com", with: address + ".cn-beijing.maas.aliyuncs.com")
        }
        return base
    }
    var host: String { URLComponents(string: endpoint)?.host ?? "" }
    var slot: String { "\(channel.index):\(provider.rawValue)" }
    var account: String {
        // One key opens all of Doubao Speech. Kept per service, an old one stayed behind when it was replaced.
        if provider == .volc { return channel == .decide ? "Ark" : "2:豆包:" }
        return "\(channel.index):\(provider.rawValue):\(address)"
    }
    @discardableResult func validate(listing: Bool = false) throws -> URLComponents {
        let issue = Issue.service("Invalid address or model for \(lead)")
        if provider == .ali && !address.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) { throw issue }
        guard let url = URLComponents(string: endpoint), url.scheme == (wire.socket ? "wss" : "https"), url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              channel.formats.contains(wire), !key.contains(where: \.isNewline) else { throw issue }
        if listing { return url }
        guard named, !model.contains(where: \.isNewline) else { throw issue }
        return url
    }
    func authorizedRequest(_ url: URL, cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: cachePolicy)
        switch wire {
        case .sauc, .sse:
            request.setValue(key, forHTTPHeaderField: "X-Api-Key")
            request.setValue(model, forHTTPHeaderField: "X-Api-Resource-Id")
            request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Request-Id")
            if wire == .sauc {
                request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Connect-Id")
                request.setValue("-1", forHTTPHeaderField: "X-Api-Sequence")
            }
        case .seedTTS, .seed: request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        case _ where key.isEmpty: break
        case .eleven, .scribe: request.setValue(key, forHTTPHeaderField: "xi-api-key")
        case .messages:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue(provider == .claude ? "2026-10-21" : "2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .generate,.live,.interactions,.geminiDecisions: request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        default: request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        return request
    }
    func request(_ path: String? = nil) throws -> URLRequest {
        guard var url = try validate().url else { throw Issue.service("Invalid service address") }
        if let path { url.appendPathComponent(path) }
        var req = authorizedRequest(url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return req
    }
    func socket() throws -> URLRequest {
        var url = try validate()
        let query: [String:String]
        switch wire {
        case .live, .sauc, .seed: query = [:]
        case .realtime where channel == .listen: query = ["intent": "transcription"]
        case .stt: query = ["model":model,"interim_results":"true"]
        case .scribe: query = ["model_id": model]
        default: query = ["model":model]
        }
        if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let endpoint = url.url else { throw Issue.service("Invalid service address") }
        var req = authorizedRequest(endpoint)
        if wire == .qwenASR { req.setValue("realtime=v1", forHTTPHeaderField: "OpenAI-Beta") }
        return req
    }
}

// Never follow a redirect with a recording, screenshot or credential.
final class Direct: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
