import SwiftUI
import StudioHost
import Composition

struct AuditionKeyboard: View {
    let w: Workbench
    @Bindable var k: KeyboardSession
    @State private var browser = false
    var track: Track { k.lane.track }
    var tint: Color { track.color }
    var strip: Strip { w.project[strip: track] }
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 11) {
                Image(systemName: "pianokeys").font(.system(size: 23, weight: .medium))
                    .frame(width: 46, height: 46).foregroundStyle(tint).plate(
                        12, tint.opacity(0.11), tint.opacity(0.25))
                VStack(alignment: .leading, spacing: 3) {
                    Micro("Audition notes", tint)
                    Text(strip.name).font(.system(size: 21, weight: .semibold)).lineLimit(1)
                }
                Spacer()
                if w.loading { ProgressView().controlSize(.small) }
                Button {
                    browser = true
                } label: {
                    Chip(
                        strip.instrument.components(separatedBy: ": ").last ?? strip.instrument,
                        "chevron.down", color: tint, active: strip.sound == nil
                    )
                    .lineLimit(1).frame(maxWidth: 252, alignment: .trailing)
                }.disabled(w.loading)
                    .popover(isPresented: $browser) { Instrument(w: w, track: track) }
                if w.rack.available(track) {
                    IconButton("slider.horizontal.3", "Open instrument editor", tint: tint, size: 26) {
                        Task { await w.rack.openEditor(track, title: w.name(track)) }
                    }
                }
                IconButton("xmark", "Close keyboard  Esc", size: 25) { w.closeKeys() }
            }
            Divider()
            HStack(spacing: 12) {
                Button {
                    w.previewKey(k.note)
                } label: {
                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(tint)
                        .frame(width: 33, height: 33).plate(10, tint.opacity(0.12), tint.opacity(0.21))
                }.help("Hear this note again")
                Text(k.note.noteName).font(.system(size: 23, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 66, alignment: .leading)
                HStack(spacing: 6) {
                    Micro("MIDI")
                    ValueEntry(value: k.note, range: 0...127, name: "MIDI note", color: .white) { w.previewKey($0) }
                    Stepper("MIDI note", value: Binding(get: { k.note }, set: { w.previewKey($0) }), in: 0...127)
                        .labelsHidden().controlSize(.small)
                }.padding(.horizontal, 10).frame(height: 32).plate(9)
                Spacer()
                ControlRail(label: "Velocity", value: k.velocity, range: 1...127, suffix: "", color: tint, width: 47)
                {
                    k.velocity = $0
                } end: {
                }.frame(width: 192)
                DividerLine(height: 25)
                HStack(spacing: 5) {
                    IconButton("chevron.left", "Lower octave  Z", size: 24) { k.octave(-1) }.disabled(k.first == 0)
                    Text("\(k.first.noteName) – \(min(127, k.first + 35).noteName)").mono(11.5, .semibold).frame(
                        width: 78)
                    IconButton("chevron.right", "Higher octave  X", size: 24) { k.octave(1) }.disabled(k.first == 96)
                }.padding(.horizontal, 4).frame(height: 33).plate(10)
            }
            PianoSurface(w: w, k: k).frame(height: 146)
            HStack(spacing: 8) {
                if let warning = k.warning {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(warning).foregroundStyle(Color.orange)
                } else if !w.rack.available(track) {
                    Image(systemName: "music.note").foregroundStyle(tint)
                    Text("Add an instrument to hear the keys. You can still assign MIDI notes.").foregroundStyle(
                        Color.mist)
                } else {
                    Image(systemName: "keyboard").foregroundStyle(tint)
                    Text("Click or drag across keys. Play with A–K, change octaves with Z / X.").foregroundStyle(
                        Color.mist)
                    Spacer()
                    Text("←   →   Semitone").mono(11).foregroundStyle(Color.mist)
                }
            }.font(.system(size: 12.5, weight: .medium)).frame(minHeight: 18)
            Divider()
            HStack(spacing: 12) {
                Micro("Apply to")
                Segments(
                    items: destinations, value: k.destination, color: tint,
                    name: { option in
                        switch option {
                        case .steps:
                            k.scope.steps?.count == 1
                                ? "Step \((k.scope.steps?.lowerBound ?? 0)+1)" : "Selected steps"
                        case .hits: "Bar hits"
                        case .drum: "Drum lane"
                        }
                    }
                ) { dest in
                    k.warning = nil
                    k.destination = dest
                }
                if k.drumMode {
                    Menu {
                        ForEach(Role.drums.kinds, id: \.self) { item in
                            Button(item.rawValue) { k.chooseDrum(item, project: w.project) }
                        }
                    } label: {
                        Chip(k.lastDrum.rawValue, "chevron.down", color: tint, active: true)
                    }.menuFace()
                }
                Spacer(minLength: 3)
                Button {
                    w.closeKeys()
                } label: {
                    Chip("Cancel")
                }
                Button {
                    w.applyKeys()
                } label: {
                    Text("Apply").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ink)
                        .padding(.horizontal, 22).frame(height: 34).background(tint.gradient, in: Capsule())
                }.disabled(w.blocked)
            }
            Text(summary).font(.system(size: 12)).foregroundStyle(Color.mist).lineLimit(2).fixedSize(
                horizontal: false, vertical: true)
        }.padding(24).frame(width: 824)
            .modifier(GlassPanel(color: tint))
            .onChange(of: strip.sound?.id) { _, _ in k.warning = nil }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { n in
                if let window = n.object as? NSWindow, window === w.window { w.releaseKey(true) }
            }
            .onDisappear { w.releaseKey(true) }
    }
    var destinations: [NoteDestination] {
        var choices: [NoteDestination] = []
        if k.scope.steps != nil { choices.append(.steps) }
        if k.hasHits { choices.append(.hits) }
        return choices + [.drum(k.lastDrum)]
    }
    var summary: String {
        let bars = (k.scope.bars.count == 1 ? "bar " : "bars ") + k.scope.bars.label
        switch k.destination {
        case .steps:
            return
                "Apply writes \(k.note.noteName) to the selected steps in \(bars) of \(k.scope.id). Each selected step will play one note."
        case .hits:
            return "Apply sets every hit in \(bars) of \(k.scope.id) to \(k.note.noteName). Rests stay in place."
        case .drum(let kind):
            if k.lane.isDrum {
                return
                    "Apply maps \(kind.rawValue) to MIDI \(k.note) in all sections. Individually pinned notes keep their pitch."
            }
            return
                "Apply turns this track into Drums and moves its rhythm to \(kind.rawValue) in every section. The instrument stays the same."
        }
    }
}

