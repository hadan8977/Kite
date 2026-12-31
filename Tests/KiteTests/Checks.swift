import Foundation
import KiteCore

@main enum Checks {
    static func check(_ valid: Bool, line: Int = #line) {
        precondition(valid, "KiteChecks failed at line \(line)")
    }

    static func main() throws {
        let frame = Data(count: 640)
        var gate = VoiceGate()
        for _ in 0..<40 { check(gate.push(frame, rms: 0.001) == nil) }
        check(gate.push(frame, rms: 0.06) == nil)
        guard case .begin(let data) = gate.push(frame, rms: 0.06) else { fatalError("Onset missed") }
        check(data.count == 6400 && data.startIndex == 0)
        check(data.subdata(in: 0..<640) == frame)
        for _ in 0..<19 { guard case .more = gate.push(frame, rms: 0) else { fatalError("Early cutoff") } }
        guard case .end = gate.push(frame, rms: 0) else { fatalError("Missing end") }

        for bytes in [640,960] {
            let pcm = Data(count: bytes)
            var active = VoiceGate()
            for _ in 0..<4 { check(active.push(pcm, rms: 0.07, interrupting: true) == nil) }
            for _ in 0..<8 { check(active.push(pcm, rms: 0, interrupting: true) == nil) }
            for _ in 0..<4 { check(active.push(pcm, rms: 0.07, interrupting: true) == nil) }
            guard case .begin(let voice) = active.push(pcm, rms: 0.07, interrupting: true) else { fatalError("Interruption missed") }
            check(voice.count == 13 * bytes)
            var interrupted = VoiceGate()
            for _ in 0..<20 { _ = interrupted.push(pcm,rms:0.07) }
            interrupted.cut()
            for _ in 0..<6 { check(interrupted.push(pcm,rms:0.001) == nil) }
            check(interrupted.push(pcm,rms:0.07) == nil)
            guard case .begin(let head) = interrupted.push(pcm,rms:0.07) else { fatalError("Restart lost") }
            check(head.count == 2 * bytes)
            for _ in 0..<14 { guard case .more = interrupted.push(pcm,rms:0,shortCommand:true) else { fatalError("Cut short") } }
            guard case .end = interrupted.push(pcm,rms:0,shortCommand:true) else { fatalError("No short endpoint") }
            var endings = 0
            for _ in 0..<1750 {
                if case .end = interrupted.push(pcm,rms:0.07) { endings += 1 }
            }
            check(endings == 1)
            for _ in 0..<6 { _ = interrupted.push(pcm,rms:0.001) }
            check(interrupted.push(pcm,rms:0.07) == nil)
            guard case .begin = interrupted.push(pcm,rms:0.07) else { fatalError("Quiet gap lost") }
        }

        check(Array(try Speech.configuration().prefix(8)) == [17,17,16,0,0,0,0,1])
        let end = Speech.packet(frame, number: -2)
        check(Array(end.prefix(12)) == [17,35,0,0,255,255,255,254,0,0,2,128])
        let json = Data(#"{"result":{"text":"打开访达","utterances":[{"definite":true,"text":"打开访达"}]}}"#.utf8)
        var reply = Speech.packet(json, number: 2)
        reply[1] = 0x93; reply[2] = 0x10
        let result = try Speech.decode(reply) { $0 }
        check(result.stable == "打开访达" && result.final)
        check((try? Speech.decode(reply.dropLast()) { $0 }) == nil)
        guard case .audio(let pcm) = try Speech.tts(#"data: {"code":0,"data":"AAE="}"#) else { fatalError("Missing TTS data") }
        check(pcm == Data([0,1]))

        check(Command.app("打开 Finder。") == "finder" && Command.app("别打开访达") == nil)
        check(Command.instant("请往下滚一下。") == "> scroll down 0.8" && Command.instant("Undo that!") == "> key cmd+z" && Command.instant("保存到桌面") == nil)
        let down = Command.instant("再往下一点。"), up = Command.instant("A little further up!")
        check(down == "> scroll down 0.4" && up == "> scroll up 0.4")
        check(Command.instant("more") == nil && Command.instant("往回一点") == nil)
        let again = Command.instant("再来一点", after: down), back = Command.instant("Go back a bit.", after: again)
        check(again == "> scroll down 0.5" && back == "> scroll up 0.5")
        check(Command.instant("keep scrolling", after: back) == back && Command.instant("退回一点", after: up) == again)
        for words in ["再来一点咖啡","play the video about cats","下一个标签页是什么","enter my name"] { check(Command.instant(words, after: down) == nil) }
        check(Command.instant("切到下一个标签页") == "> key ctrl+tab" && Command.instant("Previous tab.") == "> key ctrl+shift+tab")
        // Return may send, and "按下" is how many sentences begin.
        for words in ["回车","enter","按下","按左"] { check(Command.instant(words) == nil) }
        check(Command.instant("按空格") == "> key space" && Command.instant("向上键") == "> key up" && Command.instant("press right") == "> key right")
        // What has no opposite is done once.
        let closed = Command.instant("close tab"), redone = Command.instant("redo")
        for words in ["more","再来一次","keep scrolling"] { check(Command.instant(words, after: closed) == nil) }
        check(Command.instant("again", after: redone) == redone && Command.instant("back a bit", after: redone) == Command.instant("undo"))
        check(Command.instant("继续播放") == "> key play" && Command.instant("pause the music") == "> key play")
        check(Command.instant("切歌") == "> key next" && Command.instant("previous track") == "> key previous")
        for words in ["暂停","pause"] { check(Command.stop(words) && Command.instant(words) == nil) }
        for words in ["volume up","静音","play pause","下一首","previous song"] { check(Command.aside(Command.instant(words) ?? "")) }
        check(!Command.aside("> key return") && !Command.aside("> scroll down 0.8") && !Command.aside("> run ls"))
        check(Command.stop("等一下！") && Command.stop("打开访达，等一下。") && !Command.stop("不要停止播放"))
        check(Command.stop("Please stop!") && Command.stop("Never mind.") && !Command.stop("stop the music"))
        check(Command.allows("Go ahead.") && !Command.allows("Yes, but wait"))
        check(Command.nods("OK, thank you!") && !Command.nods("Okay, open Mail"))
        check(Command.resumes("Keep going!") && !Command.resumes("Continue the playlist"))
        check(Command.app("Please open System Settings.") == "systemsettings" && Command.app("Switch to Finder") == "finder")
        check(Command.app("open the door article in Safari") == nil && Command.app("OpenAI") == nil)
        check(Action.parse("> click 235 489 发送") == Action(verb: .click, at: [235, 489], text: "发送"))
        check(Action.parse(">click(100, 200)")?.at == [100, 200] && Action.parse("> scroll 500 400 down 3")?.text == "down 3")
        check(Action.parse("> type \"第一行\\n第二行\"")?.text == "第一行\n第二行")
        check(Action.parse("> drag 1 2 3 4")?.at.count == 4 && Action.parse("> done")?.verb == .done)
        check(Action.parse("click 1 2") == nil && Action.parse("> click 日期：12月29日 周二")?.at == [0, 0] && Action.parse("> shell ls") == nil)
        check(Command.alike("删除按钮", "删除（垃圾桶）") && Command.alike("林小满的邮件", "林小满，周四评审时间") && Command.alike("×", "×"))
        check(!Command.alike("删除图标", "归档图标") && !Command.alike("林小满的邮件", "林小雨，团建报名") && !Command.alike("发送", ""))
        check(!Command.alike("预算.txt", "合同.txt") && Command.alike("预算.txt 到归档", "预算.txt") && !Command.alike("预算.txt 到归档", "季度提案-旧.txt"))
        check(Action.parse("> mv ~/a b.txt ~/c/")?.text == "~/a b.txt ~/c/" && Action.parse("> move 1 2")?.verb == .move)
        check(Action.parse("> click 99999999999999999999 100 x") == nil)
        check(!Action.kinds("把报价单发给王总").isDisjoint(with: Action.kinds("发送")) && Action.kinds("把报价单发给王总").isDisjoint(with: Action.kinds("删除")))
        check(Action.parse("> cmd+a 全选旧名") == Action(verb: .key, text: "cmd+a"))
        check(Action.parse("> right click 450 238 a.txt") == Action(verb: .right, at: [450, 238], text: "a.txt"))
        check(Action.parse("> type ,")?.text == "," && Action.parse("> type")?.text == " ")
        check(Action.parse("> ring 962 958 废纸篓") == Action(verb: .point, at: [962, 958], text: "废纸篓"))
        check(Action.parse("> say @320 410 就在这里") == Action(verb: .say, at: [320, 410], text: "就在这里") && Action.parse("> say 12 30 分钟")?.text == "12 30 分钟")
        let send = Action.kinds("发送"), delete = Action.kinds("删除")
        check(Action.asked(["把报价单发给王总"]) == send && Action.asked(["跟小王说我晚点到"]) == send && Action.asked(["来了跟我说一声"]).isEmpty)
        check(Action.asked(["把表填好，先别提交"]).isEmpty && Action.asked(["发给王总", "等我看过再发"]).isEmpty && Action.asked(["看看有什么新发现"]).isEmpty)
        check(Action.asked(["旧备份删了吧", "签字版留着，别的删"]) == delete && Action.asked(["付款"]).isEmpty && Action.asked(["先别发", "好，发吧"]) == send)
        check(Action.asked(["Email Alice the file"]) == send && Action.asked(["Draft an email to Alice"]).isEmpty && Action.asked(["起草一封回复给他"]).isEmpty)
        check(Action.asked(["解释一下“删除”这个词"]).isEmpty)
        check(["> drag 921 646 760 360 sun", "> click (12, 30) 12月29日", "> say @430 610 Done", "> scroll 500 400 down 0.5", "> wait 5 for it", "> key cmd+1"].map(Action.placeless)
            == ["> drag sun", "> click (12, 30) 12月29日", "> say Done", "> scroll down 0.5", "> wait 5 for it", "> key cmd+1"])
        // A payment in the small print, a permanent deletion and the Trash are never taken as read. A message that mentions money is still a message.
        for text in ["Submit order? You will pay $50.", "清倒废纸篓", "Empty Trash", "立即删除", "Delete Immediately", "提交订单"] { check(!Action.kinds(text).isDisjoint(with: Action.grave)) }
        check(Action.kinds("发送“我付过款了”给王总？") == send && Action.weighty("清倒废纸篓") && Action.weighty("Empty Trash") && Action.weighty("Place Order"))
        check(!Action.weighty("Post Malone") && Action.weighty("Post") && !Action.weighty("最新发布") && !Action.weighty("飞书&豆包工作生态群 明天提交方案给大家看"))
        var lines = Lines()
        check(lines.feed("好的\n> click 1") == ["好的"] && lines.open == "> click 1" && lines.feed(" 2 存储\n") == ["> click 1 2 存储"])
        check(lines.feed("<｜DSML｜ calls>\n<｜DSML｜ invoke name=\"think\">\n先想想。\n</｜DSML｜ parameter>\n</｜DSML｜ invoke>\n</｜DSML｜ calls>\n") == ["> think "])
        check(lines.feed("<tool_use>\n{\"name\": \"click\", \"input\": {\"x\": 157, \"y\": 220, \"text\": \"A \\\"b\\\"\"}}\n</tool_use>\n> done\n") == ["> click 157 220 A \"b\"", "> done"])
        check(lines.feed("<tool_call>\n<invoke name=\"read\">\n<parameter name=\"path\">~/Desktop</parameter>\n</invoke>\n</tool_call>\n> done\n") == ["> read ~/Desktop", "> done"])
        check(lines.feed("<｜DSML｜ invoke name=\"click\">\n<｜DSML｜ parameter name=\"x\">157</｜DSML｜ parameter>\n<｜DSML｜ parameter name=\"y\">220</｜DSML｜ parameter>\n</｜DSML｜ invoke>\n</｜DSML｜ calls>", last: true) == ["> click 157 220"])
        check(lines.feed("<｜DSML｜ calls>\n<｜DSML｜ invoke name=\"save\">\n<｜DSML｜ parameter name=\"path\">~/a.html</｜DSML｜ parameter>\n<｜DSML｜ parameter name=\"text\"><a>\n  <b></｜DSML｜ parameter>\n</｜DSML｜ invoke>\n</｜DSML｜ calls>\n") == ["> save ~/a.html\n<a>\n  <b>"])
        check(lines.feed("<think>\n> click 1 2 a\n</think>\n> done\n") == ["> done"])
        check(lines.feed("<previous_reasoning>\n> key return\n</previous_reasoning>\n> done\n") == ["> done"])
        check(lines.feed("> save ~/a.html <html>\n  <p>\n> end\n好了\n") == ["> save ~/a.html <html>\n  <p>", "好了"])
        check(!Action.weighty("版本发布") && !Action.weighty("最近删除") && Action.weighty("继续删除") && Action.weighty("保存并发布"))
        check(lines.feed("> save ~/a.md\n> key cmd+w\n> end\n") == ["> save ~/a.md\n> key cmd+w"])
        check(lines.feed("> save ~/a.html <!DOCTYPE html>", last: true) == ["> end is missing, so nothing was done"])
        // A fan runs, someone speaks over it, and it is heard and comes to an end.
        var room = VoiceGate(), heard = 0
        for i in 0..<400 { switch room.push(frame, rms: (200..<240).contains(i) ? 0.1 : 0.018 + Double(i % 3) * 0.001) { case .begin: heard += 1; case .end: heard += 10; default: break } }
        check(heard == 11)
        var script = Lines()
        check(script.feed("> run ls ~ | grep a</｜DSML｜ parameter>\n> run which a</br>\n") == ["> run ls ~ | grep a", "> run which a"])
        check(script.feed("> run ls -l > ~/a.txt\n> run\nfor i in 1 2; do\n  echo $i\ndone\n> end\n") == ["> run ls -l > ~/a.txt", "> run\nfor i in 1 2; do\n  echo $i\ndone"])
        check(Action.parse("> run\nfor i in 1 2; do\n  echo $i\ndone") == Action(verb: .run, text: "for i in 1 2; do\n  echo $i\ndone") && Action.parse("> run") == nil)
        check(Action.weighty("发送(⌘↩)") && Action.weighty("Delete") && !Action.weighty("收件箱") && !Action.weighty("Sender"))
        check(Action.weighty("不允许") && Action.weighty("Don’t Allow") && Action.weighty("Allow") && !Action.weighty("Allowance"))
        check(Command.allows("send it", "Send “Hi” in Mail") && !Command.allows("send it", "Delete a.txt") && Command.allows("好", "删除"))
        check(["mv ~/Desktop/a.txt ~/Desktop/b/", "bash -c 'rm -rf $HOME/Downloads/x'", "cd ~/Desktop && mv a.png b/", "mv \"/Users/me/Documents/a b.txt\" /tmp"].allSatisfy(Command.rearranges))
        check(!["mv /tmp/a.gif ~/Desktop/", "cd ~/Desktop && ffmpeg -i a.mov a.gif; rm -rf /tmp/frames", "mkdir -p ~/Desktop/new", "ls ~/Desktop"].contains(where: Command.rearranges))
        check(!Action.weighty("支付渠道") && !Action.weighty("支付宝") && Action.weighty("支付 ¥128") && Action.weighty("删除记录") && Action.weighty("发布"))
        print("KiteChecks passed · audio gating, binary ASR, SSE, actions and commands")
    }
}
