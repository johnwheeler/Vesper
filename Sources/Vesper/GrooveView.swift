import SwiftUI
import Composition

struct GrooveView: View {
    var w: Workbench
    let t: Track
    var color: Color { t.color }
    var feel: Feel { w.project[strip: t].feel }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 13) {
                TrackSymbol(track: t).frame(width: 41, height: 41).foregroundStyle(color)
                    .plate(12, color.opacity(0.12), color.opacity(0.26))
                VStack(alignment: .leading, spacing: 4) {
                    Micro(w.name(t), color)
                    Text("Groove & humanize").font(.system(size: 21, weight: .semibold))
                }
                Spacer()
                Button {
                    w.setFeel(t) { $0.bypass.toggle() }
                } label: {
                    Chip(feel.bypass ? "Bypassed" : "On", "power", color: color, active: !feel.bypass)
                }.help("Compare against the global clock and original expression")
                Button {
                    w.toggle()
                } label: {
                    Chip(
                        w.playing ? "Stop" : "Play", w.playing ? "stop.fill" : "play.fill", color: .sea,
                        active: w.playing)
                }
                IconButton("xmark", "Close  Esc", size: 26) { w.grooveTrack = nil }
            }
            GroovePlot(w: w, t: t, feel: feel).frame(height: 106)
            HStack(spacing: 15) {
                Micro("Swing")
                Segments(items: SwingGrid.allCases, value: feel.grid, color: color, name: { $0.rawValue }) { next in
                    w.setFeel(t) { $0.grid = next }
                }
                if feel.grid == .global {
                    Spacer()
                    Text("Follows project swing").font(.system(size: 12)).foregroundStyle(Color.mist)
                    Text("\(Int(w.project.swing.rounded()))%").mono(13).foregroundStyle(color)
                } else {
                    ControlRail(
                        label: "Amount", value: Int(feel.swing.rounded()), range: 50...70, color: color, width: 54
                    ) { v in
                        w.live("Track swing", music: true) { $0[strip: t].feel.swing = Double(v) }
                    } end: {
                        w.endGesture()
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Micro("Groove")
                    Spacer()
                    ControlRail(label: "Strength", value: feel.strength, color: color, width: 56) { v in
                        live(\.strength, v)
                    } end: {
                        w.endGesture()
                    }.frame(width: 263)
                }
                HStack(spacing: 8) {
                    ForEach(Groove.allCases, id: \.self) { pattern in
                        let selected = feel.groove == pattern
                        Button {
                            w.setFeel(t) { $0.groove = pattern }
                        } label: {
                            VStack(spacing: 6) {
                                GrooveGlyph(pattern: pattern, color: selected ? color : Color.mist).frame(height: 23)
                                Text(pattern.rawValue).font(.system(size: 12, weight: .medium)).foregroundStyle(
                                    selected ? color : .white)
                            }.padding(.vertical, 9).padding(.horizontal, 10).frame(maxWidth: .infinity)
                                .plate(
                                    10, selected ? color.opacity(0.13) : Color.tile,
                                    selected ? color.opacity(0.54) : Color.line
                                )
                                .hoverAccent(color, radius: 10)
                        }
                    }
                }
            }
            Divider()
            HStack {
                Micro("Humanize")
                Spacer()
                ForEach(["Subtle", "Loose", "Live"], id: \.self) { preset in
                    Button {
                        usePreset(preset)
                    } label: {
                        Chip(preset, compact: true)
                    }
                }
                Button {
                    w.setFeel(t) { $0.seed &+= 1 }
                } label: {
                    Chip("Reroll", "dice", color: color, active: feel.humanized, compact: true)
                }
                .disabled(!feel.humanized).help("New timing, velocity and gate variations within the current amounts")
            }
            HStack(spacing: 26) {
                VStack(spacing: 10) {
                    rail("Timing", \.timing, 0...40, "t")
                    rail("Velocity", \.dynamics, 0...30, "")
                }
                VStack(spacing: 10) {
                    rail("Gate", \.length, 0...35, "%")
                    rail("Nudge", \.shift, -48...48, "t")
                }
            }
            HStack {
                Button {
                    w.setFeel(t) { $0.evolve.toggle() }
                } label: {
                    Label("Vary each song repeat", systemImage: feel.evolve ? "checkmark.square.fill" : "square")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(feel.evolve ? color : Color.mist)
                }.help("Vary the timing, velocity and gate across sections. The result is repeatable on export.")
                Spacer()
                Text(String(format: "1 tick = %.2f ms", 60000 / (Double(w.project.tempo) * 960))).mono(11)
                    .foregroundStyle(Color.mist)
            }
            Divider()
            HStack {
                Button {
                    w.setFeel(t) { $0 = Feel() }
                } label: {
                    Chip("Reset", "arrow.counterclockwise")
                }
                Text("Pinned expression stays fixed.").font(.system(size: 12)).foregroundStyle(Color.mist)
                Spacer()
                Button {
                    w.grooveTrack = nil
                } label: {
                    Text("Done").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ink)
                        .padding(.horizontal, 22).frame(height: 32).background(color.gradient, in: Capsule())
                }
            }
        }.padding(24).frame(width: 680)
            .background(Color(rgb: 0x191A29, opacity: 0.86), in: RoundedRectangle(cornerRadius: 22))
            .modifier(GlassPanel(color: color))
            .shadow(color: .black.opacity(0.36), radius: 38, y: 20)
    }
    private func live(_ path: WritableKeyPath<Feel, Int>, _ value: Int) {
        w.live("Adjust groove", music: true) { $0[strip: t].feel[keyPath: path] = value }
    }
    func rail(_ name: String, _ path: WritableKeyPath<Feel, Int>, _ range: ClosedRange<Int>, _ suffix: String)
        -> some View
    {
        let value = feel[keyPath: path]
        return ControlRail(
            label: name, value: value, range: range, suffix: suffix, color: color,
            display: (path == \.shift ? (value > 0 ? "+" : "") : "±") + "\(value)" + suffix, width: 61
        ) { next in
            live(path, next)
        } end: {
            w.endGesture()
        }
    }
    func usePreset(_ label: String) {
        w.setFeel(t) { f in
            f.bypass = false
            switch label {
            case "Subtle": (f.timing, f.dynamics, f.length) = (8, 5, 4)
            case "Loose": (f.timing, f.dynamics, f.length) = (19, 11, 10)
            default: (f.timing, f.dynamics, f.length) = (31, 18, 17)
            }
        }
    }
}

