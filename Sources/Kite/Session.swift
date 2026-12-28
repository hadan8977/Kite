import AppKit
import AVFoundation
import KiteCore
import os

@MainActor final class Session: ObservableObject {
    enum Phase { case idle, starting, hearing, thinking, acting, confirm, reading, failed }
    @Published var phase: Phase = .idle
    @Published var live = false
    @Published var compact = false
    @Published var caption = ""
    @Published var transcript = ""
    @Published var level = 0.0
    @Published var draft = ""
    @Published var pending = ""
    var busy: Bool { phase != .idle && phase != .failed }
    var settings = Preferences()
    var showMarker: (CGPoint) -> Void = { _ in }
    var clearMarker: () -> Void = {}
    var layout: () -> Void = {}
    var openSettings: () -> Void = {}
    private let sound = Sound()
    private var work: Task<Void, Never>?
    private var feed: Doubao.Samples.Continuation?
    private var approval: CheckedContinuation<Bool, Never>?
    private var turn = 0
    private var micID = 0
    private var previous = ""
    private let log = Logger(subsystem: "app.kite.desktop", category: "latency")
    private var onset = ContinuousClock.now

    func measure(_ stage: String) {
        let duration = onset.duration(to: .now).components
        let ms = duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000
        log.info("turn \(self.turn) \(stage, privacy: .public) \(ms) ms")
    }

    func reset() {
        turn += 1
        work?.cancel()
        work = nil
        feed?.finish()
        feed = nil
        approval?.resume(returning: false)
        approval = nil
        sound.silence()
        clearMarker()
        pending = ""
        phase = .idle
        transcript = ""
        caption = ""
    }

    func stop(_ message: String = "已停止") {
        let start = ContinuousClock.now
        reset()
        caption = message
        layout()
        log.info("stop \(String(describing: start.duration(to: .now)), privacy: .public)")
    }

    func endSession() {
        micID += 1
        live = false
        reset()
        sound.shutdown()
        level = 0
        previous = ""
        compact = false
        layout()
    }

    func toggleMic() {
        if live || phase == .starting {
            if phase == .hearing || phase == .starting { reset() }
            micID += 1; live = false; level = 0
            sound.shutdown()
            layout()
            return
        }
        guard !settings.voice.isEmpty else { openSettings(); return }
        reset()
        phase = .starting
        layout()
        micID += 1
        let token = micID
        let id = turn
        work = Task { [self] in
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard turn == id else { return }
            do {
                guard allowed else { throw Issue.hint("请在设置中允许麦克风") }
                try sound.mic { [weak self] event, rms in
                    guard let self, self.micID == token, self.live else { return }
                    self.input(event, rms: rms)
                }
                live = true
                phase = .idle
                layout()
            } catch {
                sound.shutdown()
                fail(error, id)
            }
        }
    }

    private func fail(_ error: Error, _ id: Int) {
        guard turn == id else { return }
        reset()
        phase = .failed
        compact = false
        caption = (error as? Issue)?.errorDescription ?? (error as? URLError)?.localizedDescription ?? "操作中断，请检查连接或权限"
        layout()
    }

    private func input(_ event: VoiceGate.Event?, rms: Double) {
        let next = min(1, rms * 12)
        if abs(level - next) > 0.07 || (next < 0.03 && level >= 0.03) { level = next }
        guard let event else { return }
        switch event {
        case .begin(let data):
            onset = .now
            reset()
            measure("voice-gated")
            phase = .hearing
            layout()
            let (samples, writer) = Doubao.Samples.makeStream()
            feed = writer
            writer.yield((data,false))
            let id = turn
            work = Task { [self] in
                var early: String?
                var opening: Task<Void, Error>?
                var candidate: String?
                defer { opening?.cancel() }
                do {
                    let phrase = try await Doubao.listen(key: settings.voice, input: samples) { [weak self] result in
                        guard let self, self.turn == id else { return }
                        if self.transcript.isEmpty { self.measure("first-partial") }
                        self.transcript = result.text
                        self.layout()
                        guard !result.final, self.settings.early, opening == nil,
                              let app = Command.firstClause(result.text) else { candidate = nil; return }
                        if candidate == app || Command.app(result.stable) == app {
                            early = app
                            opening = Task { @MainActor in
                                guard self.turn == id else { return }
                                try await Desktop.launch(app)
                            }
                        }
                        candidate = app
                    }
                    try Task.checkCancellation()
                    measure("asr-final")
                    if let opening { try await opening.value }
                    try Task.checkCancellation()
                    try await perform(phrase, id, opened: early)
                } catch { fail(error, id) }
            }
        case .more(let pcm): feed?.yield((pcm,false))
        case .end(let pcm):
            if let feed {
                feed.yield((pcm,true))
                feed.finish(); self.feed = nil
                measure("voice-end")
            }
        }
    }

