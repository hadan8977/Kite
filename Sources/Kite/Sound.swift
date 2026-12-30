import AVFoundation
import CoreAudio
import KiteCore
import os

// AVAudioEngine negotiates device format. All stateful conversion stays on the input tap.
private final class Frames {
    let converter: AVAudioConverter
    let consume: @MainActor (Gateway.Samples?, Double) -> Void
    var pending = Data()
    var gate = VoiceGate()
    var ticks = 0, loudest = 0.0
    private var lost: (@MainActor () -> Void)?

    init(_ source: AVAudioFormat, to target: AVAudioFormat, lost: @escaping @MainActor () -> Void, deliver: @escaping @MainActor (Gateway.Samples?, Double) -> Void) throws {
        guard source.sampleRate > 0, source.channelCount > 0,
              let converter = AVAudioConverter(from: source, to: target) else {
            throw Issue.hint("No microphone found")
        }
        // Echo cancelling can hand over many channels, all with the voice. Mixed down without a map they come out silent.
        converter.channelMap = [0]
        self.converter = converter
        consume = deliver
        self.lost = lost
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        let format = converter.outputFormat
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)) + 128
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var sent = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if sent { status.pointee = .noDataNow; return nil }
            sent = true; status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = converted.int16ChannelData?[0] else {
            if let lost { Task { @MainActor in lost() } }
            lost = nil
            return
        }
        pending.append(Data(bytes: data, count: Int(converted.frameLength) * 2))
        let stride = Int(format.sampleRate) / 25
        while pending.count >= stride {
            let frame = Data(pending.prefix(stride))
            pending.removeFirst(stride)
            let rms = frame.withUnsafeBytes { raw -> Double in
                let sum = raw.bindMemory(to: Int16.self).reduce(0.0) { $0 + Double($1) * Double($1) }
                return sqrt(sum / Double(stride / 2)) / 32768
            }
            push(frame, rms: rms)
        }
    }

    // The tap owns framing. Only segment boundaries and meter readings cross to the UI.
    private var output: Gateway.Samples.Continuation?
    var continuous: Gateway.Samples.Continuation?
    private var observed = 0
    private let control = OSAllocatedUnfairLock(initialState: (revision: 0, short: false, interrupting: false))
    func protectTurn(_ value: Bool) { control.withLock { $0.interrupting = value } }
    func cut() { control.withLock { $0.revision &+= 1; $0.short = false } }
    func shortCommand(_ value: Bool) { control.withLock { $0.short = value } }
    private func push(_ frame: Data, rms: Double) {
        var event: VoiceGate.Event?
        if continuous == nil {
            let (token, short, interrupting) = control.withLock { $0 }
            if observed != token {
                gate.cut()
                output?.finish()
                output = nil
                observed = token
            }
            event = gate.push(frame, rms: rms, shortCommand: short, interrupting: interrupting)
        }
        ticks += 1; loudest = max(loudest, gate.level(rms))
        var update: Gateway.Samples?
        switch event {
        case .begin(let head):
            shortCommand(false)
            (update, output) = Gateway.Samples.makeStream()
            output?.yield((head,false))
        case .end(let tail):
            output?.yield((tail,true))
            output?.finish()
            output = nil
        default:
            let writer = continuous ?? output
            writer?.yield((frame,false))
            guard ticks.isMultiple(of: 3) else { return }
        }
        DispatchQueue.main.async { [control, consume, update, loudest, token = observed, continuous] in
            if continuous != nil || control.withLock({ $0.revision }) == token { consume(update,loudest) }
        }
        loudest = 0
    }
}

@MainActor final class Sound {
    private var engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let playback = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    private var frames: Frames?
    func cut() { frames?.cut() }
    func shortCommand(_ value: Bool) { frames?.shortCommand(value) }
    func protectTurn(_ value: Bool) { frames?.protectTurn(value) }
    var inputLost: () -> Void = {}
    // How loud Kite itself is at this moment.
    var spoke: (Double) -> Void = { _ in }
    private var route = 0
    private var clip: AVAudioPlayer?
    private var paused = false
    private var scheduled = 0
    private var generation = 0

