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
        let blue = NSColor(srgbRed: 0.08, green: 0.30, blue: 0.79, alpha: 1)
        let sky = NSColor(srgbRed: 0.22, green: 0.76, blue: 1, alpha: 1)
        NSGradient(starting: blue, ending: sky)!.draw(in: tile, angle: 68)
        NSColor.white.withAlphaComponent(0.24).setStroke()
        tile.lineWidth = 5; tile.stroke()
        // Same two folds as the wing in the floating panel.
        let wing = NSBezierPath()
        wing.move(to: NSPoint(x: 772,y: 730))
        wing.curve(to: NSPoint(x: 705,y: 803), controlPoint1: NSPoint(x: 798,y: 800), controlPoint2: NSPoint(x: 771,y: 825))
        wing.line(to: NSPoint(x: 253,y: 642))
        wing.curve(to: NSPoint(x: 249,y: 552), controlPoint1: NSPoint(x: 196,y: 623), controlPoint2: NSPoint(x: 198,y: 573))
        wing.line(to: NSPoint(x: 437,y: 453))
        wing.line(to: NSPoint(x: 494,y: 268))
        wing.curve(to: NSPoint(x: 580,y: 268), controlPoint1: NSPoint(x: 510,y: 212), controlPoint2: NSPoint(x: 553,y: 217))
        wing.close()
        NSGradient(starting: NSColor.white.withAlphaComponent(0.82), ending: .white)!.draw(in: wing, angle: 63)
        let crease = NSBezierPath()
        crease.move(to: NSPoint(x: 772,y: 793))
        crease.line(to: NSPoint(x: 437,y: 453))
        crease.line(to: NSPoint(x: 540,y: 180))
        crease.close()
        wing.addClip()
        NSGradient(starting: NSColor(srgbRed: 0.51,green: 0.79,blue: 1,alpha: 1),ending: .white)!.draw(in: crease,angle: 120)
        NSGraphicsContext.current = nil
        let name = "icon_\(size)x\(size)" + (density == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(name))
    }
}
