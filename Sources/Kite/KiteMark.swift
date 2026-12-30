import SwiftUI

// Two wings joined at the waist. `flap` turns them about that joint, in degrees; zero is the logo.
struct KiteMark: Shape {
    static let blue = Color(red: 0.122, green: 0.42, blue: 1)
    var flap = 0.0
    var animatableData: Double { get { flap } set { flap = newValue } }

    // Each wing is an asymmetric superellipse standing on its tail.
    private static func wing(_ x: Double, size: Double, angle: Double, width: Double) -> CGPath {
        let a = angle * .pi / 180, path = CGMutablePath()
        func power(_ v: Double) -> Double { copysign(pow(abs(v), 2 / 1.42), v) }
        path.addLines(between: (0..<240).map { i in
            let t = Double(i) * .pi / 120
            let u = width * power(cos(t)), v = (sin(t) < 0 ? 0.86 : 1.14) * power(sin(t)) - 1.14
            return CGPoint(x: x + size * (u * cos(a) - v * sin(a)), y: 90 + size * (u * sin(a) + v * cos(a)))
        })
        path.closeSubpath()
        return path
    }
    private static let large = wing(50, size: 40, angle: 33, width: 0.62)
    private static let small = wing(42.25, size: 30, angle: -18, width: 0.5)
    private static let waist = CGPoint(x: 46.946, y: 69.925)
    private static let box = large.boundingBoxOfPath.union(small.boundingBoxOfPath)

    func path(in rect: CGRect) -> Path {
        let scale = 0.92 * min(rect.width, rect.height) / max(Self.box.width, Self.box.height)
        let seat = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -Self.box.midX, y: -Self.box.midY)
        func turned(_ degrees: Double) -> CGAffineTransform {
            CGAffineTransform(translationX: Self.waist.x, y: Self.waist.y).rotated(by: degrees * .pi / 180)
                .translatedBy(x: -Self.waist.x, y: -Self.waist.y).concatenating(seat)
        }
        var path = Path()
        path.addPath(Path(Self.large), transform: turned(flap))
        path.addPath(Path(Self.small), transform: turned(-flap))
        return path
    }
}
