import AppKit
import AVFoundation
import KiteCore
import os

// Kept apart so a level change redraws the line and nothing else.
@MainActor final class Meter: ObservableObject { @Published var level = 0.0 }

@MainActor final class Session: ObservableObject {
    enum Phase { case idle, hearing, thinking, acting, confirm, reading, failed }
    enum Page: String, CaseIterable {
        case general = "通用", service = "服务", history = "记录"
        var symbol: String { self == .general ? "switch.2" : self == .service ? "waveform" : "clock" }
    }
    // What a failure offers next.
    enum Remedy: Equatable {
        case open(Page), retry, edit
        var title: String { self == .retry ? "重试" : self == .edit ? "修改" : "设置" }
    }
    struct Entry: Identifiable {
        let id = UUID(), time = Date()
        let request: String, result: String, steps: [String]
    }
    @Published var history: [Entry] = []
    @Published var connecting = false
    @Published var notice = ""
    @Published var details = ""
    @Published var recovery: Remedy?
    @Published var sharing = ""
    @Published var shortcut = true
    @Published var stopShortcut = "Esc"
    private var steps: [String] = []
    private var dismissNotice: Task<Void, Never>?
    private var submitted = ""
    private var restore = ""
    var composing: () -> Bool = { false }
    @Published var phase: Phase = .idle {
        didSet { sound.protectTurn(busy) }
    }
    @Published var live = false
    // Compact hides only the text field; confirmations and replies show regardless.
    @Published var compact = true
    @Published var flipped = false
    @Published var shift: CGFloat = 0
    @Published var lean: CGFloat = 0
    @Published var caption = ""
    @Published var transcript = ""
    let meter = Meter()
    var level: Double { get { meter.level } set { meter.level = newValue } }
    @Published var draft = ""
    @Published var pending = ""
    var conversing: Bool { settings.conversation && servicePage == .talk && busy }
    var busy: Bool { phase != .idle && phase != .failed }
    // The user's own input takes over only while a task depends on the desktop.
    var steering: Bool { phase == .acting || phase == .confirm || (phase == .thinking && settings.vision && !conversing) }
    var settings = Preferences()
    var showMarker: (Guide) -> Void = { _ in }
    var draw: () -> Void = {}
    var center: () -> Void = {}
    var clearMarker: () -> Void = {}
    var releaseKeyboard: () -> Bool = { false }
    var layout: () -> Void = {}
    var openSettings: (Page) -> Void = { _ in }
    private let sound = Sound()
    private var work: Task<Void, Never>?
    private var approval: CheckedContinuation<Bool, Never>?
    private var turn = 0
    private var micID = 0
    private var previous = ""
    private var unfinished = ""
    private let log = Logger(subsystem: "app.kite.desktop", category: "latency")
    private var onset = ContinuousClock.now

    func measure(_ stage: String) {
        let duration = onset.duration(to: .now).components
        let ms = duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000
        log.info("turn \(self.turn) \(stage, privacy: .public) \(ms) ms")
    }

    var servicePage: Channel = .listen
    private var dialogue = ""
    @Published var spokenRequest = ""
    func forgetContext() { previous = ""; unfinished = ""; dialogue = ""; spokenRequest = "" }

    private func rememberInterruption() {
        guard busy else { return }
        let text = submitted.isEmpty ? transcript : submitted
        guard !text.isEmpty, !Command.stop(text) else { return }
        if servicePage == .talk {
            dialogue = String((text + "\n" + caption + "（已打断）").prefix(2400))
        } else if phase != .reading {
            let progress = steps.isEmpty ? "" : "（已执行：" + steps.joined(separator: "、") + "）"
            unfinished = String((unfinished + "\n" + text + progress).suffix(600))
        }
    }

    func clearHistory() {
        history.removeAll()
        forgetContext()
        restore = ""
    }

    private func record(_ result: String, completed: Bool = false) {
        guard !submitted.isEmpty else { return }
        history.insert(Entry(request: submitted, result: result, steps: steps), at: 0)
        if history.count > 12 { history.removeLast() }
        if completed { previous = submitted; unfinished = "" }
        submitted = ""
    }

