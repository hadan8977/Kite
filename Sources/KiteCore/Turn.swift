import Foundation

public enum Issue: LocalizedError {
    case hint(String), setup(String), service(String)
    public var errorDescription: String? {
        switch self { case .hint(let text), .setup(let text), .service(let text): return text }
    }
}

// 20 ms frames, 16 or 24 kHz mono PCM. Retain up to 160 ms before speech.
public struct VoiceGate {
    public enum Event { case begin(Data), more(Data), end(Data) }
    private var tail = Data()
    private var noise = 0.002
    private var hot = 0, quiet = 0, length = 0
    private var paused = 0
    public init() {}

    // Drop the tail of a cancelled utterance. A timeout avoids locking out a noisy room.
    public mutating func cut(untilQuiet: Bool = false) {
        tail.removeAll(keepingCapacity: true)
        hot = 0; quiet = 0; length = 0
        paused = untilQuiet ? -1 : 75
    }

    public mutating func push(_ frame: Data, rms: Double, shortCommand: Bool = false, interrupting: Bool = false) -> Event? {
        let loud = rms > max(0.008, noise * (length == 0 ? 3.4 : 2.2))
        if paused != 0 {
            quiet = loud ? 0 : quiet + 1
            if paused > 0 { paused -= 1 }
            if quiet == 6 || paused == 0 { quiet = 0; paused = 0 }
            return nil
        }
        if length == 0 {
            if !loud { noise = min(0.018, noise * 0.94 + rms * 0.06) }
            let onset = interrupting ? 5 : 2
            tail.append(frame)
            if tail.count > frame.count * (8 + onset) { tail.removeFirst(tail.count - frame.count * (8 + onset)) }
            hot = loud ? hot + 1 : 0
            guard hot >= onset else { return nil }
            let start = Data(tail)
            tail = Data()
            length = hot
            return .begin(start)
        }
        quiet = loud ? 0 : quiet + 1
        length += 1
        if length >= 1490 {
            cut(untilQuiet: true)
            return .end(frame)
        }
        if quiet >= (shortCommand ? 15 : 20) {
            hot = 0; quiet = 0; length = 0
            return .end(frame)
        }
        return .more(frame)
    }
}

public enum Command {
    public static let apps = [
        "访达": "com.apple.finder", "finder": "com.apple.finder",
        "备忘录": "com.apple.Notes", "日历": "com.apple.iCal",
        "浏览器": "com.apple.Safari", "safari": "com.apple.Safari",
        "计算器": "com.apple.calculator", "系统设置": "com.apple.systempreferences",
        "邮件": "com.apple.mail", "提醒事项": "com.apple.reminders",
        "音乐": "com.apple.Music", "预览": "com.apple.Preview",
        "信息": "com.apple.MobileSMS", "微信": "com.tencent.xinWeChat",
        "chrome": "com.google.Chrome", "谷歌浏览器": "com.google.Chrome",
        "vscode": "com.microsoft.VSCode", "code": "com.microsoft.VSCode"
    ]
    public static func clean(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
    }
    public static func stop(_ text: String) -> Bool {
        let clauses = text.split { "，。；！？,;!?.".contains($0) }.map { clean(String($0)) }.filter { !$0.isEmpty }
        let stops = ["停","停下","停一下","暂停","停止","别动","别发","取消","等下","等一下","算了","不用了","stop"]
        return stops.contains(clauses.last ?? "")
    }
    public static func app(_ text: String) -> String? {
        let word = clean(text)
        for verb in ["打开", "切到", "切换到", "启动", "请打开", "帮我打开"] where word.hasPrefix(verb) {
            return apps[String(word.dropFirst(verb.count))]
        }
        return nil
    }
    public static func firstClause(_ text: String) -> String? {
        guard !stop(text), let boundary = text.firstIndex(where: { "，,。；;！".contains($0) }) else { return nil }
        return app(String(text[..<boundary]))
    }
}

// One proposed action per observation. No shell, arbitrary URLs, or user-supplied hotkeys.
public struct Proposal: Codable, Equatable {
    public enum Kind: String, Codable {
        case point, click, double, scroll, type, key, open, answer
    }
    public let action: Kind
    public var text: String?
    public var x: Int?
    public var y: Int?
    public enum Mark: String, Codable, CaseIterable, Sendable { case point, ring, underline, box, arrow }
    public var mark: Mark?
    public var x2: Int?
    public var y2: Int?
    public static let keys = ["return", "tab", "escape", "space", "down", "up", "left", "right", "find", "search", "selectAll", "copy"]
    public var needsConsent: Bool {
        switch action {
        case .click, .double, .type, .key: return true
        default: return false
        }
    }
    public static func parse(_ raw: String) throws -> Proposal {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = value.hasPrefix("\u{60}") ? value.split(separator: "\n").dropFirst().dropLast().joined(separator: "\n") : value
        guard let p = try? JSONDecoder().decode(Self.self, from: Data(body.utf8)) else {
            throw Issue.hint("没读懂模型的操作，请重新描述")
        }
        let t = p.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let valid: Bool
        switch p.action {
        case .click, .double, .point: valid = (0...999).contains(p.x ?? -1) && (0...999).contains(p.y ?? -1)
        case .key: valid = keys.contains(p.text ?? "")
        case .type, .answer: valid = !t.isEmpty && t.utf16.count <= 2000
        case .open: valid = Command.apps[t.lowercased()] != nil
        case .scroll: valid = ["up","down"].contains(p.text ?? "")
        }
        if p.action == .point, let mark = p.mark, mark != .point {
            guard (0...999).contains(p.x2 ?? -1), (0...999).contains(p.y2 ?? -1) else {
                throw Issue.hint("标注位置不完整，请重试")
            }
        }
        guard valid else { throw Issue.hint("这一步超出可执行范围，请换个说法") }
        return p
    }
}
