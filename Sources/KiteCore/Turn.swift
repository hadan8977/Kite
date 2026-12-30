import Foundation

public enum Issue: LocalizedError {
    case hint(LocalizedStringResource), setup(LocalizedStringResource), service(LocalizedStringResource)
    public var message: LocalizedStringResource {
        switch self { case .hint(let text), .setup(let text), .service(let text): return text }
    }
    public var errorDescription: String? { String(localized: message) }
}

// 20 ms frames, 16 or 24 kHz mono PCM. Retain up to 160 ms before speech.
public struct VoiceGate {
    public enum Event { case begin(Data), more, end(Data) }
    private var tail = Data()
    private var recent = [Double]()
    private var hot = 0, quiet = 0, length = 0
    private var paused = 0
    public init() {}

    // Drop the tail of a cancelled utterance. A timeout avoids locking out a noisy room.
    public mutating func cut() {
        tail.removeAll(keepingCapacity: true)
        hot = 0
        quiet = 0
        length = 0
        paused = 75
    }

    public mutating func push(_ frame: Data, rms: Double, shortCommand: Bool = false, interrupting: Bool = false) -> Event? {
        // A voice stands out against the quietest moment of the last three seconds. A fan that is switched on is soon part of the room.
        recent.append(rms); if recent.count > 150 { recent.removeFirst() }
        let loud = rms > max(0.004, recent.min()! * (length == 0 ? 3.2 : 2.2))
        if paused != 0 {
            quiet = loud ? 0 : quiet + 1
            if paused > 0 { paused -= 1 }
            if quiet == 6 || paused == 0 { quiet = 0; paused = 0 }
            return nil
        }
        if length == 0 {
            let onset = interrupting ? 5 : 2
            tail.append(frame)
            if tail.count > frame.count * (8 + onset) { tail.removeFirst(tail.count - frame.count * (8 + onset)) }
            hot = loud ? hot + 1 : 0
            guard hot >= onset else { return nil }
            length = hot
            defer { tail = Data() }
            return .begin(Data(tail))
        }
        quiet = loud ? 0 : quiet + 1
        length += 1
        let limit = length >= 1490
        guard limit || quiet >= (shortCommand ? 15 : 20) else { return .more }
        paused = limit ? -1 : 0
        hot = 0; quiet = 0; length = 0
        return .end(frame)
    }
}

