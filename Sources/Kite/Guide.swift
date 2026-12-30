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

    // Kite's own hand: its pen, its pointer and an open microphone. Everything else stays neutral.
    static let ink = Color(red: 0.945, green: 0.286, blue: 0.11)
    static let halo = Color.white.opacity(0.85)
    static let pen: [(Color, CGFloat)] = [(halo, 5), (ink, 2.6)]
    func path(pad: CGFloat = 0) -> Path {
        let start = from, end = to
        var path = Path()
        let box = CGRect(x: min(start.x,end.x), y: min(start.y,end.y), width: abs(end.x-start.x), height: abs(end.y-start.y))
            .insetBy(dx: -pad, dy: -pad)
        switch style {
        case .ring:
            // One pen loop from the upper left that passes its own start and drifts outward.
            let a = box.width/2, b = box.height/2, drift = min(6, min(a,b)*0.12)
            for i in 0...120 {
                let t = CGFloat(i)/120, angle = -2.35 + t*6.95, late = max(0, (t-0.6)/0.4)
                let out = drift*late*late
                let p = CGPoint(x: box.midX + (a+out)*cos(angle), y: box.midY + (b+out)*sin(angle))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
        case .box:
            let radius = min(10, min(box.width,box.height)*0.26)
            path.addRoundedRect(in: box, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        case .underline:
            path.move(to: CGPoint(x: box.minX, y: box.maxY))
            path.addQuadCurve(to: CGPoint(x: box.maxX, y: box.maxY),
                              control: CGPoint(x: box.midX, y: box.maxY + min(8, box.width*0.08 + 1.5)))
        case .arrow:
            let dx = end.x-start.x, dy = end.y-start.y, length = max(1, hypot(dx,dy))
            let bow = min(34, length*0.18)/length
            let bend = CGPoint(x: (start.x+end.x)/2 + dy*bow, y: (start.y+end.y)/2 - dx*bow)
            let angle = atan2(end.y-bend.y, end.x-bend.x), head = min(13, length*0.4)
            path.move(to: start); path.addQuadCurve(to: end, control: bend)
            path.move(to: CGPoint(x: end.x - head*cos(angle-0.55), y: end.y - head*sin(angle-0.55)))
            path.addLine(to: end)
            path.addLine(to: CGPoint(x: end.x - head*cos(angle+0.55), y: end.y - head*sin(angle+0.55)))
        default: break
        }
        return path
    }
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

struct Hint: View {
    let guides: [Guide]
    var avoid = CGRect.null
    private func anchors(_ size: CGSize) -> [CGPoint] {
        let area = CGRect(origin: .zero, size: size)
        var labels = [CGRect]()
        let targets = guides.map { $0.bounds.insetBy(dx: -8, dy: -8) }
        return guides.map { guide in
            guard !guide.text.isEmpty else { return .zero }
            let r = guide.bounds
            let x = min(max(100, r.midX), size.width-100), y = min(max(32, r.midY), size.height-32)
            var choices = [CGPoint(x:x,y:r.maxY+55), CGPoint(x:x,y:r.minY-40),
                           CGPoint(x:r.maxX+123,y:y), CGPoint(x:r.minX-123,y:y)]
            for row in 0...guides.count {
                let d = CGFloat(row) * 64
                for dx: CGFloat in [0, 200, -200] {
                    choices += [CGPoint(x:x+dx,y:y+d), CGPoint(x:x+dx,y:y-d)]
                }
            }
            func box(_ p: CGPoint) -> CGRect { CGRect(x:p.x-96, y:p.y-30, width:192, height:60) }
            let free = choices.filter { p in
                let b = box(p)
                return area.contains(b) && !labels.contains(where: { $0.intersects(b) })
            }
            let clear = free.filter { !box($0).intersects(avoid) }
            let p = clear.first { p in !targets.contains { $0.intersects(box(p)) } }
                ?? clear.first ?? free.first ?? CGPoint(x:x,y:y)
            labels.append(box(p))
            return p
        }
    }
    var body: some View {
        GeometryReader { geo in
            let labels = anchors(geo.size)
            ForEach(Array(guides.enumerated()), id: \.element.id) { index, guide in
                Stroke(guide: guide, label: labels[index], origin: avoid.intersects(CGRect(origin: .zero, size: geo.size)) ? CGPoint(x: avoid.midX, y: avoid.midY) : nil)
            }
        }
    }
}

private struct Stroke: View {
    let guide: Guide
    let label: CGPoint
    let origin: CGPoint?
    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) var reduced
    var body: some View {
        GeometryReader { geo in
            let p = guide.from
            if guide.style == .point {
                let flip: CGFloat = p.x + 30 > geo.size.width ? -1 : 1, up: CGFloat = p.y + 30 > geo.size.height ? -1 : 1
                let start = origin ?? CGPoint(x: p.x + 24, y: p.y + 20)
                Pointer().scaleEffect(x: flip, y: up)
                    .position(landed || reduced ? CGPoint(x: p.x + 10 * flip, y: p.y + 10 * up) : start)
                    .opacity(landed || reduced ? 1 : 0)
            } else {
                let line = guide.path(pad: 5).trim(from: 0, to: landed || reduced ? 1 : 0)
                line.stroke(Guide.halo, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                line.stroke(Guide.ink, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
            }
            if !guide.text.isEmpty {
                Text(guide.text).font(.label)
                    .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 164).fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .modifier(Chrome(radius: 16)).position(label)
                    .opacity(landed || reduced ? 1 : 0)
            }
        }.onAppear {
            // The pointer flies out of the glass and settles on its target.
            let flight: Animation = guide.style == .point ? .spring(duration: 0.46, bounce: 0.12) : .easeOut(duration: 0.36)
            withAnimation(reduced ? nil : flight) { landed = true }
        }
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
        context.setLineCap(.round); context.setLineJoin(.round)
        var boxes = [String]()
        for path in paths {
            let line = path.offsetBy(dx: offset.x, dy: offset.y).cgPath
            for (color, width) in Guide.pen {
                context.addPath(line); context.setStrokeColor(NSColor(color).cgColor)
                context.setLineWidth(width); context.strokePath()
            }
            let box = line.boundingBoxOfPath
            let values = [box.minX / size.width, box.minY / size.height, box.maxX / size.width, box.maxY / size.height]
            boxes.append(values.map { String(Int((min(1, max(0, $0)) * 1000).rounded())) }.joined(separator: " "))
        }
        guard let painted = context.makeImage() else { throw Issue.hint("Action interrupted") }
        return (painted, "\nThe user marked on the screen, in orange: " + boxes.joined(separator: ", "))
    }
}

struct Ink: View {
    @ObservedObject var drawing: Drawing
    @State var toolsAtTop: Bool
    var done: () -> Void
    @State private var tool: Mark?
    @State private var last: CGPoint?
    @State private var height: CGFloat = 0
    private var gap: CGFloat {
        let bar = drawing.bar
        guard height > 0, !bar.isNull else { return 0 }
        if toolsAtTop { return bar.maxY > height - 60 ? height - bar.minY : 0 }
        return bar.minY < 60 ? bar.maxY : 0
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
                    for (color, width) in Guide.pen {
                        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            .background(Color.black.opacity(0.01)).contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .gesture(DragGesture(minimumDistance: 2).onChanged {
                let p = $0.location
                if let tool {
                    drawing.stroke = Guide($0.startLocation, p, tool, "").path()
                } else {
                    var path = drawing.stroke ?? Path()
                    let a = last ?? $0.startLocation
                    if last == nil { path.move(to: a) }
                    path.addQuadCurve(to: CGPoint(x: (a.x+p.x)/2, y: (a.y+p.y)/2), control: a)
                    last = p
                    drawing.stroke = path
                }
                // The tools step out of the way of the pen.
                let edge = toolsAtTop ? $0.location.y : height - $0.location.y
                if edge < 74 + gap { withAnimation(.spring(duration: 0.3)) { toolsAtTop.toggle() } }
            }.onEnded {
                if var stroke = drawing.stroke {
                    if tool == nil { stroke.addLine(to: $0.location) }
                    drawing.marks.append(stroke)
                }
                drawing.stroke = nil; last = nil
            })
            HStack(spacing: 2) {
                Button { tool = nil } label: {
                    Image(systemName: "pencil").foregroundStyle(tool == nil ? Guide.ink : Color.primary)
                }
                .background(Color.primary.opacity(tool == nil ? 0.1 : 0), in: Circle())
                .accessibilityLabel("Pen").help("Pen").accessibilityAddTraits(tool == nil ? .isSelected : [])
                ForEach(brushes, id: \.style) { brush in
                    Button { tool = brush.style } label: {
                        brush.path().stroke(brush.style == tool ? Guide.ink : Color.primary,
                                            style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                            .frame(width: 18, height: 18)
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
