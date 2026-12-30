import AppKit
import SwiftUI

@main enum ExportIcon {
    @MainActor static func main() throws {
        let tile = Path(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerRadius: 185, style: .continuous).cgPath
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        for size in [16, 32, 128, 256, 512] {
            for density in [1, 2] {
                let side = size * density
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                              bytesPerRow: 0, bitsPerPixel: 0)!
                let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
                let scale = CGFloat(side) / 1024
                context.translateBy(x: 0, y: CGFloat(side))
                context.scaleBy(x: scale, y: -scale)
                context.addPath(tile)
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.setStrokeColor(CGColor(gray: 0, alpha: 0.13))
                context.setLineWidth(5)
                context.drawPath(using: .fillStroke)
                let span: CGFloat = 606
                context.translateBy(x: 512 - span/2, y: 512 - span/2)
                context.scaleBy(x: span/100, y: span/100)
                context.addPath(KiteMark().path(in: CGRect(x: 0, y: 0, width: 100, height: 100)).cgPath)
                context.setFillColor(NSColor(KiteMark.blue).cgColor)
                context.fillPath()
                context.flush()
                let name = "icon_\(size)x\(size)" + (density == 2 ? "@2x" : "") + ".png"
                try bitmap.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(name))
            }
        }
    }
}