    func flash(_ message: String) {
        dismissNotice?.cancel()
        notice = message
        layout()
        dismissNotice = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            notice = ""
            layout()
        }
    }

    func closeResult() {
        if phase == .reading { reset() }
        if phase == .failed {
            phase = .idle
            if !draft.isEmpty { compact = false }
        }
        caption = ""; recovery = nil; spokenRequest = ""
        clearMarker()
        layout()
    }

    func reset() {
        record("已中断")
        steps = []
        dismissNotice?.cancel()
        details = ""; notice = ""; sharing = ""; recovery = nil; spokenRequest = ""
        turn += 1
        work?.cancel()
        work = nil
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
        if phase == .hearing { sound.cut() }
        rememberInterruption()
        record(message)
        let text = phase == .reading ? caption : ""
        if connecting { micID += 1; connecting = false }
        reset()
        caption = text
        flash(message)
        log.info("stop \(String(describing: start.duration(to: .now)), privacy: .public)")
    }

    func watchAudio() {
        sound.inputLost = { [weak self] in
            guard let self, self.live else { return }
            if self.phase == .hearing && self.draft.isEmpty && !self.composing() { self.draft = self.transcript }
            self.toggleMic()
            if self.busy { self.flash("麦克风断开了") }
            else {
                self.caption = "麦克风断开了"
                self.recovery = .edit
                self.phase = .failed
                self.layout()
            }
        }
    }

    func endSession() {
        micID += 1
        live = false; connecting = false
        reset()
        sound.shutdown()
        level = 0
        clearHistory()
        compact = true
        layout()
    }

    func toggleMic() {
        if live || connecting {
            if phase == .hearing { reset() }
            if phase == .reading { stop("已停止朗读") }
            micID += 1; live = false; connecting = false; level = 0
            sound.stopInput()
            layout()
            return
        }
        if phase == .reading { stop("已停止朗读") }
        connecting = true
        micID += 1
        let token = micID
        layout()
        Task { [self] in
            await settings.loadingKeys?.value
            guard micID == token else { return }
            guard !settings.microphone.key.isEmpty else {
                connecting = false
                layout()
                if busy { flash("还没有语音服务") }
                else { openSettings(.service) }
                return
            }
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard micID == token else { return }
            do {
                guard allowed else { throw Issue.setup("麦克风未允许") }
                let realtime = settings.conversation && settings.microphone.provider != .gemini
                try sound.mic(rate: realtime ? 24000 : 16000) { [weak self] event, rms in
                    guard let self, self.micID == token, self.live else { return }
                    self.input(event, rms: rms)
                }
                connecting = false
                live = true
                sound.protectTurn(busy)
                if phase == .failed { closeResult() }
                layout()
            } catch {
                connecting = false
                sound.shutdown()
                if busy { flash("麦克风不可用") } else { fail(error, turn) }
            }
        }
    }

    func recover() {
        if case .open(let page) = recovery { openSettings(page); return }
        if recovery == .retry, !composing() {
            let typed = draft == restore ? "" : draft
            draft = restore
            submit()
            draft = typed
            return
        }
        if draft.isEmpty { draft = restore }
        closeResult()
    }
    private func fail(_ error: Error, _ id: Int) {
        guard turn == id else { return }
        let message = (error as? Issue)?.errorDescription ?? (error is URLError ? "网络断开了" : "操作中断了")
        // Only a request that has done nothing yet is safe to send again.
        var remedy = error is URLError && !submitted.isEmpty && steps.isEmpty ? Remedy.retry : .edit
        if case .setup = error as? Issue { remedy = .open(.general) }
        if case .service = error as? Issue { remedy = .open(.service) }
        restore = submitted.isEmpty ? transcript : submitted
        record(message)
        if draft.isEmpty && !composing() { draft = restore }
        if phase == .hearing && live { toggleMic() }
        reset()
        recovery = remedy
        phase = .failed
        caption = message
        layout()
    }

    private func input(_ event: MicUpdate, rms: Double) {
        let next = min(1, rms * 12)
        if abs(level - next) > 0.07 || (next < 0.03 && level >= 0.03) { level = next }
        switch event {
        case .began(let samples):
            onset = .now
            rememberInterruption()
            let interrupted = submitted.isEmpty ? transcript : submitted
            reset()
            servicePage = settings.microphone.channel
            measure("voice-gated")
            phase = .hearing
            layout()
            let id = turn
            if settings.conversation {
                work = Task { await conversation(samples,id) }
                return
            }
            work = Task { [self] in
                var early: String?
                var opening: Task<Void, Error>?
                var candidate: String?
                defer { opening?.cancel() }
                do {
                    let phrase = try await Gateway.listen(route: settings.asr, input: samples) { [weak self] result in
                        guard let self, self.turn == id else { return }
                        if self.transcript.isEmpty { self.measure("first-partial") }
                        self.transcript = result.text
                        if self.phase == .hearing {
                            self.sound.shortCommand(Command.app(result.text) != nil || Command.stop(result.text))
                        }
                        guard !result.final, self.settings.early, !self.settings.guideOnly, opening == nil,
                              let app = Command.firstClause(result.text) else { candidate = nil; return }
                        if candidate == app || Command.app(result.stable) == app {
                            early = app
                            opening = Task { @MainActor in
                                guard self.turn == id else { return }
                                try await Desktop.launch(app)
                                if self.turn == id { self.steps.append("已打开 " + app) }
                            }
                        }
                        candidate = app
                    }
                    try Task.checkCancellation()
                    measure("asr-final")
                    if let opening { try await opening.value }
                    try Task.checkCancellation()
                    if Command.clean(phrase).isEmpty && !interrupted.isEmpty {
                        finish("")
                        if draft.isEmpty && !composing() { draft = interrupted; compact = false }
                        flash("没听清")
                        return
                    }
                    try await perform(phrase, id, opened: early)
                } catch {
                    if turn == id, submitted.isEmpty, transcript.isEmpty, draft.isEmpty, !composing() { draft = interrupted }
                    fail(error, id)
                }
            }
        case .ended:
            guard phase == .hearing else { return }
            measure("voice-end")
            phase = .thinking
            layout()
        case .level: break
        }
    }

    private func conversation(_ samples: Gateway.Samples, _ id: Int) async {
        do {
            try Task.checkCancellation()
            try await Gateway.converse(settings.microphone,samples:samples,context:dialogue) { [weak self] part in
                guard let self, self.turn == id else { throw CancellationError() }
                if case .heard(let request) = part {
                    self.transcript = request
                    if self.settings.microphone.provider == .gemini && self.phase != .reading { return }
                    guard Command.stop(request) else { return }
                    self.stop()
                    throw CancellationError()
                }
                if self.phase != .reading && Command.stop(self.transcript) { self.stop(); throw CancellationError() }
                if case .answer(let text) = part {
                    if self.phase != .reading { self.phase = .reading }
                    self.caption = text
                } else if case .audio(let data) = part {
                    if self.phase != .reading { self.phase = .reading; self.layout() }
                    try self.sound.enqueue(data,file:false)
                    return
                }
                self.layout()
            }
            try Task.checkCancellation()
            try await sound.drain()
            try Task.checkCancellation()
            spokenRequest = transcript
            submitted = transcript.isEmpty ? "实时对话" : transcript
            dialogue = String((submitted + "\n" + caption).prefix(2400))
            let text = caption.isEmpty ? "已语音回复" : caption
            record(text)
            finish(text)
        } catch { fail(error,id) }
    }

    func submit() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !composing() else { return }
        draft = ""
        compact = true
        onset = .now
        if phase == .hearing { sound.cut() }
        rememberInterruption()
        reset()
        servicePage = .decide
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
        let label: [Proposal.Kind:String] = [.click:"单击", .double:"双击", .key:"按键", .type:"输入"]
        pending = "\(app) · \(label[p.action] ?? "")"
        details = p.text ?? ""
        if p.action == .key { details = ["return":"回车","tab":"Tab","escape":"Esc","space":"空格","find":"⌘ F","search":"⌘ F","copy":"⌘ C","selectAll":"⌘ A","up":"↑","down":"↓","left":"←","right":"→"][details] ?? details }
        phase = .confirm
        layout()
        let permitted = await withCheckedContinuation { approval = $0 }
        guard permitted else { throw CancellationError() }
        try Task.checkCancellation()
    }

    private func finish(_ text: String) {
        record(text.isEmpty ? "已完成" : text, completed: true)
        phase = .idle
        transcript = ""
        sharing = ""
        caption = text
        layout()
    }

    private func reply(_ text: String, id: Int) async throws {
        finish(text)
        guard settings.readAloud, !settings.tts.key.isEmpty, !text.isEmpty else { return }
        phase = .reading
        layout()
        do {
            var rest = text[...]
            while !rest.isEmpty {
                let part = rest.prefix(900)
                var playbackError: Error?
                try await Gateway.read(String(part), route: settings.tts) { [weak self] bytes in
                    guard let self, self.turn == id, playbackError == nil else { return }
                    do { try self.sound.enqueue(bytes, file: !self.settings.tts.streaming) } catch { playbackError = error }
                }
                try Task.checkCancellation()
                if let playbackError { throw playbackError }
                try await sound.drain()
                try Task.checkCancellation()
                rest = rest[part.endIndex...]
            }
            finish(text)
        } catch {
            guard id == turn else { return }
            sound.silence()
            phase = .idle
            caption = text + "\n" + ((error as? Issue)?.errorDescription ?? "朗读中断了")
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
        submitted = phrase
        restore = ""
        if let target = Command.app(phrase), !settings.guideOnly {
            if opened != target { try await Desktop.launch(target) }
            try Task.checkCancellation()
            measure("app-open")
            record("已打开应用", completed: true)
            finish("")
            flash("已打开")
            return
        }
        await settings.loadingKeys?.value
        try Task.checkCancellation()
        servicePage = .decide
        guard !settings.brain.key.isEmpty else { throw Issue.service("还没有接入服务") }
        var trace = opened == nil ? "" : "已打开第一句指定的应用。"
        let context = unfinished.isEmpty ? previous : "刚刚中断，仅供理解改口，不要自动重做：" + unfinished
        var last: Proposal?
        var opening = opened
        for step in 0..<8 {
            try Task.checkCancellation()
            phase = .thinking
            layout()
            if settings.vision, let target = opening {
                try await Desktop.waitForWindow(target)
                opening = nil
            }
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            var shot: Snapshot?
            if settings.vision {
                guard let pid, pid != getpid() else { throw Issue.hint("先切到目标窗口") }
                shot = try await Desktop.capture(pid: pid)
                try Task.checkCancellation()
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                      Desktop.frontWindow(pid) == shot?.id else { throw Desktop.stale }
                guard shot?.isSecure != true else { throw Issue.hint("密码框不共享") }
                measure("captured")
            }
            sharing = shot?.app ?? ""
            layout()
            let mode = settings.guideOnly ? "仅指引，只可回答或标注。":""
            let prompt = mode + "上一条指令（仅供指代）：\(context)\n当前任务：\(phrase)\n前台：\(shot?.app ?? "无画面")\n本轮已执行：\(trace)"
            let action = try await Gateway.decide(prompt, image: shot?.jpeg, route: settings.brain)
            try Task.checkCancellation()
            measure("decision")
            guard last != action || action.action == .scroll else { throw Issue.hint("画面没有变化，已停下") }
            last = action
            guard !settings.guideOnly || [.point,.answer].contains(action.action) else { throw Issue.hint("只指引，没有操作") }
            phase = .acting
            layout()
            let text = action.text ?? ""
            switch action.action {
            case .answer:
                try await reply(text, id: id)
                return
            case .open:
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw Desktop.stale }
                if let shot, Desktop.frontWindow(shot.pid) != shot.id { throw Desktop.stale }
                guard let target = Command.apps[Command.clean(text)] else { throw Issue.hint("没有这个应用") }
                try await Desktop.launch(target)
                opening = target
            default:
                guard let shot else { throw Issue.setup("还没有共享窗口") }
                guard Desktop.frontWindow(shot.pid) == shot.id,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == shot.pid else { throw Desktop.stale }
                if [.click, .double, .point].contains(action.action), let guide = Guide(action, shot) {
                    showMarker(guide)
                    if action.action == .point {
                        // The mark on screen is the answer. Its label repeats the words only when they fit.
                        if text.isEmpty || !settings.readAloud && text.count <= 24 {
                            record(text.isEmpty ? "已标出位置" : text, completed: true)
                            finish("")
                        } else { try await reply(text, id: id) }
                        return
                    }
                }
                guard AXIsProcessTrusted() else { throw Issue.setup("辅助功能未允许") }
                if action.needsConsent { try await confirm(action, app: shot.app) }
                try Task.checkCancellation()
                if action.action == .key && !releaseKeyboard() { throw Desktop.stale }
                try await Desktop.apply(action, to: shot)
                clearMarker()
                if [.click,.double].contains(action.action), let point = shot.location(action) { showMarker(Guide(click: point)) }
            }
            try Task.checkCancellation()
            let verbs: [Proposal.Kind:String] = [.open:"打开应用",.click:"单击",.double:"双击",.type:"输入文字",.scroll:"滚动",.key:"按键"]
            steps.append((shot?.app ?? "") + " · " + (verbs[action.action] ?? ""))
            measure("action")
            trace += "\n" + String(decoding: try JSONEncoder().encode(action), as: UTF8.self)
            if step < 7 && opening == nil { try await Task.sleep(for: .milliseconds(100)) }
        }
        throw Issue.hint("走完八步了，要继续吗")
    }
}
