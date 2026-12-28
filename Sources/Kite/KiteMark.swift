import SwiftUI

struct KiteMark: Shape {
    // Preserve the two wing contours and open their gap at menu-bar sizes.
    static let outline = make(left: 40.805)
    static let small = make(left: 38.805)

    private static func make(left: Double) -> CGPath {
        let path = CGMutablePath()
        func wing(_ x: Double, _ y: Double, size: Double, angle: Double, width: Double) {
            let a = angle * .pi / 180
            func coordinate(_ v: Double) -> Double { copysign(pow(abs(v), 2 / 1.42), v) }
            let points = (0..<240).map { i -> CGPoint in
                let t = Double(i) * .pi / 120
                let u = width * coordinate(cos(t))
                let v = (sin(t) < 0 ? 0.86 : 1.14) * coordinate(sin(t)) - 1.14
                return CGPoint(x: x + size * (u * cos(a) - v * sin(a)),
                               y: y + size * (u * sin(a) + v * cos(a)))
            }
            path.addLines(between: points)
            path.closeSubpath()
        }
        wing(50, 90, size: 40, angle: 38, width: 0.62)
        wing(left, 90, size: 30, angle: -24, width: 0.50)
        let bounds = path.boundingBoxOfPath
        let k = 92 / max(bounds.width, bounds.height)
        var fit = CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: 50 - k * bounds.midX, ty: 50 - k * bounds.midY)
        return path.copy(using: &fit)!
    }

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 100
        return Path(scale <= 0.24 ? Self.small : Self.outline).applying(CGAffineTransform(translationX: rect.midX - 50*scale, y: rect.midY - 50*scale)
            .scaledBy(x: scale, y: scale))
    }
}
