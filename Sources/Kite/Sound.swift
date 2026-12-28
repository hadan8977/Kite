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

    init(_ source: AVAudioFormat, to target: AVAudioFormat, deliver: @escaping @MainActor (VoiceGate.Event?, Double) -> Void) throws {
        guard source.sampleRate > 0, source.channelCount > 0,
              let converter = AVAudioConverter(from: source, to: target) else {
            throw Issue.hint("没有可用的麦克风")
        }
        self.converter = converter
        format = target
        consume = deliver
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * 16000 / buffer.format.sampleRate)) + 128
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var sent = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if sent { status.pointee = .noDataNow; return nil }
            sent = true; status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = converted.int16ChannelData?[0] else { return }
        pending.append(Data(bytes: data, count: Int(converted.frameLength) * 2))
        while pending.count >= 640 {
            let frame = Data(pending.prefix(640))
            pending.removeFirst(640)
            let rms = frame.withUnsafeBytes { raw -> Double in
                let sum = raw.bindMemory(to: Int16.self).reduce(0.0) { $0 + Double($1) * Double($1) }
                return sqrt(sum / 320) / 32768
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
    private var scheduled = 0
    private var generation = 0

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playback)
    }

    func mic(_ deliver: @escaping @MainActor (VoiceGate.Event?, Double) -> Void) throws {
        shutdown()
        let node = engine.inputNode
        try node.setVoiceProcessingEnabled(true)
        let input = node.outputFormat(forBus: 0)
        let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false)!
        let frames = try Frames(input, to: target, deliver: deliver)
        node.installTap(onBus: 0, bufferSize: 960, format: input) { buffer, _ in frames.feed(buffer) }
        tapped = true
        try engine.start()
    }

    func enqueue(_ pcm: Data) throws {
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
        while scheduled > 0 { try await Task.sleep(for: .milliseconds(35)) }
        silence()
    }
    func silence() {
        generation += 1
        scheduled = 0
        if player.isPlaying { player.stop() }
        if !tapped { engine.stop() }
    }
    func shutdown() {
        silence()
        guard tapped else { return }
        engine.inputNode.removeTap(onBus: 0)
        tapped = false
        engine.stop()
        if engine.inputNode.isVoiceProcessingEnabled { try? engine.inputNode.setVoiceProcessingEnabled(false) }
    }
}