    func submit() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        draft = ""
        onset = .now
        reset()
        phase = .thinking
        layout()
        let id = turn
        work = Task {
            do { try await perform(value, id, opened: nil) }
            catch { fail(error, id) }
        }
    }

    func allow() {
        guard phase == .confirm else { return }
        pending = ""
        phase = .acting
        approval?.resume(returning: true)
        approval = nil
        layout()
    }

    private func confirm(_ p: Proposal, app: String) async throws {
        let label: [Proposal.Kind:String] = [.click:"单击标记处", .double:"双击标记处", .key:"按键", .type:"输入"]
        pending = "\(app)  ·  \(label[p.action] ?? "")  \(p.text ?? "")"
        compact = false
        phase = .confirm
        layout()
        let permitted = await withCheckedContinuation { approval = $0 }
        guard permitted else { throw CancellationError() }
        try Task.checkCancellation()
    }

    private func finish(_ text: String) {
        phase = .idle
        transcript = ""
        caption = text
        if !text.isEmpty { compact = false }
        layout()
    }

    private func reply(_ text: String, id: Int) async throws {
        finish(text)
        guard settings.readAloud, !settings.voice.isEmpty, !text.isEmpty else { return }
        phase = .reading
        layout()
        do {
            var playbackError: Error?
            try await Doubao.read(text, key: settings.voice) { [weak self] bytes in
                guard let self, self.turn == id, playbackError == nil else { return }
                do { try self.sound.enqueue(bytes) } catch { playbackError = error }
            }
            try Task.checkCancellation()
            if let playbackError { throw playbackError }
            try await sound.drain()
            try Task.checkCancellation()
            finish(text)
        } catch {
            guard id == turn else { return }
            sound.silence()
            phase = .failed
            caption = text + "\n朗读中断"
            layout()
        }
    }

    private func perform(_ phrase: String, _ id: Int, opened: String?) async throws {
        try Task.checkCancellation()
        guard !Command.clean(phrase).isEmpty else { finish(""); return }
        if Command.stop(phrase) { stop(); return }
        transcript = phrase
        phase = .acting
        layout()
        if let target = Command.app(phrase) {
            if opened != target { try await Desktop.launch(target) }
            try Task.checkCancellation()
            measure("app-open")
            previous = phrase
            finish("")
            return
        }
        guard !settings.ark.isEmpty else { draft = phrase; throw Issue.hint("请在设置中填入方舟 API Key") }
        var trace = opened == nil ? "" : "已打开第一句指定的应用。"
        let context = previous
        previous = phrase
        var last: Proposal?
        for _ in 0..<8 {
            try Task.checkCancellation()
            phase = .thinking
            layout()
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            var shot: Snapshot?
            if settings.vision, let pid, pid != getpid() {
                shot = try await Desktop.capture(pid: pid)
                try Task.checkCancellation()
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                      Desktop.frontWindow(pid) == shot?.id else { throw Desktop.stale }
                measure("captured")
            }
            let prompt = "上一条指令（仅供指代）：\(context)\n当前任务：\(phrase)\n前台：\(shot?.app ?? "无画面")\n本轮已执行：\(trace)"
            let action = try await Doubao.decide(prompt, image: shot?.jpeg, key: settings.ark, model: settings.model)
            try Task.checkCancellation()
            measure("decision")
            guard last != action || action.action == .scroll else { throw Issue.hint("画面没有进展，请手动接管") }
            last = action
            phase = .acting
            layout()
            let text = action.text ?? ""
            switch action.action {
            case .answer:
                try await reply(text, id: id)
                return
            case .open:
                guard let target = Command.apps[Command.clean(text)] else { throw Issue.hint("没有这个应用") }
                try await Desktop.launch(target)
            default:
                guard let shot else { throw Issue.hint("请在设置中开启前台窗口共享") }
                if let point = shot.location(action) {
                    showMarker(point)
                    if action.action == .point { try await reply(text, id: id); return }
                }
                if action.needsConsent { try await confirm(action, app: shot.app) }
                clearMarker()
                try Task.checkCancellation()
                try await Desktop.apply(action, to: shot)
            }
            try Task.checkCancellation()
            measure("action")
            trace += "\n" + String(decoding: try JSONEncoder().encode(action), as: UTF8.self)
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Issue.hint("已走完八步，请确认下一步")
    }
}
