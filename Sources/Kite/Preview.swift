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
                if !r.streaming || c == .decide { precondition((try! r.request("example")).url?.host == r.host) }
            }
        }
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
            try? await Task.sleep(for: .milliseconds(390))
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError(name) }
            view.cacheDisplay(in: view.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }
        func preview<V: View>(_ name: String, _ size: CGSize, _ content: V) async {
            let p = Panel("Kite Preview", NSRect(origin: .zero,size: size))
            p.appearance = NSAppearance(named:.aqua)
            let v = NSHostingView(rootView: content.frame(width:size.width,height:size.height))
            p.contentView = v
            p.center()
            p.order(.below,relativeTo:0)
            await store(name, view:v)
            p.orderOut(nil)
        }
        centerBar()
        window.order(.below,relativeTo:0)
        for name in ["dot","hover","live","connecting","idle","draft","listen","interject","compact","working","allow","longinput","reply","followup","long","speaking","spoken","error","access","takeover"] {
            s.reset()
            s.compact = !["idle","draft","interject","working","followup"].contains(name)
            s.hovering = name == "hover"
            s.connecting = name == "connecting"
            s.live = ["live","listen","interject","compact","working","allow","takeover"].contains(name)
            s.draft = ""
            switch name {
            case "draft": s.draft = "把上周的提案整理成三点"
            case "listen","interject":
                s.phase = .hearing; s.level = 0.83; s.transcript = "打开访达，找昨天的文稿"
                if name == "interject" { s.draft = "只要 PDF" }
            case "working","compact":
                s.phase = .thinking; s.sharing = "访达"; s.transcript = "找昨天写的计划书"
                if !s.compact { s.draft = "只找上周的" }
            case "allow","longinput":
                s.phase = .confirm; s.transcript = "打开上周的提案"
                s.pending = "访达 · 单击"; s.details = "季度提案.key"
                if name == "longinput" {
                    s.pending = "备忘录 · 输入"
                    s.details = "下次评审从使用者第一次开口开始，先看窗口定位是否准确，再检查能否随时接管操作。"
                }
            case "reply","followup": s.caption = "找到了两份文稿，最近修改的是「年度计划」。"
            case "long":
                s.caption = "上周的项目有三项变动。\n\n1. 调整封面图例，不再遮挡标题。\n2. 更新第 6 页的数据，保留原表格。\n3. 将演示时间缩短到 5 分钟。"
                s.expanded = true
            case "speaking": s.phase = .reading; s.caption = "六月第二周有两场评审。"
            case "spoken": s.caption = "第二场在周四下午三点。"; s.spokenRequest = "第二场是什么时候"
            case "error": s.phase = .failed; s.caption = "请先设置决策服务的密钥"; s.draft = "帮我总结这份文稿"; s.recovery = .service
            case "access": s.phase = .failed; s.caption = "允许录屏后才能查看窗口"; s.recovery = .access
            case "takeover": s.notice = "已接管"
            default: break
            }
            window.appearance = NSAppearance(named: ["hover","working","compact","reply","longinput","access","speaking"].contains(name) ? .darkAqua : .aqua)
            resize()
            await store(name, view:host)
        }
        window.orderOut(nil)
        s.reset(); s.live = false; s.draft = ""; s.compact = true
        s.history = [.init(request:"找到上周的提案", result:"文稿里有两份相关提案。", steps:["访达 · 单击","访达 · 滚动"]),
                     .init(request:"打开访达", result:"已打开应用", steps:[])]
        for (key,page) in [("general",Session.Page.general),("service",.service),("privacy",.access),("history",.history)] {
            await preview(key, SettingsView.size,SettingsView(s:s,page:page) {}.background(Color(nsColor:.windowBackgroundColor)))
        }
        s.servicePage = .speak
        s.settings.routes[2] = Route(.speak,.ali)
        await preview("speech", SettingsView.size,SettingsView(s:s,page:.service) {}.background(Color(nsColor:.windowBackgroundColor)))
        s.servicePage = .talk
        await preview("talk", SettingsView.size,SettingsView(s:s,page:.service) {}.background(Color(nsColor:.windowBackgroundColor)))
        s.servicePage = .decide
        var custom = Route(.decide,.custom)
        custom.wire = .messages
        custom.address = "https://api.anthropic.com/v1"
        custom.model = "claude-opus-5-6"
        s.settings.routes[1] = custom
        await preview("custom", SettingsView.size,SettingsView(s:s,page:.service) {}.background(Color(nsColor:.windowBackgroundColor)))
        await preview("ink", CGSize(width:320,height:80), Ink {})
        await preview("guide", CGSize(width:338,height:150),
                      Hint(guide:Guide(CGPoint(x:103,y:19), CGPoint(x:213,y:58), .ring, "先选中「图例」")))
        await preview("pointer", CGSize(width:250,height:140),
                      Hint(guide:Guide(CGPoint(x:110,y:32),.zero,.point,"打开「位置」")))
        NSApp.terminate(nil)
    }
}
#endif
