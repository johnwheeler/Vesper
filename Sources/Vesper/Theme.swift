import SwiftUI
import Composition

extension Color {
    init(rgb: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB, red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
            blue: Double(rgb & 255) / 255, opacity: opacity)
    }
    static let ink = Color(rgb: 0x10121C)
    static let mist = Color(rgb: 0xA6ADC5)
    static let quiet = Color(rgb: 0x828BA6)
    static let accent = Color(rgb: 0xB8A1FF)
    static let sea = Color(rgb: 0x71ECC7)
    static let line = Color.white.opacity(0.09)
    static let tile = Color.white.opacity(0.052)
}
extension Track {
    var color: Color {
        [
            Color(rgb: 0xFF917B), Color(rgb: 0xF8C978), Color(rgb: 0xC2A2FF), Color(rgb: 0x6EE3C5),
            Color(rgb: 0x79BFFF), Color(rgb: 0xF097CC),
        ][role.index]
    }
    var icon: String {
        ["drum.fill", "guitars.fill", "pianokeys", "waveform", "chart.bar.xaxis", "music.note.list"][role.index]
    }
}
struct Backdrop: View {
    var body: some View {
        ZStack {
            Color(rgb: 0x090C18, opacity: 0.86)
            Ellipse().fill(Color(rgb: 0x6939A5, opacity: 0.37)).frame(width: 1050, height: 490).blur(radius: 180)
                .offset(x: -455, y: -460)
            Ellipse().fill(Color(rgb: 0x226398, opacity: 0.31)).frame(width: 960, height: 460).blur(radius: 155)
                .offset(x: 550, y: -405)
            Ellipse().fill(Color(rgb: 0x63285F, opacity: 0.24)).frame(width: 1220, height: 320).blur(radius: 154)
                .offset(x: -360, y: 465)
        }.allowsHitTesting(false)
    }
}

