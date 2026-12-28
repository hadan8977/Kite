import SwiftUI
import KiteCore

typealias Mark = Proposal.Mark

struct Guide {
    var from: CGPoint
    var to: CGPoint
    var style: Mark
    var text = ""
    var click = false
    init?( _ action: Proposal, _ shot: Snapshot) {
        guard let point = shot.location(action) else { return nil }
        from = point; to = point
        style = action.action == .point ? action.mark ?? .point : .point
        if style != .point, let x = action.x2, let y = action.y2 {
            to = CGPoint(x: shot.bounds.minX + shot.bounds.width * Double(x)/1000,
                         y: shot.bounds.minY + shot.bounds.height * Double(y)/1000)
        }
        text = String((action.text ?? "").prefix(24))
    }
    init(click point: CGPoint) { from = point; to = point; style = .point; click = true }
    init(_ a: CGPoint, _ b: CGPoint, _ mark: Mark, _ label: String) {
        from = a; to = b; style = mark; text = label
    }
    var bounds: CGRect { CGRect(x: min(from.x,to.x), y: min(from.y,to.y),
                                width: max(1,abs(from.x-to.x)), height: max(1,abs(from.y-to.y))) }
}

struct Stroke: Shape {
    // The pen's vermilion. Everything else in the interface stays neutral.
    static let ink = Color(red: 0.945, green: 0.286, blue: 0.11)
    static let halo = Color.white.opacity(0.85)
    let start, end: CGPoint
    let mark: Mark
    var pad: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let box = CGRect(x: min(start.x,end.x), y: min(start.y,end.y), width: abs(end.x-start.x), height: abs(end.y-start.y))
            .insetBy(dx: -pad, dy: -pad)
        switch mark {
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
        case .point: break
        }
        return path
    }
}

struct Hint: View {
    var guide: Guide
    var avoid = CGRect.null
    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) var reduced
    private func anchor(_ size: CGSize) -> CGPoint {
        let r = guide.bounds
        let x = min(max(100, r.midX),size.width-100)
        let y = min(max(30, r.midY),size.height-30)
        let choices = [CGPoint(x:x,y:r.maxY+55), CGPoint(x:x,y:r.minY-40),
                       CGPoint(x:r.maxX+123,y:y), CGPoint(x:r.minX-123,y:y)]
        return choices.first { p in
            let label = CGRect(x: p.x-96,y:p.y-29,width:192,height:58)
            return CGRect(origin: .zero,size:size).contains(label) && !label.intersects(avoid)
        } ?? CGPoint(x:x, y:y < size.height/2 ? size.height-35 : 35)
    }
    var body: some View {
        GeometryReader { geo in
            let p = guide.from
            if guide.click {
                Circle().stroke(Stroke.halo, lineWidth: 4.5).overlay { Circle().stroke(Stroke.ink, lineWidth: 2.2) }
                    .frame(width: 18,height:18)
                    .scaleEffect(landed && !reduced ? 2 : 1).opacity(landed && !reduced ? 0 : 1)
                    .position(p)
            } else {
                if guide.style == .point {
                    let flip = p.x + 33 > geo.size.width
                    let up = p.y + 33 > geo.size.height
                    let pointer = Path { path in
                        path.move(to: CGPoint(x: 4.5, y: 4.5))
                        path.addLine(to: CGPoint(x: 25, y: 13))
                        path.addLine(to: CGPoint(x: 16, y: 16))
                        path.addLine(to: CGPoint(x: 13, y: 25))
                        path.closeSubpath()
                    }
                    pointer.stroke(.white, style: StrokeStyle(lineWidth: 3.5, lineJoin: .round))
                        .overlay { pointer.fill(.black) }.frame(width: 30,height:30)
                        .scaleEffect(x: flip ? -1 : 1, y: up ? -1 : 1)
                        .shadow(color: .black.opacity(0.24), radius: 2, y: 1)
                        .position(x:p.x+(flip ? -10.5 : 10.5), y:p.y+(up ? -10.5 : 10.5))
                        .offset(x: landed || reduced ? 0 : 18, y: landed || reduced ? 0 : 14)
                } else {
                    let line = Stroke(start: p, end: guide.to, mark: guide.style, pad: guide.style == .arrow ? 0 : 5)
                        .trim(from: 0, to: landed || reduced ? 1 : 0)
                    line.stroke(Stroke.halo, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    line.stroke(Stroke.ink, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                }
                if !guide.text.isEmpty {
                    Text(guide.text).font(.system(size: 13, weight: .medium))
                        .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 164).fixedSize(horizontal: true, vertical: true)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .modifier(Chrome(radius: 16)).position(anchor(geo.size))
                }
            }
        }.onAppear {
            withAnimation(reduced ? nil : .easeOut(duration: guide.click ? 0.24 : guide.style == .point ? 0.16 : 0.32)) { landed = true }
        }
    }
}

struct Ink: View {
    var done: () -> Void
    @State var tool: Mark = .ring
    @State var marks: [Guide] = []
    @State var stroke: Guide?
    @State var toolsAtTop = true
    // Each button shows the stroke it draws.
    let brushes: [(Mark,CGPoint,CGPoint,String)] = [
        (.ring, CGPoint(x: 2, y: 3), CGPoint(x: 16, y: 15), "圈选"),
        (.underline, CGPoint(x: 2, y: 4), CGPoint(x: 16, y: 11), "下划线"),
        (.box, CGPoint(x: 1.5, y: 3.5), CGPoint(x: 16.5, y: 14.5), "框选"),
        (.arrow, CGPoint(x: 3, y: 15), CGPoint(x: 15, y: 4), "箭头")]
    var body: some View {
        ZStack(alignment: toolsAtTop ? .top : .bottom) {
            Canvas { context, size in
                for g in marks + (stroke.map { [$0] } ?? []) {
                    let p = Stroke(start:g.from,end:g.to,mark:g.style).path(in: CGRect(origin:.zero,size:size))
                    context.stroke(p, with: .color(Stroke.halo), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    context.stroke(p, with: .color(Stroke.ink), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                }
            }
            .background(Color.black.opacity(0.01)).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged {
                stroke = Guide($0.startLocation, $0.location, tool, "")
            }.onEnded { _ in
                if let stroke { marks.append(stroke) }
                stroke = nil
            })
            HStack(spacing: 2) {
                ForEach(brushes, id: \.0) { brush in
                    Button { tool = brush.0 } label: {
                        Stroke(start: brush.1, end: brush.2, mark: brush.0)
                            .stroke(brush.0 == tool ? Stroke.ink : Color.primary,
                                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                            .frame(width: 18, height: 18)
                    }
                        .background(Color.primary.opacity(brush.0 == tool ? 0.1 : 0), in: Circle())
                        .accessibilityLabel(brush.3).help(brush.3)
                        .accessibilityAddTraits(brush.0 == tool ? .isSelected : [])
                }
                Divider().frame(height: 16).padding(.horizontal, 4)
                Button { _ = marks.popLast() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(marks.isEmpty).help("撤销").accessibilityLabel("撤销").keyboardShortcut("z")
                Button { toolsAtTop.toggle() } label: { Image(systemName: toolsAtTop ? "chevron.down" : "chevron.up") }
                    .help("切换工具栏位置").accessibilityLabel("切换工具栏位置")
                Button(action: done) { Image(systemName: "xmark") }.help("退出标注 · Esc").accessibilityLabel("退出标注")
            }
            .buttonStyle(TapStyle()).padding(7).modifier(Chrome(radius:22)).padding(14)
        }
    }
}
