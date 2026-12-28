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
    case volc = "豆包", ali = "阿里云百炼", silicon = "硅基流动", glm = "智谱", step = "阶跃星辰"
    case deep = "DeepSeek", mini = "MiniMax", gemini = "Gemini", ai = "OpenAI", groq = "Groq"
    case claude = "Anthropic", router = "OpenRouter", custom = "自定义兼容接口"

    // Empty model slots aren't exposed in the selector.
    var defaults: (String,[String],String) {
        switch self {
        case .volc: return ("ark.cn-beijing.volces.com/api/v3",["volc.seedasr.sauc.duration","doubao-seed-2-2-turbo-261215","seed-tts-2.0"],"zh_female_vv_uranus_bigtts")
        case .ali: return ("dashscope.aliyuncs.com/compatible-mode/v1",["qwen3-asr-flash-realtime","qwen3-vl-plus","qwen3-tts-flash-realtime"],"Cherry")
        case .silicon: return ("api.siliconflow.cn/v1",["FunAudioLLM/SenseVoiceSmall","Pro/moonshotai/Kimi-K2.6","FunAudioLLM/CosyVoice2-0.5B"],"FunAudioLLM/CosyVoice2-0.5B:alex")
        case .glm: return ("open.bigmodel.cn/api/paas/v4",["glm-asr-2512","glm-4.6v","glm-tts"],"tongtong")
        case .step: return ("api.stepfun.com/v1",["stepaudio-2.5-asr","step-1o-turbo-vision","stepaudio-3-tts"],"qingjuannvsheng")
        case .deep: return ("api.deepseek.com",["","deepseek-flash",""],"")
        case .mini: return ("api.minimax.cn/v1",["","MiniMax-M3","speech-2.8-turbo"],"male-qn-qingse")
        case .claude: return ("api.anthropic.com/v1",["","claude-opus-5-6",""],"")
        case .gemini: return ("generativelanguage.googleapis.com/v1beta/openai",["","gemini-helium",""],"")
        case .ai: return ("api.openai.com/v1",["gpt-transcribe","gpt-5-mini",""],"")
        case .groq: return ("api.groq.com/openai/v1",["whisper-large-v3-turbo","",""],"")
        case .router: return ("openrouter.ai/api/v1",["","google/gemini-3-flash-preview",""],"")
        case .custom: return ("",["","",""],"")
        }
    }
    // The stored value stays fixed because saved services refer to it.
    var name: String { self == .custom ? "自定义" : rawValue }
    // Sends or plays audio while it is still arriving.
    var streaming: Bool { self == .ali || self == .volc }
    func supports(_ c: Channel) -> Bool {
        c == .talk ? [.step,.gemini,.ai].contains(self) : self == .custom || !defaults.1[c.index].isEmpty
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
        self.channel = channel; self.provider = provider
        if channel == .talk {
            self.provider = provider.supports(.talk) ? provider : .step
            switch self.provider {
            case .gemini: model = "gemini-live-1"; voice = "Kore"
            case .ai: model = "gpt-realtime-2.1"; voice = "marin"
            default: model = "stepaudio-3-realtime"; voice = "qingjuannvsheng"
            }
            return
        }
        if channel == .decide {
            if provider == .claude || provider == .mini { wire = .messages }
            if provider == .ai { wire = .responses }
        }
        model = provider.defaults.1[channel.index]
        voice = provider.defaults.2
    }
    var ready: Bool { !key.isEmpty && (try? validate()) != nil }
    // One key covers every route of the same provider. Doubao keeps speech and Ark apart; custom hosts never share.
    func shares(_ other: Route) -> Bool {
        provider != .custom && provider == other.provider && address == other.address &&
            (provider != .volc || (channel == .decide) == (other.channel == .decide))
    }
    var receiver: String { provider == .custom && !host.isEmpty ? " " + host : provider.name }
    // Whose key this is.
    var owner: String { provider != .volc ? provider.name : channel == .decide ? "火山方舟" : "豆包语音" }
    var console: URL? {
        let page: String
        switch provider {
        case .volc: page = channel == .decide ? "console.volcengine.com/ark/region:cn-beijing/apiKey" : "console.volcengine.com/speech/app"
        case .ali: page = "bailian.console.aliyun.com/?tab=model#/api-key"
        case .silicon: page = "cloud.siliconflow.cn/account/ak"
        case .glm: page = "bigmodel.cn/usercenter/proj-mgmt/apikeys"
        case .step: page = "platform.stepfun.com/interface-key"
        case .deep: page = "platform.deepseek.com/api_keys"
        case .mini: page = "platform.minimax.cn/console/keys"
        case .gemini: page = "aistudio.google.com/apikey"
        case .ai: page = "platform.openai.com/api-keys"
        case .groq: page = "console.groq.com/keys"
        case .claude: page = "platform.claude.com/settings/keys"
        case .router: page = "openrouter.ai/settings/keys"
        case .custom: return nil
        }
        return URL(string: "https://" + page)
    }
    var streaming: Bool { provider.streaming }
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
    func request(_ path: String) throws -> URLRequest {
        try validate()
        let base: String
        switch provider {
        case .custom: base = address
        case .ali: base = "https://\(host)/compatible-mode/v1"
        case .mini where channel == .decide: base = "https://api.minimax.cn/anthropic/v1"
        default: base = "https://" + provider.defaults.0
        }
        guard let url = URL(string: base)?.appendingPathComponent(path) else { throw Issue.service("服务地址不对") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        switch wire {
        case .messages:
            req.setValue(key, forHTTPHeaderField:"x-api-key")
            req.setValue(provider == .claude ? "2026-10-21" : "2023-06-01", forHTTPHeaderField:"anthropic-version")
        case .generate: req.setValue(key, forHTTPHeaderField:"x-goog-api-key")
        default: req.setValue("Bearer " + key, forHTTPHeaderField:"Authorization")
        }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return req
    }
}

// Never follow a redirect with a recording, screenshot or credential.
final class Direct: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
