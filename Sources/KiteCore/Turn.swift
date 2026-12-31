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

    // How far a sound stands out from the room, from 0 to 1. It is on show as soon as the gate would open for it.
    public func level(_ rms: Double) -> Double { max(0, min(1, log(rms / max(0.004, recent.min() ?? 0) / 2) / log(15))) }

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
    // "Record the screen until I say stop": the word belongs to the task, and Esc Esc still ends everything.
    public static func awaits(_ goals: [String]) -> Bool {
        goals.contains { $0.lowercased().contains(#/(说|喊|叫)\W{0,2}(停|stop)|\b(say|says|call|calls|shout|shouts|hear)\b.{0,20}\bstop\b/#) }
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
        let nods = ["嗯","嗯嗯","呃","um","uh","哦","好","好的","行","对","对对","ok","可以","谢谢","okay","yeah","yes","yep","right","thanks","thank you","got it","uh-huh","mm-hmm","sounds good"].map(clean)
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
        if word == "继续播放" || word == "继续滚" { return false }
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
    // Commands everybody says the same way and that mean the same in every app. The line they stand for.
    private static let habits: [String: [String]] = [
        "> scroll down 0.8": ["往下滚","向下滚","往下滚动","向下滚动","往下翻","往下滑","向下滑","下滑","往下拉","再往下","下一屏","scroll down","page down"],
        "> scroll up 0.8": ["往上滚","向上滚","往上滚动","向上滚动","往上翻","往上滑","向上滑","上滑","往上拉","再往上","上一屏","scroll up","page up"],
        "> scroll down 50": ["滚到底","滚到底部","滚到最下面","拉到底","拉到最下面","翻到底","翻到最下面","到最下面","scroll to the bottom","go to the bottom"],
        "> scroll up 50": ["滚到顶","滚到顶部","滚到最上面","拉到顶","拉到最上面","翻到最上面","回到顶部","到最上面","scroll to the top","go to the top","back to top"],
        "> scroll down 0.4": ["往下一点","再往下一点","下来一点","a bit down","scroll down a bit","a little further down"],
        "> scroll up 0.4": ["往上一点","再往上一点","上来一点","a bit up","scroll up a bit","a little further up"],
        "> key ctrl+tab": ["下一个标签页","切到下一个标签页","next tab"],
        "> key ctrl+shift+tab": ["上一个标签页","切到上一个标签页","previous tab"],
        "> key up": ["向上键","press up"], "> key down": ["向下键","press down"], "> key left": ["向左键","press left"], "> key right": ["向右键","press right"],
        "> key space": ["按空格","press space"],
        "> key play": ["播放","暂停播放","继续播放","播放音乐","play","pause the music","play pause"],
        "> key next": ["下一首","切歌","下一曲","next song","next track","skip this song"],
        "> key previous": ["上一首","previous song","previous track"],
        "> key cmd+[": ["返回","后退","返回上一页","回到上一页","go back"], "> key cmd+]": ["前进","go forward"],
        "> key cmd+r": ["刷新","刷新页面","刷新网页","refresh","refresh the page","reload"],
        "> key cmd+t": ["新标签页","新建标签页","打开新标签页","开个新标签页","new tab","open a new tab"],
        "> key cmd+w": ["关闭标签页","关掉标签页","关掉这个标签页","关闭窗口","关掉窗口","关掉这个窗口","close tab","close this tab","close the tab","close window","close this window","close the window"],
        "> key cmd+z": ["撤销","撤回上一步","undo","undo that"], "> key shift+cmd+z": ["重做","redo"],
        "> key cmd+a": ["全选","select all"], "> key cmd+c": ["复制","copy","copy that"], "> key cmd+v": ["粘贴","paste"], "> key cmd+s": ["保存","save","save it"],
        "> key cmd+m": ["最小化","最小化窗口","minimize"], "> key ctrl+cmd+f": ["全屏","进入全屏","退出全屏","full screen","enter full screen","exit full screen"],
        "> key cmd+=": ["放大","放大页面","zoom in"], "> key cmd+-": ["缩小","缩小页面","zoom out"],
        "> run osascript -e 'set volume output volume ((output volume of (get volume settings)) + 12)'": ["大声点","声音大点","声音大一点","音量大一点","调大音量","音量调大","louder","volume up","turn it up"],
        "> run osascript -e 'set volume output volume ((output volume of (get volume settings)) - 12)'": ["小声点","声音小点","声音小一点","音量小一点","调小音量","音量调小","quieter","volume down","turn it down"],
        "> run osascript -e 'set volume output muted true'": ["静音","mute"], "> run osascript -e 'set volume output muted false'": ["取消静音","unmute"]
    ]
    private static let lines = Dictionary(uniqueKeysWithValues: habits.flatMap { line, words in words.map { (clean($0), line) } })
    // Leaves alone whatever else is going on.
    public static func aside(_ line: String) -> Bool { line.contains("set volume ") || ["> key play","> key next","> key previous"].contains(line) }
    // "Once more" and "back a bit" are about the command before.
    public static func instant(_ text: String, after last: String? = nil) -> String? {
        var word = clean(text)
        for polite in ["请","帮我","麻烦","please"] where word.hasPrefix(polite) { word.removeFirst(polite.count) }
        for polite in ["一下","吧","please"] where word.hasSuffix(polite) { word.removeLast(polite.count) }
        if let line = lines[word] { return line }
        guard let last = last?.replacing(#/^(> scroll \w+) .*/#, with: { $0.output.1 + " 0.5" }) else { return nil }
        if ["再滚一点","继续滚","keepscrolling"].contains(word) { return last.contains("> scroll") ? last : nil }
        // Closing or opening one thing is no reason to go on with the next.
        if ["再来一点","再来一次","再来","more","abitmore","again"].contains(word) { return last.contains(#/cmd\+[wtrs]$/#) ? nil : last }
        guard ["退回一点","往回一点","回去一点","backabit","gobackabit"].contains(word) else { return nil }
        for (a, b) in [(" down ", " up "), ("+ 12", "- 12"), ("cmd+=", "cmd+-"), ("cmd+z", "shift+cmd+z")] {
            if last.contains(b) { return last.replacingOccurrences(of: b, with: a) }
            if last.contains(a) { return last.replacingOccurrences(of: a, with: b) }
        }
        return nil
    }
}
