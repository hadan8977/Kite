import SwiftUI
import KiteCore

typealias Mark = Action.Verb

struct Guide: Identifiable {
    let id = UUID()
    let from: CGPoint
    let to: CGPoint
    let style: Mark
    let text: String
    init?(_ action: Action, _ shot: Shot) {
        let p = action.at
        guard p.count >= 2 else { return nil }
        func at(_ i: Int) -> CGPoint {
            CGPoint(x: shot.bounds.width * p[i] / 1000, y: shot.bounds.height * p[i+1] / 1000)
        }
        self.init(at(0), at(p.count == 4 ? 2 : 0), action.verb, String(action.text.prefix(24)))
    }
    init(_ a: CGPoint, _ b: CGPoint, _ mark: Mark, _ label: String) {
        from = a; to = b; style = mark; text = label
    }
    var bounds: CGRect { CGRect(x: min(from.x,to.x), y: min(from.y,to.y),
                                width: max(1,abs(from.x-to.x)), height: max(1,abs(from.y-to.y))) }

    // Kite's own hand: its pen and its pointer.
    static let ink = KiteMark.blue
    static let halo = Color.white.opacity(0.85)
    static let nib: CGFloat = 3
    // The strokes it takes, one after the other.
    func strokes(pad: CGFloat = 0) -> [[Pen.Dot]] {
        let box = bounds.insetBy(dx: -pad, dy: -pad)
        func curve(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint) -> [CGPoint] {
            (0...40).map { let t = CGFloat($0) / 40, u = 1 - t; return CGPoint(x: u*u*a.x + 2*u*t*c.x + t*t*b.x, y: u*u*a.y + 2*u*t*c.y + t*t*b.y) }
        }
        var lines: [[CGPoint]]
        switch style {
        case .ring:
            // One pen loop from the upper left that passes its own start and drifts outward.
            let a = box.width/2, b = box.height/2, drift = min(6, min(a,b)*0.12)
            lines = [(0...120).map { i in
                let t = CGFloat(i)/120, angle = -2.35 + t*6.95, late = max(0, (t-0.6)/0.4), out = drift*late*late
                return CGPoint(x: box.midX + (a+out)*cos(angle), y: box.midY + (b+out)*sin(angle))
            }]
        case .box:
            // Round the corners once, and a little past the start.
            let r = min(10, min(box.width,box.height)*0.26)
            let corners = [(box.maxX-r, box.minY+r, -90.0), (box.maxX-r, box.maxY-r, 0), (box.minX+r, box.maxY-r, 90), (box.minX+r, box.minY+r, 180)]
            let round = corners.flatMap { x, y, start in (0...6).map { i in
                let angle = (start + Double(i) * 15) * .pi / 180
                return CGPoint(x: x + r*cos(angle), y: y + r*sin(angle))
            } }
            lines = [[CGPoint(x: box.minX+r, y: box.minY)] + round + [CGPoint(x: min(box.minX+r+18, box.maxX-r), y: box.minY)]]
        case .underline:
            lines = [curve(CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.midX, y: box.maxY + min(8, box.width*0.08 + 1.5)), CGPoint(x: box.maxX, y: box.maxY))]
        case .arrow:
            // The shaft first, then the head from its tip.
            let dx = to.x-from.x, dy = to.y-from.y, length = max(1, hypot(dx,dy)), bow = min(34, length*0.18)/length
            let bend = CGPoint(x: (from.x+to.x)/2 + dy*bow, y: (from.y+to.y)/2 - dx*bow), angle = atan2(to.y-bend.y, to.x-bend.x), head = min(13, length*0.4)
            lines = [curve(from, bend, to)] + [-0.55, 0.55].map { [to, CGPoint(x: to.x - head*cos(angle+$0), y: to.y - head*sin(angle+$0))] }
        default: lines = []
        }
        return lines.map { Pen.taper(Pen.spread($0, step: 2).map { Pen.Dot($0, Self.nib) }) }
    }
}

// Strokes as far as the pen has come.
struct Nib: Shape {
    let strokes: [[Pen.Dot]]
    var shown = 1.0
    var animatableData: Double { get { shown } set { shown = newValue } }
    func path(in _: CGRect) -> Path {
        var left = Int((shown * Double(strokes.reduce(0) { $0 + $1.count })).rounded())
        return strokes.reduce(into: Path()) { path, dots in
            path.addPath(Path(Pen.outline(dots.prefix(max(0, left))))); left -= dots.count
        }
    }
    // On any background: the ink, with a light edge around it.
    static let edge = StrokeStyle(lineWidth: 2.4, lineJoin: .round)
    var inked: some View { stroke(Guide.halo, style: Self.edge).overlay { fill(Guide.ink) } }
}

