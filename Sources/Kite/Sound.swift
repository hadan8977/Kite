import AVFoundation
import KiteCore

// AVAudioEngine negotiates device format. All stateful conversion stays on the input tap.
private final class Frames {
    let converter: AVAudioConverter
    let format: AVAudioFormat
    let consume: @MainActor (VoiceGate.Event?, Double) -> Void
    var pending = Data()
    var gate = VoiceGate()
    var ticks = 0
    var failed = false
    let lost: @MainActor () -> Void

    init(_ source: AVAudioFormat, to target: AVAudioFormat, lost: @escaping @MainActor () -> Void, deliver: @escaping @MainActor (VoiceGate.Event?, Double) -> Void) throws {
        guard source.sampleRate > 0, source.channelCount > 0,
              let converter = AVAudioConverter(from: source, to: target) else {
            throw Issue.hint("没有可用的麦克风")
        }
        self.converter = converter
        format = target
        consume = deliver
        self.lost = lost
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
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
            if !failed { failed = true; Task { @MainActor [lost] in lost() } }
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
            let event = gate.push(frame, rms: rms)
            ticks += 1
            if event != nil || ticks.isMultiple(of: 4) {
                Task { @MainActor [consume] in consume(event, rms) }
            }
        }
    }
}

@MainActor final class Sound {
    private var engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let playback = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    private var tapped = false
    var inputLost: () -> Void = {}
    private var deviceObserver: NSObjectProtocol?
    private var route = 0
    private var clip: AVAudioPlayer?
    private var scheduled = 0
    private var generation = 0

    init() {
        deviceObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.engine.isRunning else { return }
                if self.tapped { self.inputLost() }
                self.silence()
            }
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playback)
    }

    func mic(rate: Double, _ deliver: @escaping @MainActor (VoiceGate.Event?, Double) -> Void) throws {
        shutdown()
        let node = engine.inputNode
        try node.setVoiceProcessingEnabled(true)
        let input = node.outputFormat(forBus: 0)
        let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: false)!
        let token = route
        let frames = try Frames(input, to: target, lost: { [weak self] in
            guard let self, self.route == token, self.tapped else { return }
            self.inputLost()
        }, deliver: deliver)
        node.installTap(onBus: 0, bufferSize: 960, format: input) { buffer, _ in frames.feed(buffer) }
        tapped = true
        try engine.start()
    }

    func enqueue(_ pcm: Data, file: Bool) throws {
        if file {
            clip = try AVAudioPlayer(data: pcm)
            guard clip?.play() == true else { throw Issue.service("无法播放，请检查朗读服务的音频格式") }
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
                if let self, self.generation == ticket { self.scheduled -= 1 }
            }
        }
        if !player.isPlaying { player.play() }
    }

    func drain() async throws {
        while scheduled > 0 || clip?.isPlaying == true { try await Task.sleep(for: .milliseconds(35)) }
        silence()
    }
    func silence() {
        clip?.stop(); clip = nil
        generation += 1
        scheduled = 0
        if player.isPlaying { player.stop() }
        if !tapped {
            engine.stop()
            if route > 0, engine.inputNode.isVoiceProcessingEnabled { try? engine.inputNode.setVoiceProcessingEnabled(false) }
        }
    }
    func stopInput() {
        guard tapped else { return }
        engine.inputNode.removeTap(onBus: 0)
        tapped = false
        route += 1
        if player.isPlaying { return }
        engine.stop()
        if engine.inputNode.isVoiceProcessingEnabled { try? engine.inputNode.setVoiceProcessingEnabled(false) }
    }
    func shutdown() {
        silence()
        stopInput()
    }
}
