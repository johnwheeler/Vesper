import SwiftUI
import Composition

/// A read-only picture of the voiced chord. It also works with a muted Chords track.
struct VoicingMap: View {
    let chord: Chord
    var body: some View {
        let notes = chord.voicing
        let lowest = notes[0]
        let root = notes.first { $0.pc == chord.root.pc } ?? chord.root
        VStack(spacing: 11) {
            HStack(spacing: 14) {
                Text(chord.name).font(.system(size: 21, weight: .semibold, design: .rounded))
                DividerLine(height: 16)
                noteLabel("Root", chord.root, .sea)
                noteLabel("Lowest", lowest, .accent)
                Spacer()
                if chord.auto {
                    Label("Auto", systemImage: "wand.and.rays").font(.caption).foregroundStyle(Color.accent)
                }
                Micro("\(notes.count) voices")
            }
            Canvas { c, size in
                let first = max(0, min(84, ((lowest - 5) / 12) * 12))
                let limit = min(128, max(first + 36, ((notes.last! + 14) / 12) * 12))
                let natural = [0, 2, 4, 5, 7, 9, 11]
                let white = (first..<limit).filter { natural.contains($0.pc) }
                let stride = size.width / CGFloat(white.count)
                func key(_ note: Int, _ x: CGFloat, sharp: Bool) {
                    let h = size.height * (sharp ? 0.59 : 1)
                    let w = sharp ? stride * 0.66 : stride - 2
                    let rect = CGRect(x: x - w / 2, y: 0, width: w, height: h)
                    let shape = Path(roundedRect: rect, cornerRadius: sharp ? 4 : 5)
                    let active = notes.contains(note)
                    let tint: Color = root == note ? .sea : .accent
                    let base = sharp ? Color(rgb: 0x0D0F1E) : Color(rgb: 0x39384E)
                    let palette = active ? [tint.opacity(0.82), tint] : [base, base.opacity(0.93)]
                    c.fill(
                        shape,
                        with: .linearGradient(
                            Gradient(colors: palette), startPoint: CGPoint(x: x, y: 0), endPoint: CGPoint(x: x, y: h))
                    )
                    c.stroke(
                        shape, with: .color(sharp ? .black.opacity(0.62) : .white.opacity(active ? 0.32 : 0.10)),
                        lineWidth: 1)
                    if active || note.pc == 0 {
                        let font = min(active ? 11.0 : 10.0, w / (note.noteName.count == 3 ? 2.3 : 1.65))
                        let caption = Text(note.noteName).font(
                            .system(size: font, weight: .semibold, design: .monospaced)
                        )
                        .foregroundStyle(active ? Color.ink : Color.mist)
                        c.draw(caption, at: CGPoint(x: x, y: h - 13))
                    }
                }
                for (index, note) in white.enumerated() { key(note, (CGFloat(index) + 0.5) * stride, sharp: false) }
                for (index, note) in white.enumerated().dropFirst() where white[index - 1] + 2 == note {
                    key(note - 1, CGFloat(index) * stride, sharp: true)
                }
            }
            .padding(5).plate(10, .black.opacity(0.26), .line)
            .accessibilityLabel("Voicing, " + notes.map(\.noteName).joined(separator: ", "))
        }.frame(maxWidth: .infinity, maxHeight: 175)
    }
    private func noteLabel(_ title: String, _ note: Int, _ color: Color) -> some View {
        HStack(spacing: 7) {
            Micro(title)
            Text("\(note.noteName) · \(note)").mono(12).foregroundStyle(color)
        }
    }
}