private struct GrooveGlyph: View {
    let pattern: Groove
    let color: Color
    var body: some View {
        Canvas { c, s in
            for i in 0..<12 {
                let shape = pattern.shape(i)
                let width = s.width / 12
                let pos = (Double(i) + 0.20 + Double(shape.0) / 100) * width
                let h = (0.55 + Double(shape.1) / 43 + (i % 4 == 0 ? 0.13 : 0)) * s.height
                c.fill(
                    Path(
                        roundedRect: CGRect(x: pos, y: s.height - h, width: width * 0.48, height: h),
                        cornerRadius: 1.5),
                    with: .color(color.opacity(i % 4 == 0 ? 1 : 0.72)))
            }
        }
    }
}
private struct GroovePlot: View {
    let w: Workbench
    let t: Track
    let feel: Feel
    var body: some View {
        let bar = w.bar
        let source = t.lanes.flatMap { w.resolved[$0, bar].hits }
        let populated = !source.isEmpty
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Micro(populated ? "Bar \(bar+1) · Timing & velocity" : "Sample pulse", t.color)
                Spacer()
                Text("│ Grid    ● Performance").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.mist)
            }
            Canvas { c, s in
                let unit = s.width / 16
                for i in 0..<16 {
                    let x = (Double(i) + 0.32) * unit
                    let strong = i % 4 == 0
                    let grid = CGRect(x: x, y: 0, width: strong ? 1.6 : 1, height: s.height)
                    c.fill(Path(grid), with: .color(.white.opacity(strong ? 0.30 : 0.11)))
                    let hits = source.filter { $0.step == i }
                    let expressions =
                        populated
                        ? hits.map(\.expression)
                        : [feel.perform(Expression(strong ? 103 : 86), cell: Cell(), step: i, stream: w.project.seed)]
                    for e in expressions {
                        let delta = feel.delay(i, global: w.project.swing) + e.offset
                        let h = max(3, s.height * Double(e.velocity) / 127)
                        let a = max(3, min(s.width - 3, x + Double(delta) * unit / Double(stepTicks)))
                        let y = s.height - h
                        let highlight = Path(
                            roundedRect: CGRect(x: a - 2.5, y: y, width: 5, height: h), cornerRadius: 2.5)
                        c.fill(
                            highlight,
                            with: .linearGradient(
                                Gradient(colors: [t.color, t.color.opacity(0.14)]), startPoint: CGPoint(x: a, y: y),
                                endPoint: CGPoint(x: a, y: s.height)))
                        c.fill(Path(ellipseIn: CGRect(x: a - 3.5, y: y, width: 7, height: 7)), with: .color(t.color))
                    }
                }
            }
        }.padding(13).plate(12, .black.opacity(0.22), Color.line)
    }
}
