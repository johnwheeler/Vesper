import SwiftUI
import Composition

typealias MusicControl = Composition.Control
struct ValueEntry: View {
    let value: Int
    let range: ClosedRange<Int>
    let name: String
    var label: String?
    var color: Color = .white
    var action: (Int) -> Void
    @State private var draft = 0
    @State private var editing = false
    var body: some View {
        Button {
            draft = value; editing = true
        } label: {
            Text(label ?? String(value)).mono(11.5, .semibold).foregroundStyle(color).lineLimit(1)
                .frame(minWidth: 25, alignment: .trailing).contentShape(Rectangle())
        }.popover(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 12) {
                Text(name).font(.headline)
                HStack {
                    TextField(name, value: $draft, format: .number).frame(width: 62).onSubmit { editing = false }
                    Stepper(name, value: $draft, in: range).labelsHidden()
                    Spacer()
                    Button("Done") { editing = false }.buttonStyle(.borderedProminent).keyboardShortcut(
                        .defaultAction)
                }
                Slider(
                    value: Binding(get: { Double(draft.clamped(range)) }, set: { draft = Int($0) }),
                    in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
            }.padding(17).frame(width: 217).onDisappear {
                if draft != value { action(draft.clamped(range)) }
            }
        }.help("Edit \(name.lowercased()) · \(value)")
    }
}
struct Parameter: View {
    let title: String
    var value: Int
    var range: ClosedRange<Int>
    let color: Color
    var pin: Bool = false
    var suffix = ""
    var set: (Int) -> Void
    @State private var drag: Int?
    @State private var over = false
    var body: some View {
        let current = drag ?? value
        HStack(spacing: 9) {
            HStack(spacing: 3) {
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                if pin { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(color) }
            }.frame(width: 77, alignment: .leading)
            GeometryReader { p in
                let frac = Double(current - range.lowerBound) / Double(max(1, range.upperBound - range.lowerBound))
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.13)).frame(height: 4)
                    Capsule().fill(color).frame(width: p.size.width * frac, height: 4)
                    Circle().fill(Color.white).frame(width: over ? 11 : 9, height: over ? 11 : 9)
                        .offset(x: (p.size.width - 10) * frac).shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                }.frame(height: p.size.height).contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { v in
                            let delta =
                                Double(range.upperBound - range.lowerBound) * v.location.x / max(1, p.size.width)
                            drag = (range.lowerBound + Int(delta.rounded())).clamped(range)
                        }.onEnded { _ in
                            if let drag, drag != value { set(drag) }
                            drag = nil
                        }
                    ).onHover { over = $0 }
            }.frame(height: 17)
            ValueEntry(
                value: current, range: range, name: title, label: "\(current)" + suffix, color: over ? color : .white,
                action: set
            )
            .frame(width: 40, alignment: .trailing)
        }.accessibilityElement(children: .combine)
            .accessibilityValue("\(value)").accessibilityAdjustableAction { direction in
                set((value + (direction == .increment ? 1 : -1)).clamped(range))
            }
    }
}
struct LaneControl: View {
    let w: Workbench
    let lane: Lane
    let control: MusicControl
    var name: String?
    var body: some View {
        let v = w.phrase[lane, w.bar].value(control, lane)
        Parameter(
            title: name ?? control.rawValue.capitalized, value: v, range: control.range, color: lane.track.color,
            suffix: [.velocity, .timing, .accent].contains(control) ? "" : "%"
        ) {
            w.adjust(control, $0, for: lane)
        }
    }
}
struct RangePicker: View {
    var w: Workbench
    var lane: Lane
    var body: some View {
        HStack(spacing: 12) {
            ForEach([MusicControl.low, .high], id: \.self) { control in
                let value = w.phrase[lane, w.bar].value(control, lane)
                VStack(alignment: .leading, spacing: 5) {
                    Micro(control == .low ? "Low" : "High")
                    ValueEntry(
                        value: value, range: control.range, name: control.rawValue.capitalized + " pitch",
                        label: "\(value.noteName) · \(value)", color: lane.track.color
                    ) { w.adjust(control, $0, for: lane) }
                }
            }
        }.padding(.horizontal, 12).padding(.vertical, 9).plate(10, .black.opacity(0.10), .line)
    }
}
struct LaneInspector: View {
    var w: Workbench
    var lane: Lane
    var body: some View {
        let color = lane.track.color
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Micro(w.dim == .expression ? "Expression" : lane.kind.rawValue, color)
                Spacer()
                if lane.isDrum {
                    Menu {
                        Button("Roll") { w.fill(lane, [13, 14, 15, 16]) }
                        Button("Pickup") { w.fill(lane, [13, 15, 16]) }
                        Button("Offbeat") { w.fill(lane, [15]) }
                        Button("Clear last beat") { w.fill(lane, []) }
                    } label: {
                        Chip("Fill 13–16", "chevron.down", compact: true)
                    }.menuFace()
                } else if let tie = w.display[lane, w.bar].tie {
                    Label("Held to bar \(tie.lastBar + 1)", systemImage: "link")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(lane.track.color)
                } else {
                    let count = w.display[lane, w.bar].hits.count
                    Text("\(count) " + (count == 1 ? "attack" : "attacks")).font(.system(size: 11)).foregroundStyle(
                        Color.mist)
                }
            }
            if w.dim == .expression {
                LaneControl(w: w, lane: lane, control: .velocity)
                LaneControl(w: w, lane: lane, control: .gate)
                LaneControl(w: w, lane: lane, control: .timing)
                LaneControl(w: w, lane: lane, control: .accent)
            } else if lane.kind == .lead {
                HStack(spacing: 15) {
                    Dial(w: w, lane: lane, control: .stability)
                    Dial(w: w, lane: lane, control: .leap)
                    Dial(w: w, lane: lane, control: .repetition, name: "Repeat")
                }.frame(maxWidth: .infinity)
            } else if lane.kind == .bass {
                LaneControl(w: w, lane: lane, control: .fifth, name: "Fifths")
                LaneControl(w: w, lane: lane, control: .gate)
                LaneControl(w: w, lane: lane, control: .velocity)
                let approach = w.phrase[lane, w.bar].value(.approach, lane) == 1
                Button {
                    w.adjust(.approach, approach ? 0 : 1, for: lane)
                } label: {
                    Chip(
                        "Approach next root", approach ? "checkmark.circle.fill" : "circle", color: color,
                        active: approach, compact: true)
                }
            } else {
                if lane.isDrum { LaneControl(w: w, lane: lane, control: .density) }
                LaneControl(w: w, lane: lane, control: .velocity)
                LaneControl(w: w, lane: lane, control: .gate)
                LaneControl(w: w, lane: lane, control: .accent)
                if lane.kind == .chords { LaneControl(w: w, lane: lane, control: .timing) }
            }
            if w.steps != nil {
                Button("Clear step selection") { w.steps = nil }.font(.caption).foregroundStyle(Color.mist)
            }
        }.frame(maxHeight: .infinity, alignment: .center)
    }
}