struct Pointer: View {
    var body: some View {
        let shape = Path { path in
            path.move(to: CGPoint(x: 4, y: 4))
            path.addLine(to: CGPoint(x: 23, y: 11.5))
            path.addQuadCurve(to: CGPoint(x: 11.5, y: 23), control: CGPoint(x: 13.5, y: 13.5))
            path.closeSubpath()
        }
        shape.stroke(.white, style: StrokeStyle(lineWidth: 5, lineJoin: .round))
            .overlay { shape.stroke(Guide.ink, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round)) }
            .overlay { shape.fill(Guide.ink) }
            .frame(width: 28, height: 28)
            .shadow(color: .black.opacity(0.22), radius: 3, y: 1.5)
    }
}

// What Kite's own pointer does when it presses, and what comes of it.
final class Taps: ObservableObject { @Published var count = 0 }
struct Hand: View {
    @ObservedObject var taps: Taps
    var body: some View {
        Pointer().phaseAnimator([1, 0.8], trigger: taps.count) { $0.scaleEffect($1, anchor: UnitPoint(x: 1/7, y: 1/7)) } animation: { $0 < 1 ? .easeOut(duration: 0.06) : .spring(duration: 0.25, bounce: 0.3) }
    }
}
struct Ring: View {
    @ObservedObject var taps: Taps
    var body: some View {
        Circle().strokeBorder(Guide.halo, lineWidth: 4).overlay { Circle().inset(by: 0.75).strokeBorder(Guide.ink, lineWidth: 2.5) }.keyframeAnimator(initialValue: 1.0, trigger: taps.count) { $0.scaleEffect(0.25 + 0.75 * $1).opacity(1 - $1 * $1) } keyframes: { _ in
            MoveKeyframe(0)
            LinearKeyframe(1, duration: 0.38, timingCurve: .easeOut)
        }
    }
}

struct Hint: View {
    let guides: [Guide]
    // Where the bar and the words stand, and where the pointer comes from.
    var taken = [CGRect](), nest: CGPoint?
    // Each label stands close to its mark, an arrow's at its tail, clear of the marks, the other labels, the bar and the words.
    private func anchors(_ size: CGSize) -> [CGPoint] {
        let area = CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8)
        let marks = guides.map { $0.style == .point ? CGRect(origin: $0.from, size: CGSize(width: 30, height: 30)) : $0.bounds.insetBy(dx: -8, dy: -8) }
        var labels = [CGRect]()
        return zip(guides, marks).map { guide, mark in
            guard !guide.text.isEmpty else { return .zero }
            let text = (guide.text as NSString).boundingRect(with: CGSize(width: 164, height: 40), options: .usesLineFragmentOrigin, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).size
            let w = ceil(text.width) + 26, h = ceil(text.height) + 18, r = guide.style == .arrow ? CGRect(origin: guide.from, size: .zero) : mark
            func side(_ dx: CGFloat, _ dy: CGFloat) -> CGRect {
                CGRect(x: min(max(area.minX, r.midX + dx - w/2), area.maxX - w), y: min(max(area.minY, r.midY + dy - h/2), area.maxY - h), width: w, height: h)
            }
            let across = r.width/2 + 8 + w/2, along = r.height/2 + 8 + h/2
            let sides = (0...guides.count).flatMap { row -> [CGRect] in
                let d = CGFloat(row) * (h + 6)
                return [side(0, along + d), side(0, -along - d), side(across, d), side(-across, d)]
            }
            func clear(_ others: [CGRect]) -> CGRect? { sides.first { side in !others.contains { $0.intersects(side) } } }
            let box = clear(marks + labels + taken) ?? clear(labels + taken) ?? sides[0]
            labels.append(box)
            return CGPoint(x: box.midX, y: box.midY)
        }
    }
    var body: some View {
        GeometryReader { geo in
            let labels = anchors(geo.size)
            ForEach(Array(guides.enumerated()), id: \.element.id) { index, guide in
                Stroke(guide: guide, label: labels[index], nest: nest)
            }
        }
    }
}

// Along the way of a hand.
private struct Along: ViewModifier, Animatable {
    let way: Flight
    var gone: Double
    var animatableData: Double { get { gone } set { gone = newValue } }
    func body(content: Content) -> some View { content.position(way.at(gone)).opacity(min(1, gone / 0.1)) }
}