    init() {
        _ = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.engine.isRunning else { return }
                if self.frames != nil { self.inputLost() }
                self.silence()
            }
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playback)
        player.installTap(onBus: 0, bufferSize: 1024, format: playback) { [weak self] buffer, _ in
            guard let wave = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let sum = UnsafeBufferPointer(start: wave, count: Int(buffer.frameLength)).reduce(0) { $0 + $1 * $1 }
            let level = min(1, Double((sum / Float(buffer.frameLength)).squareRoot()) * 7)
            DispatchQueue.main.async { if let self, self.scheduled > 0, !self.paused { self.spoke(level) } }
        }
    }

    nonisolated static func pcm(_ rate: Double) -> AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: false)!
    }

    func mic(format: AVAudioFormat, continuous: Bool, _ deliver: @escaping @MainActor (Gateway.Samples?, Double) -> Void) throws {
        shutdown()
        let node = engine.inputNode
        // A microphone that exists only in software cannot hear this Mac's speakers, and the echo canceller takes the voice in it for noise.
        try node.setVoiceProcessingEnabled(AVCaptureDevice.default(for: .audio)?.transportType != Int32(bitPattern: kAudioDeviceTransportTypeVirtual))
        let input = node.outputFormat(forBus: 0)
        let token = route
        let frames = try Frames(input, to: format, lost: { [weak self] in
            guard let self, self.route == token else { return }
            self.inputLost()
        }, deliver: deliver)
        if continuous {
            let (samples, writer) = Gateway.Samples.makeStream()
            frames.continuous = writer
            DispatchQueue.main.async { deliver(samples, 0) }
        }
        node.installTap(onBus: 0, bufferSize: 960, format: input) { buffer, _ in frames.feed(buffer) }
        self.frames = frames
        try engine.start()
    }

    func pause() {
        paused = true
        player.pause()
        clip?.pause()
        spoke(0)
    }
    func resume() {
        paused = false
        if scheduled > 0 { player.play() }
        clip?.play()
    }
    func enqueue(_ pcm: Data, file: Bool) throws {
        if file {
            clip = try AVAudioPlayer(data: pcm)
            guard paused || clip?.play() == true else { throw Issue.service("Invalid audio format for Read aloud") }
            return
        }
        if !engine.isRunning { try engine.start() }
        let count = pcm.count / 2
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: playback, frameCapacity: AVAudioFrameCount(count)) else { return }
        buffer.frameLength = buffer.frameCapacity
        pcm.withUnsafeBytes { raw in
            let dst = buffer.floatChannelData![0]
            for (i, value) in raw.bindMemory(to: Int16.self).enumerated() { dst[i] = Float(value) / 32768 }
        }
        scheduled += 1
        let ticket = generation
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                self.scheduled -= 1
                if self.scheduled == 0 { self.spoke(0) }
            }
        }
        if !paused && !player.isPlaying { player.play() }
    }

    func drain() async throws {
        while paused || scheduled > 0 || clip?.isPlaying == true { try await Task.sleep(for: .milliseconds(35)) }
        try Task.checkCancellation()
        silence()
    }
    func silence() {
        clip?.stop(); clip = nil
        generation += 1
        if player.isPlaying || scheduled > 0 { player.stop() }
        scheduled = 0
        paused = false
        spoke(0)
        if frames == nil && engine.isRunning { stopEngine() }
    }
    func stopInput() {
        guard let frames else { return }
        engine.inputNode.removeTap(onBus: 0)
        frames.continuous?.finish()
        self.frames = nil
        route += 1
        if !player.isPlaying { stopEngine() }
    }
    private func stopEngine() {
        engine.stop()
        if route > 0, engine.inputNode.isVoiceProcessingEnabled { try? engine.inputNode.setVoiceProcessingEnabled(false) }
    }
    func shutdown() {
        silence()
        stopInput()
    }
}