public enum Command {
    // Everyday names that differ from the name on disk.
    public static let nicknames = ["访达": "Finder", "浏览器": "Safari", "谷歌浏览器": "Google Chrome", "chrome": "Google Chrome",
        "微信": "WeChat", "飞书": "Lark", "vscode": "Visual Studio Code", "设置": "System Settings", "系统设置": "System Settings",
        "计算器": "Calculator", "备忘录": "Notes", "日历": "Calendar", "邮件": "Mail", "提醒事项": "Reminders", "音乐": "Music",
        "预览": "Preview", "信息": "Messages", "终端": "Terminal", "文本编辑": "TextEdit", "地图": "Maps", "照片": "Photos"]
    public static func clean(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
    }
    // Whether two names mean the same control: "删除按钮" and "删除（垃圾桶）" share the part that matters.
    public static func alike(_ a: String, _ b: String) -> Bool {
        let bare = [a, b].map { text in
            Array(["按钮", "图标", "文件夹", "button", "icon", "folder"].reduce(clean(text.replacing(#/\.[A-Za-z0-9]{2,5}\b/#, with: ""))) { $0.replacingOccurrences(of: $1, with: "") })
        }
        var row = [Int](repeating: 0, count: bare[1].count + 1), best = 0
        for x in bare[0] {
            var corner = 0
            for (j, y) in bare[1].enumerated() { (corner, row[j + 1]) = (row[j + 1], x == y ? corner + 1 : 0); best = max(best, row[j + 1]) }
        }
        let short = min(bare[0].count, bare[1].count), long = max(bare[0].count, bare[1].count)
        return best > 1 && best * 2 >= short || best == 1 && short == 1 && long < 3
    }
    public static func stop(_ text: String) -> Bool {
        let clauses = text.split { "，。；！？,;!?.".contains($0) }.map { clean(String($0)) }.filter { !$0.isEmpty }
        let stops = ["停","停下","停一下","暂停","停止","别动","别发","取消","等下","等一下","算了","不用了",
                     "stop","stop it","stop now","please stop","stop please","pause","cancel","cancel it","cancel that","wait","wait a second","hold on","never mind","that's enough"]
        let commands = stops.map(clean)
        return commands.contains(clauses.last ?? "") || commands.contains(clean(text))
    }
    public static func allows(_ text: String, _ deed: String = "") -> Bool {
        let word = clean(text)
        if ["允许","确认","同意","允许一次","可以","可以的","好","好的","行","行吧","是","是的","没问题",
            "allow","allow once","confirm","ok","okay","yes","yeah","yep","yes please","go ahead","yes go ahead","do it","please do","sure"].map(clean).contains(word) { return true }
        // "Send it" is a yes to sending and to nothing else.
        return ["发吧","删吧","send it","delete it"].map(clean).contains(word) && (deed.isEmpty || !Action.kinds(text).isDisjoint(with: Action.kinds(deed)))
    }
    // Someone nodding along while Kite works. Nothing to act on.
    public static func nods(_ text: String) -> Bool {
        let nods = ["嗯","嗯嗯","哦","好","好的","行","对","对对","ok","可以","谢谢","okay","yeah","yes","yep","right","thanks","thank you","got it","uh-huh","mm-hmm","sounds good"].map(clean)
        return text.split { "，。；！？,;!?.".contains($0) }.allSatisfy { part in
            nods.contains(clean(String(part))) || part.split(whereSeparator: \.isWhitespace).allSatisfy { nods.contains(clean(String($0))) }
        }
    }
    // A script that moves or deletes the user's own files. That is done where they can see it and take it back.
    public static func rearranges(_ script: String) -> Bool {
        script.contains(#/\b(mv|rm|rmdir)\s+(-\S+\s+)*["']?(~|\$HOME|\$\{HOME\}|\/Users\/[^\/\s]+)\/(Desktop|Documents|Downloads)\b/#)
            || script.contains(#/\bcd\s+["']?(~|\$HOME|\$\{HOME\}|\/Users\/[^\/\s]+)\/(Desktop|Documents|Downloads)\b/#) && script.contains(#/\b(mv|rm|rmdir)\s+(-\S+\s+)*["']?[^\/~$\-\s"']/#)
    }
    public static func promises(_ text: String) -> Bool {
        text.contains(#/我(先|来|去|这就|马上|再)|接下来|稍等|\b(I['’]ll|I will|[Ll]et me|[Oo]ne moment)\b/#)
    }
    public static func resumes(_ text: String) -> Bool {
        let word = clean(text)
        return word.hasPrefix("继续") || word.hasPrefix("接着") ||
            ["go on","keep going","continue","resume","carry on","please resume","please continue","continue please","pick up where you left off"].map(clean).contains(word)
    }
    // The name in "打开某应用", when that is the whole request.
    public static func app(_ text: String) -> String? {
        let word = clean(text)
        let verbs = ["请打开", "帮我打开", "打开", "切换到", "切到", "启动"]
        let name: String
        if let verb = verbs.first(where: word.hasPrefix) {
            name = String(word.dropFirst(verb.count))
        } else {
            var parts = text.split(whereSeparator: \.isWhitespace).map { clean(String($0)) }
            if parts.starts(with: ["can","you"]) || parts.starts(with: ["could","you"]) { parts.removeFirst(2) }
            if parts.first == "please" { parts.removeFirst() }
            if parts.last == "please" { parts.removeLast() }
            if parts.starts(with: ["switch","to"]) { parts.removeFirst(2) }
            else if parts.first == "open" || parts.first == "launch" { parts.removeFirst() }
            else { return nil }
            guard parts.count <= 3, !parts.contains(where: { ["a","the","my","this","that","in","with","and","then","for","to","on"].contains($0) }) else { return nil }
            name = parts.joined()
        }
        return name.isEmpty || name.count > 24 ? nil : name
    }
    // The first finished clause of a sentence still being spoken.
    public static func clause(_ text: String) -> String? {
        guard !stop(text), let end = text.firstIndex(where: { "，,。；;！".contains($0) }) else { return nil }
        let head = String(text[..<end])
        return clean(head).count > 2 ? head : nil
    }
}