struct Dial: View {
    var w: Workbench
    var lane: Lane
    var control: MusicControl
    var name: String?
    @State private var drag: Int?
    var body: some View {
        let v = w.phrase[lane, w.bar].value(control, lane)
        let shown = drag ?? v
        VStack(spacing: 6) {
            ZStack {
                Circle().fill(
                    LinearGradient(
                        colors: [.white.opacity(0.09), .black.opacity(0.23)], startPoint: .top, endPoint: .bottom)
                )
                .padding(3)
                Circle().trim(from: 0, to: 0.75).stroke(
                    .white.opacity(0.14), style: StrokeStyle(lineWidth: 4, lineCap: .round)
                ).rotationEffect(.degrees(135))
                Circle().trim(from: 0, to: 0.75 * Double(shown) / 100).stroke(
                    lane.track.color, style: StrokeStyle(lineWidth: 4, lineCap: .round)
                ).rotationEffect(.degrees(135))
                Text("\(shown)").mono(13, .semibold)
            }.frame(width: 48, height: 48).contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged {
                        drag = (v + Int(($0.translation.width - $0.translation.height) * 0.8)).clamped(0...100)
                    }.onEnded { _ in
                        if let drag { w.adjust(control, drag, for: lane) }; drag = nil
                    })
            Text(name ?? control.rawValue.capitalized).font(.system(size: 11.5, weight: .medium)).foregroundStyle(
                Color.mist)
        }.frame(width: 70).accessibilityElement(children: .combine)
            .accessibilityAdjustableAction { w.adjust(control, v + ($0 == .increment ? 1 : -1), for: lane) }
    }
}
struct MusicalControls: View {
    var w: Workbench
    var lane: Lane
    var body: some View {
        let clip = w.phrase[lane, w.bar]
        HStack(spacing: 20) {
            if lane.kind == .bass {
                RangePicker(w: w, lane: lane)
                DividerLine(height: 36)
                let link = w.phrase[lane].rhythm ?? .none
                VStack(alignment: .leading, spacing: 6) {
                    Micro("Authored")
                    MaskDiagram(mask: clip.authored, color: lane.track.color)
                }
                Image(systemName: "arrow.right").foregroundStyle(Color.mist)
                VStack(alignment: .leading, spacing: 6) {
                    Micro(link == .none ? "Sounding" : link.rawValue, lane.track.color)
                    MaskDiagram(mask: w.display[lane, w.bar].mask, color: lane.track.color)
                }
            } else if lane.kind == .arp {
                let direction = Direction.allCases[clip.value(.direction, lane)]
                VStack(alignment: .leading, spacing: 7) {
                    Micro("Direction")
                    Segments(
                        items: Direction.allCases, value: direction, color: lane.track.color, name: { $0.rawValue }
                    ) { value in
                        w.adjust(.direction, Direction.allCases.firstIndex(of: value)!, for: lane)
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    Micro("Rate")
                    Segments(
                        items: [2, 1], value: clip.value(.rate, lane), color: lane.track.color,
                        name: { $0 == 2 ? "1/8" : "1/16" }
                    ) { w.adjust(.rate, $0, for: lane) }
                }
                VStack(alignment: .leading, spacing: 7) {
                    Micro("Octaves")
                    Segments(
                        items: [1, 2], value: clip.value(.octaves, lane), color: lane.track.color,
                        name: { String($0) }
                    ) { w.adjust(.octaves, $0, for: lane) }
                }
            } else if lane.kind == .notes {
                NoteKeyboard(w: w, lane: lane)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    Micro("Harmony in bar \(w.bar+1)")
                    Button {
                        w.select(nil, w.bar, extend: false)
                    } label: {
                        Chip(w.display.chords[w.bar].name, "pianokeys", color: lane.track.color, active: true)
                    }
                }
                ForEach(Array(w.display.chords[w.bar].voicing.enumerated()), id: \.offset) { i, n in
                    VStack(spacing: 6) {
                        Text(n.noteName).font(.system(size: 16, weight: .semibold)).foregroundStyle(lane.track.color)
                        Text("\(n)").mono(11).foregroundStyle(Color.mist)
                    }.frame(width: 47)
                }
                Spacer(minLength: 0)
                ForEach(Array(StartPattern.choices(.chords).prefix(3)), id: \.self) { pattern in
                    Button {
                        w.pattern(pattern)
                    } label: {
                        Chip(pattern.rawValue, color: lane.track.color, active: clip.pattern == pattern.steps(lane))
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
    }
}
struct MaskDiagram: View {
    var mask: Int
    var color: Color
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<16, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3).fill(mask.has(i) ? color : .white.opacity(0.095)).frame(
                    maxWidth: 13
                ).frame(height: 18)
            }
        }
    }
}

