import Foundation

// How a hand gets from one place to another: in a slight arc, starting and ending at rest, and longer the further it is.
// The speed is the minimum-jerk profile measured in human arms.
public struct Flight: Sendable {
    public let from, to: CGPoint, time: Double
    private let lift: CGVector
    public init(_ from: CGPoint, _ to: CGPoint) {
        self.from = from; self.to = to
        let dx = to.x - from.x, dy = to.y - from.y, far = hypot(dx, dy)
        time = far < 2 ? 0 : 0.12 + 0.23 * min(1, far / 1400).squareRoot()
        // A hand swings over the way, never under it.
        let bend = min(0.07 * far, 36) * (dx < 0 ? -1 : 1)
        lift = far < 2 ? .zero : CGVector(dx: dy / far * bend, dy: -dx / far * bend)
    }
    public static func ease(_ t: Double) -> Double { let t = min(1, max(0, t)); return t * t * t * (10 + t * (6 * t - 15)) }
    public func at(_ seconds: Double) -> CGPoint {
        let s = time > 0 ? Self.ease(seconds / time) : 1, up = 4 * s * (1 - s)
        return CGPoint(x: from.x + (to.x - from.x) * s + lift.dx * up, y: from.y + (to.y - from.y) * s + lift.dy * up)
    }
}
