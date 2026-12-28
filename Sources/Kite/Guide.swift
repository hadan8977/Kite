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
    let start, end: CGPoint
    let mark: Mark
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let box = CGRect(x: min(start.x,end.x), y: min(start.y,end.y), width: abs(end.x-start.x), height: abs(end.y-start.y))
        switch mark {
        case .ring: path.addEllipse(in: box)
        case .box: path.addRoundedRect(in: box, cornerSize: CGSize(width: 9, height: 9))
        case .underline:
            path.move(to: CGPoint(x: box.minX, y: box.maxY))
            path.addQuadCurve(to: CGPoint(x: box.maxX, y: box.maxY), control: CGPoint(x: box.midX, y: box.maxY-3))
        case .arrow:
            let angle = atan2(end.y-start.y, end.x-start.x)
            path.move(to: start); path.addLine(to: end)
            for a in [angle-0.5, angle+0.5] {
                path.move(to: end)
                path.addLine(to: CGPoint(x: end.x - 12*cos(a), y: end.y - 12*sin(a)))
            }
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
                Circle().stroke(.blue, lineWidth: 2).frame(width: 18,height:18)
                    .scaleEffect(landed && !reduced ? 2 : 1).opacity(landed && !reduced ? 0 : 1)
                    .position(p)
            } else {
                if guide.style == .point {
                    let flip = p.x + 33 > geo.size.width
                    let up = p.y + 33 > geo.size.height
                    Emblem(pointer: true).frame(width: 27,height:27)
                        .scaleEffect(x: flip ? -1 : 1, y: up ? -1 : 1)
                        .shadow(color: .black.opacity(0.24), radius: 2, y: 1)
                        .position(x:p.x+(flip ? -11 : 11), y:p.y+(up ? -11 : 11))
                        .offset(x: landed || reduced ? 0 : 18, y: landed || reduced ? 0 : 14)
                } else {
                    Stroke(start: p, end: guide.to, mark: guide.style).trim(from: 0, to: landed || reduced ? 1 : 0)
                        .stroke(.blue, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                        .shadow(color: .white, radius: 1)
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
    let brushes: [(Mark,String,String)] = [(.ring,"circle","圈选"),(.underline,"underline","下划线"),
                                        (.box,"rectangle","框选"),(.arrow,"arrow.up.right","箭头")]
    var body: some View {
        ZStack(alignment: toolsAtTop ? .top : .bottom) {
            Canvas { context, size in
                for g in marks + (stroke.map { [$0] } ?? []) {
                    let p = Stroke(start:g.from,end:g.to,mark:g.style).path(in: CGRect(origin:.zero,size:size))
                    context.stroke(p, with: .color(.white.opacity(0.65)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    context.stroke(p, with: .color(.blue), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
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
                    Button { tool = brush.0 } label: { Image(systemName: brush.1) }
                        .background(Color.blue.opacity(brush.0 == tool ? 0.16 : 0), in: Circle())
                        .accessibilityLabel(brush.2).help(brush.2)
                        .accessibilityAddTraits(brush.0 == tool ? .isSelected : [])
                }
                Divider().frame(height: 16)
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
