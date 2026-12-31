import AppKit
import ScreenCaptureKit
import CoreImage
import KiteCore

// Keep a single live frame in memory. Conversion runs only when a consumer asks for an image.
@MainActor final class Screen: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private var starting: Task<Void, Never>?
    private var display: CGDirectDisplayID = 0
    var pinned: CGDirectDisplayID?, marked: CGDirectDisplayID?
    private var latest: CVPixelBuffer?
    private(set) var changed = ContinuousClock.now
    private(set) var news = ContinuousClock.now
    var onFirst: () -> Void = {}, onChange: () -> Void = {}, reselect: () -> Void = {}
    var followsApp = false
    private var crossing: Any?
    private var grid = [UInt8]()
    private var ticks = [Int: ContinuousClock.Instant]()
    private var sampling = false
    private var effect: (until: ContinuousClock.Instant, point: CGPoint?)?
    // A change where the hand just worked belongs to that action.
    func expect(_ point: CGPoint?) { effect = (.now + .milliseconds(350), point) }
    private static let unavailable = Issue.setup("Can’t see the screen. Check Screen Recording access.")
    private nonisolated static let renderer = CIContext(options: [.cacheIntermediates: false])

    func stop() {
        if let crossing { NSEvent.removeMonitor(crossing); self.crossing = nil }
        starting?.cancel(); effect = nil
        starting = nil; grid = []
        stream?.stopCapture { _ in }
        stream = nil
        latest = nil
        display = 0; ticks = [:]
    }

    func start() {
        let mouse = NSEvent.mouseLocation, screens = NSScreen.screens
        let id = pinned ?? marked ?? (followsApp && screens.count > 1 ? Desktop.stage : nil) ?? screens.first { $0.frame.contains(mouse) }?.cgDirectDisplayID ?? CGMainDisplayID()
        guard display != id else { return }
        stop()
        guard Access.screen.granted else { return }

        display = id
        if screens.count > 1, let area = screens.first(where: { $0.cgDirectDisplayID == id })?.frame {
            crossing = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                guard let self, !self.followsApp, !area.contains(NSEvent.mouseLocation) else { return }
                self.reselect()
            }
        }
        starting = Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                try Task.checkCancellation()
                guard let target = content.displays.first(where: { $0.displayID == id }) else { throw Self.unavailable }
                let filter = SCContentFilter(display: target, excludingApplications: content.applications.filter {
                    $0.processID == getpid()
                }, exceptingWindows: [])
                filter.includeMenuBar = true
                let config = SCStreamConfiguration()
                let size = CGDisplayBounds(id).size
                let scale = min(CGFloat(filter.pointPixelScale), 1920 / size.width)
                config.width = Int((size.width * scale).rounded())
                config.height = Int((size.height * scale).rounded())
                config.minimumFrameInterval = CMTime(value: 1, timescale: 10)
                // The speaker can refer to two earlier frames while the current one is being read.
                config.queueDepth = 6
                config.showsCursor = false
                config.pixelFormat = kCVPixelFormatType_32BGRA
                let feed = SCStream(filter: filter, configuration: config, delegate: self)
                try feed.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
                stream = feed
                try await feed.startCapture()
                if Task.isCancelled { feed.stopCapture { _ in } }
            } catch {
                if !Task.isCancelled { stop() }
            }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in if stream === self.stream { self.stop(); self.reselect() } }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard buffer.isValid,
              let rows = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = rows.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let pixels = buffer.imageBuffer else { return }
        MainActor.assumeIsolated {
            guard stream === self.stream else { return }
            latest = pixels
            changed = .now
            sample()
        }
    }

    // One comparison at a time. Never hold the capture queue up for a slow render.
    private func sample() {
        guard !sampling, let latest else { return }
        let stamp = changed, id = display
        sampling = true
        Task {
            let fresh = await Task.detached(priority: .userInitiated) { Self.thumbnail(latest) }.value
            sampling = false
            if id == display { compare(fresh, at: stamp) }
            if changed != stamp { sample() }
        }
    }
    private nonisolated static func thumbnail(_ pixels: CVPixelBuffer) -> [UInt8] {
        let source = CIImage(cvPixelBuffer: pixels)
        let small = source.transformed(by: .init(scaleX: 192 / source.extent.width, y: 112 / source.extent.height))
        var fresh = [UInt8](repeating: 0, count: 192 * 112)
        renderer.render(small, toBitmap: &fresh, rowBytes: 192, bounds: CGRect(x: 0, y: 0, width: 192, height: 112), format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        return fresh
    }
    private func compare(_ fresh: [UInt8], at stamp: ContinuousClock.Instant) {
        let old = grid; grid = fresh
        guard old.count == fresh.count else { onFirst(); return }
        var spots = [Int](repeating: 0, count: 24 * 14)
        for i in fresh.indices where abs(Int(fresh[i]) - Int(old[i])) > 12 {
            spots[i / 192 / 8 * 24 + i % 192 / 8] += 1
        }
        // A movie keeps changing the same patches. A dialog beside it still wakes us.
        var novel = [Int]()
        for i in spots.indices where spots[i] > 1 {
            if ticks[i].map({ stamp - $0 >= .milliseconds(1500) }) ?? true { novel.append(i) }
            ticks[i] = stamp
        }
        guard !novel.isEmpty else { return }
        if let effect, stamp <= effect.until {
            let bounds = CGDisplayBounds(display)
            if let p = effect.point {
                let x = Int((p.x - bounds.minX) * 24 / bounds.width), y = Int((p.y - bounds.minY) * 14 / bounds.height)
                if novel.allSatisfy({ abs($0 % 24 - x) <= 2 && abs($0 / 24 - y) <= 1 }) { return }
            } else if novel.count < 8 { return }
        }
        news = stamp
        onChange()
    }

    // The cells of the small grey copy that a part of the screen covers.
    private func cells(_ box: CGRect) -> (xs: ClosedRange<Int>, ys: ClosedRange<Int>)? {
        let whole = CGDisplayBounds(display), width = 192, height = 112
        guard grid.count == width * height, whole.contains(CGPoint(x: box.midX, y: box.midY)) else { return nil }
        func cell(_ value: CGFloat, _ size: CGFloat, _ count: Int) -> Int { min(count - 2, max(0, Int(value / size * CGFloat(count)))) }
        return (cell(box.minX - whole.minX, whole.width, width)...cell(box.maxX - whole.minX, whole.width, width), cell(box.minY - whole.minY, whole.height, height)...cell(box.maxY - whole.minY, whole.height, height))
    }
    // How much there is to see in it, 0 for a blank one.
    func clutter(_ box: CGRect) -> Int {
        guard let (xs, ys) = cells(box) else { return 1 }
        return ys.reduce(0) { sum, y in xs.reduce(sum) { let i = y * 192 + $1; return $0 + max(0, abs(Int(grid[i]) - Int(grid[i + 1])) - 2) + max(0, abs(Int(grid[i]) - Int(grid[i + 192])) - 2) } }
    }
    func dark(_ box: CGRect) -> Bool? {
        guard let (xs, ys) = cells(box) else { return nil }
        return ys.reduce(0) { sum, y in xs.reduce(sum) { $0 + Int(grid[y * 192 + $1]) } } < 110 * xs.count * ys.count
    }
    // What a part of the screen looked like, to tell later whether that has gone.
    struct Scrap { let box: CGRect, cells: [UInt8], since = ContinuousClock.now }
    func scrap(_ box: CGRect) -> Scrap { Scrap(box: box, cells: cells(box).map { xs, ys in ys.flatMap { y in xs.map { grid[y * 192 + $0] } } } ?? []) }
    func lost(_ scrap: Scrap) -> Bool {
        let now = self.scrap(scrap.box).cells
        guard !now.isEmpty, now.count == scrap.cells.count, scrap.since.duration(to: .now) > .seconds(2) else { return false }
        return zip(now, scrap.cells).count { abs(Int($0) - Int($1)) > 12 } * 8 > now.count
    }
    // A moment of the screen, kept cheaply. It becomes a picture only if it is needed.
    struct Glimpse: @unchecked Sendable {
        let pixels: CVPixelBuffer, cells: [UInt8]
        func jpeg() async -> Data? {
            await Task.detached(priority: .userInitiated) {
                let source = CIImage(cvPixelBuffer: pixels)
                guard let image = Screen.renderer.createCGImage(source, from: source.extent) else { return nil }
                return await Screen.jpeg(image, under: .max)
            }.value
        }
    }
    func glimpse() -> Glimpse? { latest.map { Glimpse(pixels: $0, cells: grid) } }
    func differs(_ glimpse: Glimpse) -> Bool { grid.count == glimpse.cells.count && zip(grid, glimpse.cells).count { abs(Int($0) - Int($1)) > 12 } * 50 > grid.count }

    func image(_ width: CGFloat, height: CGFloat = .infinity) async throws -> (CGDirectDisplayID, CGImage) {
        try Task.checkCancellation()
        guard display != 0 else { throw Self.unavailable }
        start()
        let end = ContinuousClock.now + .seconds(2)
        while latest == nil && display != 0 && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let buffer = latest, let feed = stream else { throw Self.unavailable }
        let image = await Task.detached(priority: .userInitiated) { [context = Self.renderer] in
            let source = CIImage(cvPixelBuffer: buffer)
            let scale = min(width / source.extent.width, height / source.extent.height)
            let frame = source.transformed(by: .init(scaleX: scale, y: scale))
            return context.createCGImage(frame, from: CGRect(x: 0, y: 0, width: frame.extent.width.rounded(), height: frame.extent.height.rounded()))
        }.value
        try Task.checkCancellation()
        guard feed === stream, let image else { throw Self.unavailable }
        return (display, image)
    }

    nonisolated static func jpeg(_ image: CGImage, under cap: Int) async -> Data {
        let rep = NSBitmapImageRep(cgImage: image)
        for quality in [0.75, 0.5, 0.3, 0.15] {
            if let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]),
               data.count <= cap { return data }
        }
        return Data()
    }
}
