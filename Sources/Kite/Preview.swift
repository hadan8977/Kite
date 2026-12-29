#if DEBUG
import SwiftUI
import KiteCore

extension App {
    // Fixtures deliberately bypass credentials, permissions, devices and other windows.
    func snapshot(_ path: String) async {
        for c in Channel.allCases {
            for provider in Provider.allCases where provider != .custom && provider.supports(c) {
                var r = Route(c,provider)
                r.key = "fixture-secret"
                try! r.validate()
                precondition(!String(decoding:try! JSONEncoder().encode(r),as:UTF8.self).contains(r.key))
                if r.wire.socket && r.wire != .sauc { precondition((try! r.socket()).url?.host == r.host) }
                else if c == .decide || provider != .volc { precondition((try! r.request("example")).url?.host == r.host) }
            }
        }
        let old = #"[{"channel":"听写","provider":"Groq","model":"whisper-large-v3-turbo"},{"channel":"决策","provider":"MiniMax","model":"MiniMax-M3"},{"channel":"朗读","provider":"豆包","model":"seed-tts-2.0","voice":"kept","address":"","wire":"OpenAI Chat Completions"},{"channel":"实时对话","provider":"阶跃星辰"}]"#
        let upgrade = Preferences.restore(Data(old.utf8))
        precondition(upgrade.removed == [.listen, .decide, .talk])
        precondition(upgrade.routes[0].host == "api.groq.com" && upgrade.routes[0].model == "whisper-large-v3-turbo")
        precondition(upgrade.routes[1].address == "https://api.minimax.cn/anthropic/v1" && upgrade.routes[1].wire == .messages)
        precondition(upgrade.routes[2].voice == "kept" && upgrade.routes[2].wire == .sse)
        let keys = Preferences()
        keys.setKey(0, "first")
        keys.choose(2, .ali)
        keys.setKey(0, "replacement")
        keys.choose(2, .volc)
        precondition(keys.tts.key == "replacement" && keys.brain.key.isEmpty)
        keys.choose(0, .ali)
        keys.setKey(2, "")
        keys.choose(0, .volc)
        precondition(keys.asr.key.isEmpty)
        keys.choose(1, .deep)
        keys.setKey(1, "template-only")
        keys.editEndpoint(1, "https://manual.example/v1")
        precondition(keys.brain.provider == .custom && keys.brain.wire == .chat && keys.brain.key.isEmpty)
        keys.move(1, to: "https://one.example")
        keys.setKey(1, "only-one")
        keys.move(1, to: "https://two.example")
        precondition(keys.brain.key.isEmpty)
        let reply = #"{"action":"answer","text":"OK"}"#
        let response = [["type":"text","text":reply]]
        let fixtures: [Wire:Gateway.JSON] = [
            .chat:["choices":[["message":["content":reply]]]],
            .messages:["content":response],
            .responses:["output":[["type":"reasoning"],["type":"message","content":response]] as [Gateway.JSON]],
            .generate:["candidates":[["content":["parts":response]]]]
        ]
        for (wire,json) in fixtures {
            precondition((try! Gateway.decodeDecision(wire,json)).text == "OK")
        }
        let wav = Gateway.wave(Data(count:640))
        precondition(wav.count == 684 && wav.prefix(4) == Data("RIFF".utf8))
        let folder = URL(fileURLWithPath: path)
        let s = session
        func store(_ name: String, view: NSView) async {
            try? await Task.sleep(for: .milliseconds(650))
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError(name) }
            view.cacheDisplay(in: view.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }
        func preview<V: View>(_ name: String, _ size: CGSize, dark: Bool = false, _ content: V) async {
            let p = Panel("Kite Preview", NSRect(origin: .zero, size: size))
            p.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let v = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
            p.contentView = v
            p.center()
            p.order(.below, relativeTo: 0)
            await store(name, view: v)
            p.orderOut(nil)
        }
        centerBar()
        window.order(.below, relativeTo: 0)
        for name in ["rest","live","connecting","input","draft","listen","interject","look","think","act","confirm","confirm-draft","typing","keypress",
                     "reply","long","followup","speaking","spoken","service","access","failed","notice"] {
            s.reset()
            s.level = 0
            s.compact = !["input","draft","interject","followup"].contains(name)
            s.connecting = name == "connecting"
            s.live = ["live","listen","interject","act","confirm","notice"].contains(name)
            s.draft = ""
            switch name {
            case "live": s.level = 0.3
            case "draft": s.draft = "把上周的提案整理成三点"
            case "listen", "interject":
                s.phase = .hearing; s.level = 0.83; s.transcript = "打开访达，找昨天的文稿"
                if name == "interject" { s.draft = "只要 PDF" }
            case "look": s.phase = .thinking; s.sharing = "访达"
            case "think": s.phase = .thinking
            case "act": s.phase = .acting; s.sharing = "访达"
            case "confirm": s.phase = .confirm; s.pending = "访达 · 单击"; s.details = "季度提案.key"
            case "confirm-draft":
                s.compact = false; s.draft = "改成打开 PDF"
                s.phase = .confirm; s.pending = "访达 · 单击"; s.details = "季度提案.key"
            case "typing":
                s.phase = .confirm; s.pending = "备忘录 · 输入"
                s.details = "下次评审从使用者第一次开口开始，先看窗口定位是否准确，再检查能否随时接管操作。"
            case "keypress": s.phase = .confirm; s.pending = "备忘录 · 按键"; s.details = "回车"
            case "reply": s.caption = "第二场在周四下午三点。"
            case "long", "followup":
                s.caption = "上周的项目有三项变动。\n\n1. 封面图例不再遮挡标题。\n2. 第 6 页的数据已更新，原表格保留。\n3. 演示时间缩短到 5 分钟。"
                s.history = [.init(request: "上周的项目有什么变动", result: s.caption, steps: [])]
            case "speaking": s.phase = .reading; s.caption = "六月第二周有两场评审。"
            case "spoken": s.caption = "第二场在周四下午三点。"; s.spokenRequest = "第二场是什么时候"
            case "service": s.phase = .failed; s.caption = "还没有接入服务"; s.recovery = .open(.service)
            case "access": s.phase = .failed; s.caption = "录屏未允许"; s.recovery = .open(.general)
            case "failed": s.phase = .failed; s.caption = "网络断开了"; s.draft = "帮我总结这份文稿"; s.recovery = .retry
            case "notice": s.notice = "已接管"
            default: break
            }
            window.appearance = NSAppearance(named: ["connecting","look","typing","long","access","notice"].contains(name) ? .darkAqua : .aqua)
            resize()
            await store(name, view: host)
        }
        window.orderOut(nil)
        s.reset(); s.history = []; s.live = false; s.draft = ""; s.compact = true
        await preview("settings-history-empty", SettingsView.size, SettingsView(s: s, page: .history))
        s.history = [.init(request: "找到上周的提案", result: "文稿里有两份相关提案。", steps: ["访达 · 单击","访达 · 滚动"]),
                     .init(request: "打开访达", result: "已打开应用", steps: [])]
        await preview("settings-general", SettingsView.size, SettingsView(s: s, page: .general))
        await preview("settings-general-dark", SettingsView.size, dark: true, SettingsView(s: s, page: .general))
        await preview("settings-history", SettingsView.size, SettingsView(s: s, page: .history))
        await preview("settings-service", SettingsView.size, SettingsView(s: s, page: .service))
        for lane in [Channel.listen,.speak,.talk] {
            await preview("settings-\(lane.index)", SettingsView.size, SettingsView(s: s, page: .service, lane: lane))
        }
        s.settings.setKey(0, "fixture-secret")
        s.settings.choose(1, .custom, format: .messages)
        s.settings.move(1, to: "https://api.anthropic.com/v1")
        s.settings.routes[1].model = "claude-opus-5-6"
        await preview("settings-custom", SettingsView.size, SettingsView(s: s, page: .service))
        let frame = settingsWindow(.general)
        frame.isReleasedWhenClosed = false
        frame.center()
        frame.order(.below, relativeTo: 0)
        if let whole = frame.contentView?.superview { await store("settings-window", view: whole) }
        frame.orderOut(nil)
        let fresh = Preferences()
        for step in 0...2 {
            let tour = Tour()
            tour.step = step
            if step == 1 { fresh.adopt(.ai) }
            await preview("welcome-\(step + 1)", Welcome.size, Welcome(tour: tour, p: fresh, shortcut: true) {})
            if step == 1 {
                fresh.adopt(.claude)
                precondition(fresh.brain.provider == .claude && fresh.asr.provider == .eleven && fresh.tts.provider == .eleven)
                await preview("welcome-2-claude", Welcome.size, Welcome(tour: tour, p: fresh, shortcut: true) {})
                fresh.adopt(.volc)
                await preview("welcome-2-doubao", Welcome.size, dark: true, Welcome(tour: tour, p: fresh, shortcut: true) {})
            }
        }
        await preview("welcome-1-dark", Welcome.size, dark: true, Welcome(tour: Tour(), p: fresh, shortcut: true) {})
        await preview("ink", CGSize(width: 320, height: 80), Ink {})
        await preview("guide", CGSize(width: 338, height: 150),
                      Hint(guide: Guide(CGPoint(x: 103, y: 19), CGPoint(x: 213, y: 58), .ring, "先选中「图例」")))
        await preview("pointer", CGSize(width: 250, height: 140), Hint(guide: Guide(CGPoint(x: 110, y: 32), .zero, .point, "打开「位置」")))
        await preview("logo", CGSize(width: 160, height: 160), KiteMark().fill(KiteMark.blue))
        NSApp.terminate(nil)
    }
}
#endif