private struct PianoSurface: View {
    let w: Workbench
    let k: KeyboardSession
    @State private var dragging: Int?
    @State private var hover: Int?
    private let naturals = [0, 2, 4, 5, 7, 9, 11]
    private let sharps = [1, 3, 6, 8, 10]
    private let boundaries = [1, 2, 4, 5, 6]
    var body: some View {
        GeometryReader { g in
            let width = g.size.width / 21
            let height = g.size.height
            ZStack(alignment: .topLeading) {
                ForEach(0..<21, id: \.self) { i in
                    key(k.first + i / 7 * 12 + naturals[i % 7], black: false)
                        .frame(width: width, height: height).offset(x: CGFloat(i) * width)
                }
                ForEach(0..<15, id: \.self) { i in
                    let x = Double(i / 5 * 7 + boundaries[i % 5]) - 0.31
                    key(k.first + i / 5 * 12 + sharps[i % 5], black: true)
                        .frame(width: width * 0.62, height: height * 0.61).offset(x: x * width)
                }
            }.frame(width: g.size.width, height: height, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { v in
                        let note = noteAt(v.location, size: g.size)
                        if note != dragging {
                            dragging = note
                            if let note { w.previewKey(note, hold: true) } else { w.releaseKey() }
                        }
                    }.onEnded { _ in
                        dragging = nil; w.releaseKey()
                    }
                )
                .onContinuousHover { phase in
                    if case .active(let position) = phase {
                        hover = noteAt(position, size: g.size)
                    } else {
                        hover = nil
                    }
                }
        }.padding(7).plate(14, .black.opacity(0.36), Color.line)
    }
    func noteAt(_ point: CGPoint, size: CGSize) -> Int? {
        guard size.width > 0, CGRect(origin: .zero, size: size).contains(point) else { return nil }
        let x = point.x * 21 / size.width
        let oct = Int(x) / 7
        let local = x - Double(oct * 7)
        var pitch = naturals[min(6, Int(local))]
        if point.y < size.height * 0.61, let i = boundaries.firstIndex(where: { abs(local - CGFloat($0)) < 0.31 }) {
            pitch = sharps[i]
        }
        let value = k.first + oct * 12 + pitch
        return (0...127).contains(value) ? value : nil
    }
    func key(_ value: Int, black: Bool) -> some View {
        let valid = value < 128
        let isSelected = k.note == value
        let down = k.pressed == value
        let tint = k.lane.track.color
        let regular = black ? Color(rgb: 0x202233) : Color(rgb: 0xE0E1EE)
        let fill = (isSelected || down) ? tint : regular
        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: black ? 4 : 5)
                .fill(fill.gradient)
                .overlay(
                    RoundedRectangle(cornerRadius: 5).strokeBorder(
                        hover == value ? tint : .black.opacity(0.2), lineWidth: hover == value ? 2 : 1)
                )
                .shadow(color: .black.opacity(black ? 0.52 : 0.22), radius: black ? 2.5 : 1, y: black ? 3 : 1)
            if valid {
                VStack(spacing: 4) {
                    if value % 12 == 0 || isSelected || hover == value {
                        Text(value.noteName).mono(black ? 9 : 10, .bold).minimumScaleFactor(0.7)
                    }
                    if let label = KeyboardSession.hotkeys[safeIndex: value - k.first] {
                        Text(label.uppercased()).mono(10, .semibold).opacity(isSelected ? 1 : 0.63)
                    }
                }.foregroundStyle(black && !isSelected ? Color.white : Color.ink).padding(.bottom, 8)
            }
        }.padding(.horizontal, 0.7).padding(.top, down ? 4 : 0)
            .opacity(!valid ? 0.15 : (down ? 0.78 : 1))
            .accessibilityElement(children: .ignore).accessibilityLabel(
                valid ? "\(value.noteName), MIDI \(value)" : ""
            )
            .accessibilityAddTraits(.isButton).accessibilityHidden(!valid).accessibilityAction { w.previewKey(value) }
    }
}

private extension Array {
    subscript(safeIndex index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
