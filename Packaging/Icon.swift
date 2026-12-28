import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let side = size * density
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let scale = CGFloat(side) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
        let tile = NSBezierPath(roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832), xRadius: 192, yRadius: 192)
        NSGradient(starting: NSColor(srgbRed: 0.13, green: 0.30, blue: 0.85, alpha: 1),
                   ending: NSColor(srgbRed: 0.19, green: 0.77, blue: 1, alpha: 1))!.draw(in: tile, angle: 70)
        func fold(_ points: [(Int, Int)], color: NSColor) {
            let path = NSBezierPath()
            for (idx, p) in points.enumerated() {
                let point = NSPoint(x: CGFloat(p.0), y: CGFloat(p.1))
                if idx == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            path.close()
            color.setFill()
            path.fill()
            path.lineWidth = 14
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()
        }
        fold([(423,481),(484,328),(770,768)], color: NSColor(white: 1, alpha: 0.46))
        fold([(220,540),(439,463),(770,768)], color: .white)
        fold([(484,421),(590,226),(770,768)], color: .white)
        NSGraphicsContext.current = nil
        let name = "icon_\(size)x\(size)" + (density == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(name))
    }
}