private struct Stroke: View {
    let guide: Guide, strokes: [[Pen.Dot]]
    let label: CGPoint
    let nest: CGPoint?
    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) var reduced
    init(guide: Guide, label: CGPoint, nest: CGPoint?) { self.guide = guide; self.label = label; self.nest = nest; strokes = guide.strokes(pad: 5) }
    var body: some View {
        GeometryReader { geo in
            let p = guide.from, on = landed || reduced || previewing
            let flip: CGFloat = p.x + 30 > geo.size.width ? -1 : 1, up: CGFloat = p.y + 30 > geo.size.height ? -1 : 1
            let way = Flight(nest ?? CGPoint(x: p.x + 40, y: p.y + 32), CGPoint(x: p.x + 10 * flip, y: p.y + 10 * up), least: 0.3)
            // A pen draws at one speed, whatever it draws.
            let time = guide.style == .point ? way.time : min(0.7, max(0.2, Double(strokes.reduce(0) { $0 + $1.count }) * 2 / 1300))
            Group {
                if guide.style == .point { Pointer().scaleEffect(x: flip, y: up).modifier(Along(way: way, gone: on ? time : 0)).animation(reduced ? nil : .linear(duration: time), value: on) }
                else { Nib(strokes: strokes, shown: on ? 1 : 0).inked.animation(reduced ? nil : .timingCurve(0.3, 0.1, 0.5, 1, duration: time), value: on) }
            }
            if !guide.text.isEmpty {
                Text(guide.text).font(.label)
                    .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 164).fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .modifier(Chrome(radius: 16)).position(label)
                    .opacity(on ? 1 : 0).offset(y: on ? 0 : label.y > guide.bounds.midY ? -6 : 6)
                    .animation(reduced ? nil : .smooth(duration: 0.22).delay(time * 0.8), value: on)
            }
        }.onAppear { landed = true }
    }
}

@MainActor final class Drawing: ObservableObject {
    let display: CGDirectDisplayID
    let offset: CGPoint
    @Published var bar = CGRect.null
    @Published var marks = [Path]()
    @Published var stroke: Path?
    var paths: [Path] { marks + (stroke.map { [$0] } ?? []) }

    init?(_ screen: NSScreen) {
        guard let display = screen.cgDirectDisplayID else { return nil }
        self.display = display
        let area = screen.visibleFrame
        offset = CGPoint(x: area.minX - screen.frame.minX, y: screen.frame.maxY - area.maxY)
    }

    func paint(_ image: CGImage) throws -> (CGImage, String) {
        let size = CGDisplayBounds(display).size
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Issue.hint("Action interrupted") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.translateBy(x: 0, y: CGFloat(image.height))
        context.scaleBy(x: CGFloat(image.width) / size.width, y: -CGFloat(image.height) / size.height)
        context.setLineJoin(.round); context.setLineWidth(Nib.edge.lineWidth)
        context.setStrokeColor(NSColor(Guide.halo).cgColor); context.setFillColor(NSColor(Guide.ink).cgColor)
        var boxes = [String]()
        for path in paths {
            let line = path.offsetBy(dx: offset.x, dy: offset.y).cgPath
            context.addPath(line); context.strokePath()
            context.addPath(line); context.fillPath()
            let box = line.boundingBoxOfPath
            let values = [box.minX / size.width, box.minY / size.height, box.maxX / size.width, box.maxY / size.height]
            boxes.append(values.map { String(Int((min(1, max(0, $0)) * 1000).rounded())) }.joined(separator: " "))
        }
        guard let painted = context.makeImage() else { throw Issue.hint("Action interrupted") }
        return (painted, "\nThe user marked on the screen, in blue: " + boxes.joined(separator: ", "))
    }
}

