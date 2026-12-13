import SwiftUI
import StudioHost
import Composition

struct NoteKeyboard: View {
    var w: Workbench
    let lane: Lane
    @State private var base = 48
    @State private var stack = false
    private let white = [0, 2, 4, 5, 7, 9, 11, 12, 14, 16, 17, 19, 21, 23]
    private let black = [1, 3, 6, 8, 10, 13, 15, 18, 20, 22]
    private var notes: [Int] {
        guard let step = w.step else { return [] }
        return w.display[lane, w.bar][step]?.notes ?? []
    }
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    IconButton("chevron.left", "Down one octave", size: 19) { base -= 12 }.disabled(base == 0)
                    Text((base.noteName) + " – " + min(127, base + 23).noteName).mono(11.5).frame(width: 78)
                    IconButton("chevron.right", "Up one octave", size: 19) { base += 12 }.disabled(base >= 108)
                }
                Segments(
                    items: [false, true], value: stack, color: lane.track.color, name: { $0 ? "Chord" : "Note" }
                ) { stack = $0 }
            }
            GeometryReader { geo in
                let width = geo.size.width / CGFloat(white.count)
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        ForEach(white, id: \.self) { pc in
                            key(base + pc, dark: false).frame(width: width)
                        }
                    }
                    ForEach(black, id: \.self) { pc in
                        let index = white.filter { $0 < pc }.count
                        key(base + pc, dark: true).frame(width: width * 0.62, height: geo.size.height * 0.60)
                            .offset(x: Double(index) * width - width * 0.31)
                    }
                }
            }.frame(minHeight: 46, maxHeight: 90)
        }.padding(.horizontal, 6)
            .onAppear { if notes.count > 1 { stack = true } }
            .onChange(of: w.steps) { _, _ in
                if notes.count > 1 { stack = true }
                if let n = notes.first, !(base...base + 23).contains(n) { base = min(108, 12 * (n / 12)) }
            }
    }
    func key(_ note: Int, dark: Bool) -> some View {
        let selected = notes.contains(note)
        let tint = selected ? lane.track.color : (dark ? Color(rgb: 0x202334) : Color(rgb: 0xC4C7D6))
        return Button {
            w.enterNote(note, on: lane, stack: stack)
        } label: {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 5).fill(tint.gradient)
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.black.opacity(dark ? 0.5 : 0.17)) }
                if note.pc == 0 || selected {
                    Text(note.noteName).mono(10, .semibold).foregroundStyle(Color.ink).padding(.bottom, 5)
                }
            }.padding(.horizontal, 1).shadow(color: .black.opacity(0.28), radius: 2, y: 2)
                .opacity(note > 127 ? 0.17 : 1)
        }.disabled(note > 127).help(
            note > 127 ? "Outside MIDI range" : "\(note.noteName) · \(note) · Assign to selected steps")
    }
}

extension Workbench {
    func enterNote(_ note: Int, on lane: Lane, stack: Bool) {
        guard lane.kind == .notes, (0...127).contains(note) else { return }
        let targets = steps ?? Positions((0..<16).first { resolved[lane, bar][$0] == nil } ?? 0)
        let selected = Scope(id, bars, lanes: [lane], steps: targets)
        edit(stack ? "Edit chord" : "Enter note") { p in try p.enterNote(note, in: selected, stack: stack) }
        steps = targets
        if !playing, audio.online {
            let plan = Timeline.audition(lane: lane, notes: resolved[lane, bar][targets.lowerBound]?.notes ?? [note])
            audio.submit(Prepared(plan, tempo: project.tempo, loop: false), request: latest, at: 0, quantize: false)
        }
    }
}