struct Mark: View {
    var body: some View {
        Canvas { context, size in
            let h = size.height, w = size.width
            let colors: [Color] = [
                Color(rgb: 0xFEA5D1), Color(rgb: 0xC4A6FF), Color(rgb: 0x9FA8FF), Color(rgb: 0x68DEFC),
            ]
            for i in 0..<4 {
                let x = CGFloat(i) * 0.195 * w
                let top: [CGFloat] = [0.25, 0.48, 0.30, 0.08]
                let bottom: [CGFloat] = [0.60, 0.87, 0.68, 0.46]
                var p = Path()
                p.move(to: CGPoint(x: x + 0.09 * w, y: top[i] * h))
                p.addLine(to: CGPoint(x: x + 0.26 * w, y: bottom[i] * h))
                context.stroke(p, with: .color(colors[i]), style: StrokeStyle(lineWidth: w * 0.16, lineCap: .round))
            }
        }.aspectRatio(1, contentMode: .fit)
    }
}
struct Micro: View {
    let text: String
    var color: Color = .mist
    init(_ text: String, _ color: Color = .mist) { self.text = text; self.color = color }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.1).foregroundStyle(color)
            .lineLimit(1)
    }
}
struct IconButton: View {
    let symbol: String
    let help: String
    var tint: Color
    var size: CGFloat
    let action: () -> Void
    @State private var hover = false
    init(_ symbol: String, _ help: String, tint: Color = .mist, size: CGFloat = 28, action: @escaping () -> Void) {
        self.symbol = symbol; self.help = help; self.tint = tint; self.size = size; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: max(11, size * 0.48), weight: .medium)).foregroundStyle(
                hover ? .white : tint
            )
            .frame(width: size, height: size).background(hover ? Color.white.opacity(0.10) : .clear, in: Circle())
            .contentShape(Circle())
        }.buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }.help(help).accessibilityLabel(help)
    }
}
struct Plate: ViewModifier {
    var radius: CGFloat
    var color: Color
    var border: Color
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background(color, in: shape).overlay {
            shape.strokeBorder(border, lineWidth: 1).allowsHitTesting(false)
        }
    }
}
private struct TileHighlight: ViewModifier {
    let color: Color
    let radius: CGFloat
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var inside = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .overlay {
                shape.fill(color.opacity(0.052))
                    .overlay { shape.strokeBorder(color.opacity(0.43)) }
                    .opacity(inside ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: inside)
                    .allowsHitTesting(false)
            }.onHover { inside = $0 }
    }
}
extension View {
    func hoverAccent(_ color: Color, radius: CGFloat) -> some View {
        modifier(TileHighlight(color: color, radius: radius))
    }
    func plate(_ radius: CGFloat = 9, _ color: Color = .tile, _ border: Color = .line) -> some View {
        modifier(Plate(radius: radius, color: color, border: border))
    }
    func mono(_ size: CGFloat = 12, _ weight: Font.Weight = .medium) -> some View {
        font(.system(size: size, weight: weight, design: .monospaced))
    }
    func menuFace() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).focusEffectDisabled().fixedSize()
    }
}
struct Chip: View {
    var title: String
    var icon: String?
    var color: Color
    var active: Bool
    var compact: Bool
    init(_ title: String, _ icon: String? = nil, color: Color = .white, active: Bool = false, compact: Bool = false) {
        self.title = title; self.icon = icon; self.color = color; self.active = active; self.compact = compact
    }
    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: compact ? 10 : 12, weight: .medium)) }
            if !title.isEmpty { Text(title).font(.system(size: compact ? 11.5 : 12.5, weight: .medium)).lineLimit(1) }
        }.foregroundStyle(active ? color : Color.white.opacity(0.86))
            .padding(.horizontal, compact ? 8 : 11).frame(height: compact ? 24 : 30)
            .plate(compact ? 7 : 9, active ? color.opacity(0.15) : .tile, active ? color.opacity(0.28) : .line)
    }
}
struct LevelSlider: View {
    var value: Double
    var color: Color
    var width: CGFloat
    var label: String = "Gain"
    var action: (Double) -> Void
    @State private var hover = false
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.125)).frame(height: 3.5)
            Capsule().fill(color.opacity(hover ? 1 : 0.78)).frame(width: max(0, width * min(1, value)), height: 3.5)
            Circle().fill(.white.opacity(hover ? 1 : 0.9)).frame(width: hover ? 11 : 8, height: hover ? 11 : 8)
                .offset(x: max(0, (width - 9) * min(1, value)))
        }.frame(width: width, height: 16).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { action(min(1, max(0, $0.location.x / width))) })
            .onHover { hover = $0 }.help("\(label) · \(Int(value*100))%").accessibilityLabel(label)
            .accessibilityValue("\(Int(100*value)) percent")
            .accessibilityAdjustableAction { action(min(1, max(0, value + ($0 == .increment ? 0.05 : -0.05)))) }
    }
}

struct DividerLine: View {
    var height: CGFloat = 28
    var body: some View { Color.line.frame(width: 1, height: height) }
}
struct Segments<T: Hashable>: View {
    var items: [T]
    var value: T
    var color: Color = .white
    var name: (T) -> String
    var locked: (T) -> Bool = { _ in false }
    var action: (T) -> Void
    var body: some View {
        HStack(spacing: 1) {
            ForEach(items, id: \.self) { item in
                Button {
                    action(item)
                } label: {
                    HStack(spacing: 4) {
                        if locked(item) { Image(systemName: "lock.fill").font(.system(size: 9)) }
                        Text(name(item)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    }
                    .padding(.horizontal, 11).frame(height: 25)
                    .foregroundStyle(item == value ? color : .mist)
                    .background(item == value ? color.opacity(0.14) : .clear, in: Capsule())
                    .contentShape(Capsule())
                }.buttonStyle(.plain)
                    .accessibilityLabel(name(item) + (locked(item) ? ", locked" : ""))
                    .accessibilityAddTraits(item == value ? .isSelected : [])
            }
        }.padding(3).plate(18, .black.opacity(0.21), .line)
    }
}
struct Meter: View {
    var clock: DisplayClock
    var index: Int
    var color: Color
    var body: some View {
        GeometryReader { proxy in
            let level = min(1, pow(clock.meters[index, default: 0], 0.56) * 1.24)
            let tint = index == Bus.master.slot && clock.masterOver ? Color.red : color
            ZStack(alignment: .bottom) {
                Capsule().fill(.white.opacity(0.10))
                Capsule().fill(
                    LinearGradient(colors: [tint.opacity(0.55), tint], startPoint: .bottom, endPoint: .top)
                )
                .frame(height: level * proxy.size.height)
            }
        }.frame(width: 3.5)
    }
}