struct Ink: View {
    @ObservedObject var drawing: Drawing
    @State var toolsAtTop: Bool
    var done: () -> Void
    @State private var tool: Mark?
    // The user's own line, as steady as a hand would like it to be, and the moment of its last dot.
    @State private var line = [Pen.Dot]()
    @State private var last = Date.now
    @State private var height: CGFloat = 0
    private var gap: CGFloat {
        let bar = drawing.bar
        guard height > 0, !bar.isNull else { return 0 }
        if toolsAtTop { return bar.maxY > height - 60 ? height - bar.minY : 0 }
        return bar.minY < 60 ? bar.maxY : 0
    }
    // A dot follows the hand at a short distance, which takes out the tremor. A quick hand leaves a thinner line.
    private func write(_ p: CGPoint, _ time: Date, from start: CGPoint) {
        guard let a = line.last else { line = [Pen.Dot(start, Guide.nib)]; last = time; return }
        let next = CGPoint(x: a.at.x + (p.x - a.at.x) * 0.6, y: a.at.y + (p.y - a.at.y) * 0.6), far = hypot(next.x - a.at.x, next.y - a.at.y)
        guard far > 0.5 else { return }
        let speed = far / max(0.004, time.timeIntervalSince(last)), width = Guide.nib * (1.3 - 0.6 * min(1, speed / 1400)), steps = max(1, Int(far / 3))
        let before = line.count > 1 ? line[line.count - 2].at : a.at
        last = time
        // Between two dots the line keeps the direction it had.
        let c = CGPoint(x: a.at.x + (a.at.x - before.x) * 0.25, y: a.at.y + (a.at.y - before.y) * 0.25)
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps), u = 1 - t
            line.append(Pen.Dot(CGPoint(x: u*u*a.at.x + 2*u*t*c.x + t*t*next.x, y: u*u*a.at.y + 2*u*t*c.y + t*t*next.y), a.width + (a.width * 0.7 + width * 0.3 - a.width) * t))
        }
    }
    // Each button shows the stroke it draws.
    let brushes = [
        Guide(CGPoint(x: 2, y: 3), CGPoint(x: 16, y: 15), .ring, String(localized: "Circle")),
        Guide(CGPoint(x: 2, y: 4), CGPoint(x: 16, y: 11), .underline, String(localized: "Underline")),
        Guide(CGPoint(x: 1.5, y: 3.5), CGPoint(x: 16.5, y: 14.5), .box, String(localized: "Rectangle")),
        Guide(CGPoint(x: 3, y: 15), CGPoint(x: 15, y: 4), .arrow, String(localized: "Arrow"))]
    var body: some View {
        let paths = drawing.paths
        ZStack(alignment: toolsAtTop ? .top : .bottom) {
            Canvas { context, _ in
                for path in paths {
                    context.stroke(path, with: .color(Guide.halo), style: Nib.edge)
                    context.fill(path, with: .color(Guide.ink))
                }
            }
            .background(Color.black.opacity(0.01)).contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .gesture(DragGesture(minimumDistance: 2).onChanged {
                let p = $0.location
                if let tool { drawing.stroke = Nib(strokes: Guide($0.startLocation, p, tool, "").strokes()).path(in: .null) }
                else { write(p, $0.time, from: $0.startLocation); drawing.stroke = Path(Pen.outline(Pen.taper(line, lifted: false))) }
                // The tools step out of the way of the pen.
                let edge = toolsAtTop ? $0.location.y : height - $0.location.y
                if edge < 74 + gap { withAnimation(.spring(duration: 0.3)) { toolsAtTop.toggle() } }
            }.onEnded {
                if let stroke = drawing.stroke {
                    if tool == nil { line.append(Pen.Dot($0.location, line.last?.width ?? Guide.nib)) }
                    drawing.marks.append(tool == nil ? Path(Pen.outline(Pen.taper(line))) : stroke)
                }
                drawing.stroke = nil; line = []
            })
            HStack(spacing: 2) {
                Button { tool = nil } label: {
                    Image(systemName: "pencil").foregroundStyle(tool == nil ? Guide.ink : Color.primary)
                }
                .background(Color.primary.opacity(tool == nil ? 0.1 : 0), in: Circle())
                .accessibilityLabel("Pen").help("Pen").accessibilityAddTraits(tool == nil ? .isSelected : [])
                ForEach(brushes, id: \.style) { brush in
                    Button { tool = brush.style } label: {
                        Nib(strokes: brush.strokes().map { $0.map { Pen.Dot($0.at, 1.8) } }).fill(brush.style == tool ? Guide.ink : Color.primary).frame(width: 18, height: 18)
                    }
                        .background(Color.primary.opacity(brush.style == tool ? 0.1 : 0), in: Circle())
                        .accessibilityLabel(brush.text).help(brush.text)
                        .accessibilityAddTraits(brush.style == tool ? .isSelected : [])
                }
                Divider().frame(height: 16).padding(.horizontal, 4)
                Button { _ = drawing.marks.popLast() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(drawing.marks.isEmpty).help("Undo").accessibilityLabel("Undo")
                Button(action: done) { Image(systemName: "xmark") }.help("Done Esc").accessibilityLabel("End Annotation")
            }
            .buttonStyle(TapStyle()).padding(7).modifier(Chrome(radius:22)).padding(14)
            .padding(toolsAtTop ? .top : .bottom, gap)
        }
        .allowsWindowActivationEvents()
    }
}
