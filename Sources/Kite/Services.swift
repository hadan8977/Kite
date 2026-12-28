import Foundation
import KiteCore

enum Channel: String, CaseIterable, Codable {
    case listen = "听写", decide = "决策", speak = "朗读", talk = "实时对话"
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
    func sharesSpeechKey(with other: Route) -> Bool {
        channel == .speak && provider != .custom && provider == other.provider && address == other.address
    }
    var hint: String {
        switch channel {
        case .talk: return "语音直接发给对话模型，仅语音问答。键入指令仍可操作桌面。"
        case .listen: return streaming ? "实时听写 · 说话时发送音频，可提前打开应用。" : "整句听写 · 说完后上传 WAV 音频，插话仍可打断。"
        case .decide: return "发送指令和上下文。共享窗口时，请选支持图片的模型。"
        case .speak: return streaming ? "流式朗读 · 收到第一段语音就开始播放。" : "整段朗读 · 收到完整音频后播放。"
        }
    }
    var streaming: Bool { provider == .ali || provider == .volc }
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
        let issue = Issue.service("请检查\(channel.rawValue)服务的地址与模型")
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
        guard let url = URL(string: base)?.appendingPathComponent(path) else { throw Issue.service("请检查服务地址") }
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
