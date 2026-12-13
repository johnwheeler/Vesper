import SwiftUI
import Composition

/// A continuous drag sounds immediately and produces one undo entry at mouse-up.
struct ControlRail: View {
    let label: String
    let value: Int
    var range: ClosedRange<Int> = 0...100
    var suffix = "%"
    var color: Color
    var display: String? = nil
    var width: CGFloat = 79
    var change: (Int) -> Void
    var end: () -> Void
    @State private var hovered = false
    var body: some View {
        let span = max(1, range.upperBound - range.lowerBound)
        let frac = Double(value - range.lowerBound) / Double(span)
        HStack(spacing: 10) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.white.opacity(0.88)).lineLimit(
                1
            )
            .frame(width: width, alignment: .leading)
            GeometryReader { p in
                let usable = max(1, p.size.width - 11)
                let origin = range.lowerBound < 0 ? -Double(range.lowerBound) / Double(span) : 0.0
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12)).frame(height: 4)
                    Capsule().fill(color.gradient)
                        .frame(width: max(1, usable * abs(frac - origin)), height: 4)
                        .offset(x: 5.5 + usable * min(frac, origin))
                    Circle().fill(.white).frame(width: 11, height: 11)
                        .shadow(color: color.opacity(hovered ? 0.75 : 0.27), radius: hovered ? 6 : 3)
                        .offset(x: usable * frac)
                }.frame(height: p.size.height).contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { drag in
                            let v =
                                Int((Double(span) * (drag.location.x - 5.5) / usable).rounded()) + range.lowerBound
                            change(v.clamped(range))
                        }.onEnded { _ in end() })
            }.frame(height: 20)
            ValueEntry(
                value: value, range: range, name: label, label: display ?? "\(value)" + suffix,
                color: hovered ? color : .white
            ) {
                change($0); end()
            }.frame(width: 48, alignment: .trailing)
        }.onHover { hovered = $0 }.onDisappear { end() }
            .accessibilityElement(children: .combine).accessibilityValue(display ?? "\(value)" + suffix)
            .accessibilityAdjustableAction { direction in
                change((value + (direction == .increment ? 1 : -1)).clamped(range)); end()
            }
    }
}

struct StudioKnob: View {
    let label: String
    let value: Double
    let color: Color
    var centered = false
    var size: CGFloat = 34
    var change: (Double) -> Void
    @State private var start: Double?
    @State private var over = false
    var readout: String {
        if centered {
            let amount = Int(((value - 0.5) * 200).rounded())
            if amount == 0 { return "C" }
            return (amount < 0 ? "L " : "R ") + String(abs(amount))
        }
        return "\(Int((value*100).rounded()))%"
    }
    var body: some View {
        VStack(spacing: 5) {
            Canvas { c, s in
                let center = CGPoint(x: s.width / 2, y: s.height / 2)
                let radius = min(s.width, s.height) * 0.44
                func arc(_ start: Double, _ end: Double, _ tint: Color) {
                    guard start != end else { return }
                    var p = Path()
                    p.addArc(
                        center: center, radius: radius, startAngle: .degrees(133 + min(start, end) * 274),
                        endAngle: .degrees(133 + max(start, end) * 274), clockwise: false)
                    c.stroke(p, with: .color(tint), style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
                }
                arc(0, 1, .white.opacity(0.14))
                arc(centered ? 0.5 : 0, value, color)
                let body = Path(ellipseIn: CGRect(origin: .zero, size: s).insetBy(dx: 6, dy: 6))
                c.fill(
                    body,
                    with: .linearGradient(
                        Gradient(colors: [Color.white.opacity(0.21), .white.opacity(0.03)]), startPoint: .zero,
                        endPoint: CGPoint(x: 0, y: s.height)))
                c.stroke(body, with: .color(Color.white.opacity(0.13)), lineWidth: 0.8)
                let angle = (133 + value * 274) * Double.pi / 180
                let dot = CGPoint(x: center.x + (radius - 8) * cos(angle), y: center.y + (radius - 8) * sin(angle))
                c.fill(
                    Path(ellipseIn: CGRect(x: dot.x - 1.7, y: dot.y - 1.7, width: 3.4, height: 3.4)),
                    with: .color(.white))
            }.frame(width: size, height: size)
            Text(over || start != nil ? readout : label).mono(10.5).foregroundStyle(over ? color : Color.mist)
                .lineLimit(1)
        }.contentShape(Rectangle()).onHover { over = $0 }
            .gesture(
                DragGesture(minimumDistance: 1).onChanged { v in
                    if start == nil { start = value }
                    let delta =
                        (v.translation.width - v.translation.height)
                        / (NSEvent.modifierFlags.contains(.option) ? 650 : 125)
                    change(min(1, max(0, (start ?? value) + delta)))
                }.onEnded { _ in start = nil }
            )
            .onTapGesture(count: 2) { change(centered ? 0.5 : 0) }
            .help("\(label) · \(readout) · Drag up or down. Option for fine control. Double-click to reset.")
            .accessibilityElement().accessibilityLabel(label).accessibilityValue(readout)
            .accessibilityAdjustableAction { change(min(1, max(0, value + ($0 == .increment ? 0.01 : -0.01)))) }
    }
}
