import SwiftUI
import AppKit
import Composition

struct WindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct GlassPanel: ViewModifier {
    let color: Color
    @Environment(\.accessibilityReduceTransparency) private var opaque
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        content
            .background {
                ZStack {
                    Color(rgb: 0x191B2B, opacity: opaque ? 1 : 0.54)
                    LinearGradient(
                        colors: [color.opacity(0.068), .clear, color.opacity(0.025)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                }.clipShape(shape)
            }
            .glassEffect(.clear, in: .rect(cornerRadius: 22))
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            color.opacity(0.35), .white.opacity(0.10), .white.opacity(0.06), .white.opacity(0.16),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1
                ).allowsHitTesting(false)
            }.shadow(color: .black.opacity(0.24), radius: 13, y: 5)
    }
}

struct PreviewDrawing: View {
    let result: Resolution
    let scope: Scope
    let dim: EditDimension
    let color: Color
    var body: some View {
        Canvas { context, size in
            let h = size.height, w = size.width
            func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ alpha: Double) {
                let r = CGRect(x: x, y: y, width: max(1, width), height: max(1, height))
                context.fill(
                    Path(roundedRect: r, cornerRadius: min(2.4, height * 0.4)), with: .color(color.opacity(alpha)))
            }
            if scope.isHarmony {
                if scope.bars.count == 1 {
                    let chord = result.chords[scope.bars.lowerBound]
                    let lowest = chord.voicing[0]
                    let pitches = chord.voicing
                    let unit = w / 24
                    let origin = lowest - 2
                    for i in 0..<24 {
                        let pitch = origin + i
                        let black = [1, 3, 6, 8, 10].contains(pitch.pc)
                        let active = pitches.contains(pitch)
                        let high = h * (active ? 0.95 : black ? 0.44 : 0.64)
                        rect(Double(i) * unit, h - high, unit - 1.1, high, active ? 0.95 : black ? 0.12 : 0.24)
                    }
                } else {
                    let chords = scope.bars.map { result.chords[$0] }
                    let notes = chords.flatMap(\.voicing)
                    let minPitch = notes.min() ?? 40, maxPitch = notes.max() ?? 80
                    for (index, chord) in chords.enumerated() {
                        let width = w / Double(chords.count)
                        for note in chord.voicing {
                            let norm = Double(note - minPitch) / Double(max(1, maxPitch - minPitch))
                            rect(Double(index) * width, (h - 2.2) * (1 - norm), width - 2, 2.2, 0.85)
                        }
                    }
                }
            } else {
                let matches = result.events.filter {
                    scope.bars.contains($0.bar) && scope.lanes.contains($0.address.lane)
                }
                let minPitch = matches.map(\.note).min() ?? 0
                let maxPitch = matches.map(\.note).max() ?? 127
                let width = w / Double(scope.bars.count * 16)
                for e in matches {
                    let x = Double((scope.bars.firstIndex(of: e.bar) ?? 0) * 16 + e.step) * width
                    if dim == .expression {
                        let amount = Double(e.velocity) / 127
                        rect(x, h * (1 - amount), width * 0.74, h * amount, 0.82)
                    } else {
                        let pos = maxPitch == minPitch ? 0.5 : Double(e.note - minPitch) / Double(maxPitch - minPitch)
                        rect(x, (h - 3) * (1 - pos), width * max(0.7, Double(e.duration) / 240) - 0.75, 3, 0.90)
                    }
                }
            }
        }.frame(minHeight: 16, maxHeight: 34)
    }
}

struct SeedTrack: View {
    let w: Workbench
    let track: Track
    var body: some View {
        HStack(spacing: 7) {
            ForEach(Array(StartPattern.choices(track).prefix(3)), id: \.self) { pattern in
                Button {
                    w.select(track.lane, all: true)
                    w.pattern(pattern)
                } label: {
                    Chip(pattern.rawValue, "plus", color: track.color, active: true, compact: true)
                }.help("Start \(track.role.rawValue.lowercased()) with \(pattern.rawValue)")
            }
        }
        .padding(5).background(Color.ink.opacity(0.94), in: RoundedRectangle(cornerRadius: 10))
    }
}
