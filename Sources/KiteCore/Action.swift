import Foundation

// What a model writes back. Plain text is speech. A line that opens with ">" is one action.
public struct Action: Equatable, Sendable {
    public enum Verb: String, Sendable {
        case open, read, save, mv, rm, run, click, pick, double, triple, right, move, drag, scroll, type, key
        case point, ring, box, underline, arrow
        case say, ask, wait, think, done, note, remember, forget
        public var usesMouse: Bool { [.click, .pick, .double, .triple, .right, .move, .drag, .scroll].contains(self) }
        // Shows something to the user and touches nothing.
        public var marks: Bool { [.point, .ring, .box, .underline, .arrow].contains(self) }
        // Safe to start before the sentence is over.
        public var harmless: Bool { marks || [.open, .scroll, .move, .read, .note].contains(self) }
    }
    public let verb: Verb
    public var at: [Double], text: String
    public init(verb: Verb, at: [Double] = [], text: String = "") { self.verb = verb; self.at = at; self.text = text }

    // A line without its place, which is worth nothing once the screen has moved on. Read again, a wrong one is only taken for right.
    public static func placeless(_ line: String) -> String {
        line.replacing(#/^(\s*[>＞]\s*[a-z]+)\s+@?\d[\d.]*[\s,，]+\d[\d.]*(?:[\s,，]+\d[\d.]*[\s,，]+\d[\d.]*)?(?=\s|$)/#) { String($0.output.1) }
    }
    public static func marked(_ line: String) -> Bool { line.first { !$0.isWhitespace }.map { ">＞".contains($0) } ?? false }
    public static func parse(_ line: String) -> Action? {
        guard marked(line) else { return nil }
        var rest = line.drop { $0.isWhitespace || ">＞".contains($0) }
        // "> cmd+a" can only mean the keys.
        let first = rest.prefix { !$0.isWhitespace }
        if first.contains("+") { return Action(verb: .key, text: String(first)) }
        let letters = rest.prefix { $0.isLetter }
        guard let verb = Verb(rawValue: letters.lowercased()) else { return nil }
        var action = Action(verb: verb)
        rest = rest[letters.endIndex...]
        // Words may stand beside what they are about.
        if verb == .say, let place = rest.prefixMatch(of: #/\s*@\s*(\d{1,4})[\s,，]+(\d{1,4})\s+/#), let x = Double(place.1), let y = Double(place.2), max(x, y) <= 1000 {
            action.at = [x, y]; rest = rest[place.range.upperBound...]
        }
        // "> right click 450 238" is how anyone would say it.
        if [.double, .triple, .right].contains(verb), let word = rest.prefixMatch(of: #/[\s-]*click\b/#) { rest = rest[word.range.upperBound...] }
        let needsEnd = verb == .drag || (verb.marks && verb != .point)
        let numbers = needsEnd ? 4 : (verb.usesMouse || verb.marks ? 2 : 0)
        var coordinates = rest
        // Without a place the name alone has to do. The digits in "12月29日" are part of a name.
        if numbers == 2, verb.usesMouse, verb != .scroll, !rest.contains(#/^[\s(（\[]*(x\s*[:=]\s*)?-?\d[\d.]*\s*[,，\s]\s*(y\s*[:=]\s*)?-?\d/#) {
            action.at = [0, 0]
            guard rest.contains(where: { !$0.isWhitespace }) else { return nil }
        }
        for _ in 0..<max(0, numbers - action.at.count) {
            let digits = coordinates.drop { !$0.isNumber && $0 != "-" }.prefix { $0.isNumber || "-.".contains($0) }
            guard let n = Double(digits), (0...1000).contains(n) else {
                // A ring with only a centre still says where.
                guard verb.marks, action.at.count >= 2 else { return nil }
                action = Action(verb: .point, at: Array(action.at.prefix(2)))
                break
            }
            action.at.append(n)
            coordinates = coordinates[digits.endIndex...]
            if action.at.count.isMultiple(of: 2) { rest = coordinates }
        }
        // Only coordinates leave separators behind. "> type ," means the comma, and a bare "> type" the space it trimmed away.
        var text = (numbers == 0 ? rest : rest.drop { ") ，,\t".contains($0) }).trimmingCharacters(in: .whitespaces)
        if verb == .type && text.isEmpty { text = " " }
        for (a, b) in [("\"", "\""), ("“", "”"), ("「", "」")] where verb != .run && text.count > 1 && text.hasPrefix(a) && text.hasSuffix(b) {
            text = String(text.dropFirst().dropLast())
        }
        if text.isEmpty && [.open, .read, .save, .mv, .rm, .run, .type, .key, .say, .ask, .note, .remember, .forget].contains(verb) { return nil }
        if verb == .run { text = text.trimmingCharacters(in: .newlines) }
        action.text = verb == .type || verb == .save && !text.contains("\n") ? text.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t") : text
        return action
    }

    private static var quoted: Regex<Substring> { #/“[^”]*”|「[^」]*」|"[^"]*"/# }
    // Words on a control that send, spend or destroy. The model is told to ask first; this holds when it forgets.
    // Known words are the best there is without a decision model: asked to name the deed itself the model was right 3 times in 22, and asked about a name alone 25 in 44.
    // What a yes was for. A yes to sending says nothing about deleting. What stands in quotes is a message or a name, not a deed.
    public static func kinds(_ text: String) -> Set<Int> {
        let text = text.lowercased().replacing(quoted, with: "").replacing(#/发(现|生|票|展|烧|明|布会)|[开出]发|[交应对]付/#, with: "")
        let groups = [["发", "回车", "press return", "send", "post", "publish"], ["删", "清", "抹", "卸载", "废纸篓", "trash", "delete", "erase", "uninstall"],
                      ["付", "买", "下单", "提交订单", "转账", "pay", "buy", "purchase", "checkout", "place order", "place your order"], ["提交", "submit"], ["允许", "授权", "allow"],
                      ["清倒", "清空", "抹", "永久", "立即删", "empty", "erase", "permanent", "delete immediately"]]
        return Set(groups.indices.filter { groups[$0].contains(where: text.contains) })
    }
    // Money, permissions and what no Trash keeps.
    public static let grave: Set = [2, 4, 5]
    // What the user has asked for in so many words, the latest word last. "先别提交" takes it back, and a draft is not to be sent.
    public static func asked(_ goals: [String]) -> Set<Int> {
        goals.flatMap { $0.lowercased().replacing(quoted, with: "").split { "，。；！？,;!?\n".contains($0) } }.reduce(into: Set<Int>()) { asked, clause in
            let part = String(clause)
            var deeds = kinds(part)
            if part.contains(#/(给|跟|和)(?!我)[^我]{1,12}说|(告诉|通知|转给|回复)(?!我)|回(他|她|一|个)|(^\s*|\b(please|and|then|you|to|just|also)\s+)(tell|reply|email|message|text)\b(?! me)/#),
               !part.contains(#/草稿|起草|草拟|\bdraft/#) { deeds.insert(0) }
            if part.contains(#/别(?!的|人)|不|等我|n['’]t\b|\b(not|never|without|until|before)\b/#) { asked.subtract(deeds) } else { asked.formUnion(deeds) }
        }.subtracting(grave)
    }
    public static func weighty(_ label: String) -> Bool {
        let word = Command.clean(label), first = label.lowercased().split { !$0.isLetter }.first.map(String.init) ?? ""
        // "最近删除", "版本发布", "已发送" and "支付渠道" are places, not deeds. "删除记录" may be either.
        if ["最近", "最新", "已", "未", "待", "版本"].contains(where: word.hasPrefix) || word.contains("发布会")
            || word.contains(#/^(支付|付款|发布|发表|发送|购买|提交|转账|授权).*(宝|渠道|方式|记录|日志|状态|时间|设置|管理|明细|历史|率|人数|金额|会)$/#) { return false }
        return ["发送","发布","发表","删除","清空","清倒","抹掉","卸载","付款","支付","购买","下单","提交","转账","移到废纸篓","允许","授权"].contains { word.contains($0) && word.count <= $0.count + 8 }
            || ["movetotrash","dontallow","placeorder","placeyourorder"].contains(where: word.hasPrefix) || word.count < 24 && !word.contains(#/^post(?!$|now|all|reply|comment|anyway)/#) && ["allow","send","post","publish","delete","erase","empty","pay","buy","purchase","submit","checkout","uninstall"].contains(first)
    }
}

// Cuts a stream into lines. A file or a script in the making comes out as one piece.
public struct Lines {
    private var rest = "", thinking = false, call = "", file: [String]?
    public init() {}
    // The line that is still being written, for words that are shown as they come.
    public var open: String { file == nil && !thinking && call.isEmpty ? rest.trimmingCharacters(in: .whitespaces) : "" }
    public mutating func feed(_ text: String, last: Bool = false) -> [String] {
        rest += text
        var parts = rest.split(separator: "\n", omittingEmptySubsequences: false)
        rest = last ? "" : String(parts.removeLast())
        return parts.compactMap { take(String($0)) } + (last && file != nil ? ["> end is missing, so nothing was done"] : [])
    }
    private mutating func take(_ part: String) -> String? {
        // Some models close a line with a tag of their own.
        let line = part.trimmingCharacters(in: .whitespaces).replacing(#/^([>＞].*?)(<\/(br|parameter|invoke|\s*｜DSML｜[^>]*)>)+$/#) { String($0.output.1) }
        if file != nil {
            guard line.wholeMatch(of: #/[>＞]\s*end/#) != nil else { file?.append(part); return nil }
            defer { file = nil }
            return file?.joined(separator: "\n")
        }
        // Switched off, a model can still think in its reply. The drafts in there are no orders.
        if line.contains(#/^<\w*(think|analysis|summary|reasoning)\w*>/#) { thinking = true }
        if thinking { thinking = !line.contains(#/<\/\w*(think|analysis|summary|reasoning)\w*>/#); return nil }
        // Models at times fall back on their own tool-call tags. The same line is in there.
        if !call.isEmpty || line.contains(#/^<\/?(｜DSML｜\s*)?(tool_calls?|tool_use|function_calls|calls|invoke|parameter)\b/#) {
            call += part + "\n"
            guard line.contains(#/<\/(｜DSML｜\s*)?(tool_calls?|tool_use|function_calls|calls|invoke)>/#),
                  call.matches(of: #/<(｜DSML｜\s*)?parameter\b/#).count <= call.matches(of: #/<\/(｜DSML｜\s*)?parameter>/#).count else { return nil }
            defer { call = "" }
            // Or as JSON, whose values come in the order they were written.
            if let match = call.firstMatch(of: #/"name"\s*:\s*"(\w+)"\s*,\s*"(input|arguments|parameters)"\s*:\s*\{(?<values>(?s:.*))\}/#) {
                let values = match.values.matches(of: #/"\w+"\s*:\s*(?<value>"(\\.|[^"\\])*"|-?[\d.]+)/#).map { value in
                    (try? JSONDecoder().decode(String.self, from: Data(value.output.value.utf8))) ?? String(value.output.value)
                }
                return "> \(match.1) " + values.joined(separator: match.1 == "save" ? "\n" : " ")
            }
            guard let verb = call.firstMatch(of: #/invoke name="(\w+)"/#)?.1 else { return nil }
            let values = call.matches(of: #/parameter name="(?<name>\w+)"[^>]*>(?<value>(?s:.*?))<\/(｜DSML｜\s*)?parameter>/#).map(\.output).filter { $0.name != "action" }.map(\.value)
            return "> \(verb) " + values.joined(separator: verb == "save" ? "\n" : " ")
        }
        if Action.parse(line)?.verb == .save || line.wholeMatch(of: #/[>＞]\s*run/#) != nil { file = [line]; return nil }
        return line.isEmpty ? nil : line
    }
}
