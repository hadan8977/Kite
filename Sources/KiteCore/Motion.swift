import CoreGraphics
import Foundation

// How a hand gets from one place to another: in a slight arc, starting and ending at rest, and longer the further it is.
// The speed is the minimum-jerk profile measured in human arms.
public struct Flight: Sendable {
    public let from, to: CGPoint, time: Double
    private let lift: CGVector
    public init(_ from: CGPoint, _ to: CGPoint, least: Double = 0) {
        self.from = from; self.to = to
        let dx = to.x - from.x, dy = to.y - from.y, far = hypot(dx, dy)
        time = far < 2 ? 0 : max(least, min(0.32, 0.26 * pow(far / 1400, 0.4)))
        // A hand swings over the way, never under it.
        // What it carries goes straight, or a line it draws would be bent.
        let bend = least > 0 ? 0 : min(0.07 * far, 36) * (dx < 0 ? -1 : 1)
        lift = far < 2 ? .zero : CGVector(dx: dy / far * bend, dy: -dx / far * bend)
    }
    public func at(_ seconds: Double) -> CGPoint {
        let t = time > 0 ? min(1, max(0, seconds / time)) : 1, s = t * t * t * (10 + t * (6 * t - 15)), up = 4 * s * (1 - s)
        return CGPoint(x: from.x + (to.x - from.x) * s + lift.dx * up, y: from.y + (to.y - from.y) * s + lift.dy * up)
    }
}

// A line the way a pen leaves it: thin where it touches down and lifts off, and thinner where the hand was quick.
public enum Pen {
    public struct Dot: Sendable {
        public var at: CGPoint, width: CGFloat
        public init(_ at: CGPoint, _ width: CGFloat) { self.at = at; self.width = width }
    }
    // The same line in even steps, so that drawing it dot by dot has one speed.
    public static func spread(_ points: [CGPoint], step: CGFloat = 3) -> [CGPoint] {
        guard var last = points.first else { return [] }
        var even = [last], ahead = step
        for point in points.dropFirst() {
            var far = hypot(point.x - last.x, point.y - last.y)
            while far >= ahead {
                last = CGPoint(x: last.x + (point.x - last.x) * ahead / far, y: last.y + (point.y - last.y) * ahead / far)
                even.append(last); far -= ahead; ahead = step
            }
            ahead -= far; last = point
        }
        return even + [last]
    }
    public static func taper(_ dots: [Dot], lifted: Bool = true) -> [Dot] {
        var gone: CGFloat = 0
        let way = dots.indices.map { i in if i > 0 { gone += hypot(dots[i].at.x - dots[i - 1].at.x, dots[i].at.y - dots[i - 1].at.y) }; return gone }
        let down = min(12, gone * 0.3), up = min(20, gone * 0.4)
        return zip(dots, way).map { dot, s in
            let t = min(1, down > 0 ? s / down : 1, lifted && up > 0 ? (gone - s) / up : 1)
            return Dot(dot.at, dot.width * (0.35 + 0.65 * t * (2 - t)))
        }
    }
    // A round dot everywhere and a piece between each two, all wound the same way, so that together they fill one shape.
    public static func outline(_ dots: some Collection<Dot>) -> CGPath {
        let path = CGMutablePath()
        var last: Dot?
        for dot in dots {
            path.addEllipse(in: CGRect(x: dot.at.x - dot.width / 2, y: dot.at.y - dot.width / 2, width: dot.width, height: dot.width))
            if let a = last, case let far = hypot(dot.at.x - a.at.x, dot.at.y - a.at.y), far > 0 {
                let n = CGVector(dx: (dot.at.y - a.at.y) / far / 2, dy: -(dot.at.x - a.at.x) / far / 2)
                path.addLines(between: [CGPoint(x: a.at.x + n.dx * a.width, y: a.at.y + n.dy * a.width), CGPoint(x: dot.at.x + n.dx * dot.width, y: dot.at.y + n.dy * dot.width),
                                        CGPoint(x: dot.at.x - n.dx * dot.width, y: dot.at.y - n.dy * dot.width), CGPoint(x: a.at.x - n.dx * a.width, y: a.at.y - n.dy * a.width)])
                path.closeSubpath()
            }
            last = dot
        }
        return path
    }
}
