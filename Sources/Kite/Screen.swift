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
    // Anything at all, anything large, and anything new. A ticking clock is neither a page loading nor news.
    private(set) var changed = ContinuousClock.now
    private var moved = ContinuousClock.now
    private var stirred = ContinuousClock.now
    // Something new, or a large change that has come to rest. A film never rests.
    var news: ContinuousClock.Instant { moved + .milliseconds(500) < .now ? max(stirred, moved) : stirred }
    // How often each patch of the screen has changed in a row, a second or less apart. Captions are slower than a clock.
    private var grid = [UInt8](), sampler: Task<Void, Never>?
    private var ticks = [Int: (last: ContinuousClock.Instant, count: Int)]()
    private static let unavailable = Issue.setup("Can’t see the screen. Check Screen Recording access.")
    private static let renderer = CIContext(options: [.cacheIntermediates: false])

    func stop() {
        starting?.cancel(); sampler?.cancel()
        starting = nil; grid = []
        stream?.stopCapture { _ in }
        stream = nil
        latest = nil
        display = 0; ticks = [:]
    }

    func start() {
        let mouse = NSEvent.mouseLocation, screens = NSScreen.screens
        let id = pinned ?? marked ?? (screens.count > 1 ? Desktop.stage : nil) ?? screens.first { $0.frame.contains(mouse) }?.cgDirectDisplayID ?? CGMainDisplayID()
        guard display != id else { return }
        stop()
        guard Access.screen.granted else { return }

        display = id
        sampler = Task {
            var last = changed
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                if changed != last { last = changed; compare() }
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
        Task { @MainActor in if stream === self.stream { self.stop() } }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard buffer.isValid,
              let rows = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = rows.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let pixels = buffer.imageBuffer else { return }
        let size = CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
        let areas = (rows.first?[.dirtyRects] as? [CFDictionary])?.compactMap { CGRect(dictionaryRepresentation: $0) } ?? [CGRect(origin: .zero, size: size)]
        MainActor.assumeIsolated {
            guard stream === self.stream else { return }
            latest = pixels
            let now = ContinuousClock.now
            changed = now
            if areas.reduce(0, { $0 + $1.width * $1.height }) > size.width * size.height / 60 { moved = now }
        }
    }
    // The system reports far more as redrawn than has changed, so small grey copies are compared.
    private func compare() {
        guard let latest else { return }
        let source = CIImage(cvPixelBuffer: latest), width = 192, height = 112
        let small = source.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 112 / source.extent.height,
            kCIInputAspectRatioKey: 192 / source.extent.width / (112 / source.extent.height)])
        var fresh = [UInt8](repeating: 0, count: width * height)
        Self.renderer.render(small, toBitmap: &fresh, rowBytes: width, bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        defer { grid = fresh }
        guard grid.count == fresh.count else { return }
        var spots = [Int: Int]()
        for i in fresh.indices where abs(Int(fresh[i]) - Int(grid[i])) > 12 { spots[i / width / 8 * 24 + i % width / 8, default: 0] += 1 }
        let now = ContinuousClock.now
        for patch in spots.keys where spots[patch]! > 1 {
            let count = ticks[patch].map { now - $0.last < .milliseconds(1500) ? $0.count + 1 : 1 } ?? 1
            ticks[patch] = (now, count)
            if count < 4 { stirred = now }
        }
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

    func settle(_ least: Duration, most: Duration) async throws {
        let start = ContinuousClock.now, end = start + most
        try await Task.sleep(until: min(start + least, end), clock: .continuous)
        while ContinuousClock.now < min(end, moved + .milliseconds(200)) {
            try await Task.sleep(until: min(end, moved + .milliseconds(200)), clock: .continuous)
        }
    }

    // The first change since a given moment, after a pause. The pause keeps a busy page from being looked at without end.
    func change(since before: ContinuousClock.Instant, after pause: Duration, within limit: Duration, or called: () -> Bool = { false }) async throws {
        let start = ContinuousClock.now
        while !called(), ContinuousClock.now < start + limit, news <= before || ContinuousClock.now < start + pause {
            try await Task.sleep(for: .milliseconds(100))
        }
        if news > before { try await settle(.zero, most: .seconds(1)) }
    }

    func image(_ width: CGFloat, height: CGFloat = .infinity) async throws -> (CGDirectDisplayID, CGImage) {
        try Task.checkCancellation()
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