struct EventInspector: View {
    var w: Workbench
    var lane: Lane
    var step: Int
    @State private var pitchEditor = false
    var body: some View {
        if let hit = w.display[lane, w.bar][step] {
            let cell = w.phrase[lane, w.bar].cells[step] ?? Cell()
            let color = lane.track.color
            let n = hit.notes[0]
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Button {
                        pitchEditor = true
                    } label: {
                        Chip(
                            "\(n.noteName) · \(n)", cell.pitchPin == true ? "pin.fill" : "music.note", color: color,
                            active: true, compact: true)
                    }.popover(isPresented: $pitchEditor) { PitchInspector(w: w, lane: lane, hit: hit, cell: cell) }
                    IconButton("pianokeys", "Audition notes  N", tint: color, size: 23) { w.openKeys(lane) }
                    if let s = w.steps, s.count > 1 {
                        Menu {
                            ForEach(Array(w.project.bars), id: \.self) { b in
                                Button("Repeat to bar \(b+1)") {
                                    w.edit("Repeat fragment") { try $0.repeatFragment(w.scope, to: b) }
                                }.disabled(b == w.bar)
                            }
                        } label: {
                            Chip("Repeat", "arrow.right", compact: true)
                        }.menuFace().disabled(w.bars.count > 1)
                    } else if hit.clash || hit.conflict {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.orange)
                            .help(hit.conflict ? "Pinned kick collision" : "Pinned pitch outside the chord")
                    }
                    Spacer(minLength: 0)
                    if cell.pinned {
                        IconButton("pin.slash", "Unpin selected steps", tint: color, size: 22) { w.unpin() }
                    }
                    IconButton("xmark", "Clear step selection", size: 23) { w.steps = nil }
                }
                Parameter(
                    title: "Velocity", value: hit.expression.velocity, range: 1...127, color: color,
                    pin: cell.velocityPin == true
                ) { w.adjustEvent(.velocity, value: $0) }
                Parameter(
                    title: "Gate", value: hit.expression.gate, range: 5...100, color: color,
                    pin: cell.gatePin == true, suffix: "%"
                ) { w.adjustEvent(.gate, value: $0) }
                Parameter(
                    title: "Timing", value: hit.expression.offset, range: -60...60, color: color,
                    pin: cell.offsetPin == true
                ) { w.adjustEvent(.timing, value: $0) }
                if case .relative(let interval, let octave) = cell.pitch, cell.pitchPin == true {
                    Text("Root \(String(format:"%+d",interval)) · Octave \(String(format:"%+d",octave))").font(
                        .caption
                    ).foregroundStyle(color)
                }
            }
        }
    }
}
struct PitchInspector: View {
    var w: Workbench
    var lane: Lane
    var hit: Hit
    var cell: Cell
    @Environment(\.dismiss) private var dismiss
    @State var relative = false
    @State var notes: [Int] = []
    @State var interval = 0
    @State var octaves = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Pin pitch").font(.headline)
                Spacer()
                Button {
                    dismiss(); w.openKeys(lane)
                } label: {
                    Chip("Keys", "pianokeys", color: lane.track.color, compact: true)
                }
            }
            if notes.count == 1 && !lane.isDrum && lane.kind != .notes {
                Segments(
                    items: [false, true], value: relative, color: lane.track.color,
                    name: { $0 ? "Chord interval" : "Absolute" }
                ) { relative = $0 }
            }
            if relative {
                Stepper("Root \(String(format:"%+d",interval)) semitones", value: $interval, in: -48...48)
                Stepper("Octave offset  \(octaves)", value: $octaves, in: -5...5)
                let n = (w.display.chords[w.bar].root + interval + octaves * 12).clamped(0...127)
                Text("Result  \(n.noteName) · \(n)").mono(13).foregroundStyle(lane.track.color)
            } else {
                ForEach(notes.indices, id: \.self) { i in
                    HStack {
                        Stepper("Voice \(i+1)    \(notes[i].noteName) · \(notes[i])", value: $notes[i], in: 0...127)
                        if lane.allowsChords && notes.count > 1 {
                            IconButton("minus.circle", "Remove voice", size: 20) { notes.remove(at: i) }
                        }
                    }
                }
                if lane.allowsChords && notes.count < 8 {
                    Button("Add voice", systemImage: "plus") {
                        let prior = notes.last ?? 56
                        let next = (1...128).map { (prior + 3 + $0) % 128 }.first { !notes.contains($0) }
                        if let next { notes.append(next) }
                    }.buttonStyle(.bordered)
                }
            }
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.bordered)
                Spacer()
                Button("Pin") {
                    w.adjustEvent(
                        pitch: relative ? .relative(interval: interval, octaves: octaves) : .absolute(notes))
                    dismiss()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(
                    !relative && Set(notes).count != notes.count)
            }
        }.padding(20).frame(width: 274)
            .onAppear {
                notes = hit.notes
                interval = (hit.notes[0] - w.display.chords[w.bar].root).clamped(-48...48)
                if case .relative(let delta, let octave) = cell.pitch, cell.pitchPin == true {
                    relative = true; interval = delta; octaves = octave
                }
            }
    }
}
