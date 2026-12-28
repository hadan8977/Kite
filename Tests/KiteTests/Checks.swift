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

        check(Command.firstClause("打开 Finder，然后找文件") == "com.apple.finder")
        check(Command.firstClause("别打开 Finder，先等等") == nil)
        check(Command.stop("等一下！"))
        check(Command.stop("打开访达，等一下。"))
        check(Command.firstClause("打开访达，等一下。") == nil)
        check(!Command.stop("不要停止播放"))
        check(try Proposal.parse(#"{"action":"point","x":20,"y":40,"mark":"ring","x2":60,"y2":90}"#).mark == .ring)
        check((try? Proposal.parse(#"{"action":"point","x":20,"y":40,"mark":"arrow","x2":1600,"y2":90}"#)) == nil)
        check((try? Proposal.parse(#"{"action":"click","x":-1,"y":5}"#)) == nil)
        check((try? Proposal.parse(#"{"action":"shell","text":"ls"}"#)) == nil)
        check(try Proposal.parse(#"{"action":"key","text":"return"}"#).needsConsent)
        print("KiteChecks passed · audio gating, binary ASR, SSE, command routing and consent")
    }
}
