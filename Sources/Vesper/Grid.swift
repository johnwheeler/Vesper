import SwiftUI
import Composition

struct PatternBoard: View {
    var w: Workbench
    let lane: Lane
    var body: some View {
        HStack(spacing: 16) {
            VStack(spacing: 5) {
                HStack(spacing: 0) {
                    if lane.isDrum {
                        Button {
                            w.drumGroup.toggle(); w.steps = nil
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: w.drumGroup ? "checkmark.square.fill" : "square")
                                Micro("All lanes", w.drumGroup ? lane.track.color : .mist)
                            }.font(.system(size: 10)).foregroundStyle(Color.mist).frame(
                                width: 143, alignment: .leading)
                        }
                    }
                    ForEach(0..<16, id: \.self) { i in
                        Button {
                            w.inspect(lane, i, extend: NSEvent.modifierFlags.contains(.shift))
                        } label: {
                            Text("\(i+1)").mono(10.5, i % 4 == 0 ? .bold : .medium)
                                .foregroundStyle(
                                    w.steps?.contains(i) == true ? lane.track.color : i % 4 == 0 ? .white : .mist
                                )
                                .frame(maxWidth: .infinity).frame(height: 17).contentShape(Rectangle())
                        }.help("Inspect step \(i+1) · ⌘-click to add or remove · ⇧-click for a range")
                    }
                }
                if lane.isDrum {
                    ForEach(lane.track.lanes, id: \.self) { row in
                        HStack(spacing: 0) {
                            DrumLabel(w: w, lane: row).frame(width: 143)
                            Steps(w: w, lane: row)
                        }
                    }
                } else {
                    Steps(w: w, lane: lane).frame(minHeight: 35, maxHeight: 50)
                    Group {
                        if w.dim == .expression {
                            ExpressionGraph(w: w, lane: lane)
                        } else if lane.kind == .lead {
                            LeadCurve(w: w, lane: lane)
                        } else {
                            MusicalControls(w: w, lane: lane)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Rectangle().fill(Color.line).frame(width: 1).padding(.vertical, 2)
            Group {
                if let step = w.steps?.first(where: { w.display[lane, w.bar][$0] != nil }) {
                    EventInspector(w: w, lane: lane, step: step)
                } else {
                    LaneInspector(w: w, lane: lane)
                }
            }.frame(width: 265)
        }
    }
}
struct DrumLabel: View {
    var w: Workbench
    let lane: Lane
    var body: some View {
        let active = w.lane == lane && !w.drumGroup
        let muted = w.phrase[lane].muted == true
        HStack(spacing: 6) {
            Button {
                w.lane = lane; w.steps = nil; w.drumGroup = false
            } label: {
                HStack(spacing: 7) {
                    Circle().fill(active ? lane.track.color : .white.opacity(0.24)).frame(width: 6, height: 6)
                    Text(lane.kind.rawValue).font(.system(size: 12, weight: active ? .semibold : .medium))
                        .foregroundStyle(
                            active ? .white : .mist)
                }.frame(width: 82, alignment: .leading).contentShape(Rectangle())
            }.draggable("lane:" + lane.key)
            Button {
                w.lane = lane; w.drumGroup = false; w.steps = nil
                w.openKeys(lane, mapping: true)
            } label: {
                Text("\(w.project[strip:lane.track].mapping[lane.index])").mono(10, .semibold)
                    .foregroundStyle(lane.track.color).frame(width: 27, height: 17)
                    .plate(5, lane.track.color.opacity(0.09), lane.track.color.opacity(0.2))
            }.help("Audition and map " + lane.kind.rawValue + "  N")
            Button {
                w.transform(lane, half: false)
            } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.1")
                    .font(.system(size: 11)).foregroundStyle(muted ? lane.track.color : Color.quiet).frame(
                        width: 18, height: 18)
            }.help("Mute \(lane.kind.rawValue) only in \(w.id)")
        }.padding(.trailing, 6)
    }
}
struct Steps: View {
    var w: Workbench
    let lane: Lane
    @State private var anchor: Int?
    @State private var cursor: Int?
    @State private var painting = false
    @State private var selecting = false
    var body: some View {
        let result = w.display[lane, w.bar]
        let source = w.phrase[lane, w.bar]
        let selection = lane == w.lane ? w.steps : nil
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(0..<16, id: \.self) { i in
                    let touched = anchor.map { min($0, cursor ?? $0) <= i && i <= max($0, cursor ?? $0) } ?? false
                    let cell = source.cells[i] ?? Cell()
                    let hit = result[i]
                    let lit = touched && !selecting ? painting : hit != nil
                    StepTile(
                        lane: lane, hit: hit, lit: lit, active: selection?.contains(i) == true || touched,
                        pinned: cell.pinned, locked: source.rhythmLocked, strong: i % 4 == 0, bar: w.bar
                    )
                    .opacity(result.tie.map { $0.bar < w.bar || $0.step < i ? 0.24 : 1 } ?? 1)
                    .overlay(alignment: .bottom) {
                        if let tie = result.tie, tie.bar < w.bar || tie.step <= i {
                            Capsule().fill(lane.track.color).frame(height: 2).padding(.bottom, 3)
                                .help("Sustaining step \(tie.step + 1) through bar \(tie.lastBar + 1)")
                        }
                    }
                    .padding(.horizontal, 2).padding(.leading, i % 4 == 0 ? 3 : 0).padding(
                        .trailing, i % 4 == 3 ? 3 : 0)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    let i = Int(drag.location.x * 16 / geo.size.width).clamped(0...15)
                    if anchor == nil {
                        anchor = i; painting = result[i] == nil
                        selecting = w.inspecting || !NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty
                    }
                    cursor = i
                }.onEnded { drag in
                    defer { anchor = nil; cursor = nil }
                    guard let a = anchor, let i = cursor else { return }
                    let range = min(a, i)...max(a, i)
                    if selecting || (drag.translation.height.magnitude > 8 && a == i) {
                        if a != i {
                            let prior = w.lane == lane ? w.steps : nil
                            let positions =
                                NSEvent.modifierFlags.contains(.command)
                                ? Array(prior ?? Positions(a)) + Array(range) : Array(range)
                            w.lane = lane; w.steps = Positions(positions); w.stepAnchor = a; w.drumGroup = false
                        } else {
                            w.inspect(lane, i, extend: NSEvent.modifierFlags.contains(.shift))
                        }
                    } else {
                        w.paint(lane, steps: range, on: painting)
                    }
                }
            )
            .contextMenu {
                if w.lane == lane && w.steps != nil {
                    Button("Fill selected steps") { w.paintSelection(true) }
                    Button("Erase selected steps") { w.paintSelection(false) }
                    Button("Unpin selected steps") { w.unpin() }
                    Divider()
                }
                Button("Inspect this lane") {
                    w.lane = lane; w.steps = nil; w.drumGroup = false
                }
                Button("Toggle rhythm lock") {
                    w.lane = lane; w.steps = nil; w.toggleLock(.rhythm)
                }
                Button("Reset") {
                    w.lane = lane; w.steps = nil; w.resetSelection()
                }
            }
        }
    }
}
struct StepTile: View {
    var lane: Lane
    var hit: Hit?
    var lit: Bool
    var active: Bool
    var pinned: Bool
    var locked: Bool
    var strong: Bool
    var bar: Int
    var body: some View {
        let color = lane.track.color
        let note = hit?.notes.first
        let conflict = hit?.conflict == true || hit?.clash == true
        let bright = 0.47 + Double(hit?.expression.velocity ?? 96) / 230
        ZStack {
            if lit {
                RoundedRectangle(cornerRadius: 6).fill(color.gradient).opacity(bright)
                if !lane.isDrum, let note {
                    VStack(spacing: 2) {
                        Text(note.noteName).mono(12, .bold)
                        if lane.allowsChords, let count = hit?.notes.count {
                            Text("\(count) notes").font(.system(size: 9.5, weight: .medium))
                        }
                    }.foregroundStyle(Color.ink)
                }
            } else {
                RoundedRectangle(cornerRadius: 6).fill(.white.opacity(strong ? 0.105 : 0.05))
            }
            RoundedRectangle(cornerRadius: 6).strokeBorder(
                active ? Color.white : .white.opacity(lit ? 0.10 : 0.016), lineWidth: active ? 1.7 : 1)
            if pinned || locked || conflict {
                Image(systemName: conflict ? "exclamationmark.triangle.fill" : pinned ? "pin.fill" : "lock.fill")
                    .font(.system(size: 8, weight: .semibold)).foregroundStyle(
                        conflict ? .orange : lit ? Color.ink.opacity(0.76) : Color.mist
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(4)
            }
        }
        .help(
            conflict
                ? (hit?.conflict == true ? "Locked collision with kick" : "Pinned pitch outside this chord")
                : (note.map { "\($0.noteName) · MIDI \($0) · Click the step number to inspect" }
                    ?? "Click or drag to add an onset"))
    }
}

struct LeadCurve: View {
    var w: Workbench
    let lane: Lane
    @State private var dragging: Int?
    @State private var local: [Int]?
    var points: [Int] { local ?? w.phrase[lane, w.bar].curve?.points ?? Contour.arch.points }
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Micro("Contour", Track.lead.color)
                Menu {
                    ForEach(Contour.allCases, id: \.self) { curve in
                        Button(curve.rawValue) { w.setCurve(curve.points) }
                    }
                } label: {
                    Chip(
                        Contour.allCases.first { $0.points == points }?.rawValue ?? "Custom", "chevron.down",
                        compact: true)
                }.menuFace()
            }
            GeometryReader { proxy in
                let size = proxy.size
                let width = max(1, size.width - 18)
                let height = max(1, size.height - 16)
                let color = lane.track.color
                Canvas { c, size in
                    for i in 0...4 {
                        let x = 9 + width * Double(i) / 4
                        c.fill(
                            Path(CGRect(x: x, y: 6, width: 0.8, height: height + 4)),
                            with: .color(.white.opacity(0.12)))
                    }
                    let nodes = points.enumerated().map {
                        CGPoint(x: 9 + width * Double($0.offset) / 4, y: 8 + height * (1 - Double($0.element) / 100))
                    }
                    var line = Path(); line.addLines(nodes)
                    var fill = line
                    fill.addLine(to: CGPoint(x: size.width - 9, y: size.height))
                    fill.addLine(to: CGPoint(x: 9, y: size.height)); fill.closeSubpath()
                    c.fill(
                        fill,
                        with: .linearGradient(
                            Gradient(colors: [color.opacity(0.25), .clear]), startPoint: .zero,
                            endPoint: CGPoint(x: 0, y: size.height)))
                    c.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                    for point in nodes {
                        let dot = Path(ellipseIn: CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9))
                        c.fill(dot, with: .color(Color.ink)); c.stroke(dot, with: .color(color), lineWidth: 2)
                    }
                }.contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { drag in
                            let index =
                                dragging ?? Int(((drag.startLocation.x - 9) * 4 / width).rounded()).clamped(0...4)
                            dragging = index
                            var p = points
                            p[index] = Int(((1 - (drag.location.y - 8) / height) * 100).rounded()).clamped(0...100)
                            local = p
                            w.liveCurve(p)
                        }.onEnded { _ in
                            if let p = local { w.endCurve(p) }
                            dragging = nil; local = nil
                        })
            }.frame(maxHeight: 91).plate(10, .black.opacity(0.13), .line)
            RangePicker(w: w, lane: lane)
        }
    }
}
struct ExpressionGraph: View {
    var w: Workbench
    var lane: Lane
    @State private var changing: Int?
    @State private var velocity = 96
    var body: some View {
        let result = w.display[lane, w.bar]
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<16, id: \.self) { i in
                    let hit = result[i]
                    let v = changing == i ? velocity : hit?.expression.velocity ?? 0
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 5).fill(.black.opacity(0.09))
                        RoundedRectangle(cornerRadius: 5).fill(lane.track.color.opacity(0.5))
                            .frame(height: geo.size.height * Double(v) / 127)
                        if let hit {
                            Text("\(v)").mono(11).padding(.bottom, 5).help("Velocity \(hit.expression.velocity)")
                        }
                    }.padding(.horizontal, 3)
                }
            }.contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { drag in
                        let i = Int(drag.startLocation.x * 16 / geo.size.width).clamped(0...15)
                        guard result[i] != nil else { return }
                        changing = i
                        velocity = Int(127 * (1 - drag.location.y / geo.size.height)).clamped(1...127)
                    }.onEnded { _ in
                        if let i = changing { w.inspect(lane, i); w.adjustEvent(.velocity, value: velocity) }
                        changing = nil
                    })
        }.padding(.vertical, 4)
    }
}
