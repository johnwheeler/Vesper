import SwiftUI
import Composition
struct TrackSymbol: View {
    let track: Track
    var body: some View {
        Canvas { c, size in
            c.scaleBy(x: size.width / 24, y: size.height / 24)
            let ink = GraphicsContext.Shading.foreground
            func line(_ points: [CGPoint], _ width: CGFloat = 1.65) {
                var path = Path(); path.addLines(points)
                c.stroke(path, with: ink, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            switch track.role {
            case .drums:
                c.stroke(Path(ellipseIn: CGRect(x: 2, y: 7, width: 20, height: 7)), with: ink, lineWidth: 1.6)
                var drum = Path()
                drum.move(to: CGPoint(x: 2, y: 10)); drum.addLine(to: CGPoint(x: 2, y: 17))
                drum.addCurve(
                    to: CGPoint(x: 22, y: 17), control1: CGPoint(x: 2, y: 22), control2: CGPoint(x: 22, y: 22))
                drum.addLine(to: CGPoint(x: 22, y: 10))
                c.stroke(drum, with: ink, lineWidth: 1.6)
                for x in [6, 12, 18] { line([CGPoint(x: x, y: 14), CGPoint(x: x, y: 19)], 1.3) }
                line([CGPoint(x: 3, y: 1.5), CGPoint(x: 10, y: 10)], 1.8)
                line([CGPoint(x: 21, y: 1.5), CGPoint(x: 14, y: 10)], 1.8)
            case .bass:
                for i in 0..<4 {
                    let y = Double(4 + i * 5)
                    line([CGPoint(x: 2, y: y), CGPoint(x: 22, y: y)], 1.0)
                    let x = [6, 16, 11, 6][i]
                    c.fill(
                        Path(ellipseIn: CGRect(x: Double(x) - 2.65, y: y - 2.65, width: 5.3, height: 5.3)), with: ink)
                }
            case .chords:
                for i in 0..<4 {
                    let x = Double(i) * 5.7 + 1
                    c.fill(
                        Path(roundedRect: CGRect(x: x, y: 3, width: 4.7, height: 18), cornerRadius: 1.3), with: ink)
                }
                for gap in [1, 2, 3] {
                    let x = Double(gap) * 5.7 + 0.5
                    c.fill(
                        Path(roundedRect: CGRect(x: x - 1.65, y: 3, width: 3.3, height: 11), cornerRadius: 1.2),
                        with: .color(Color(rgb: 0x332D46)))
                }
            case .lead:
                for i in 0..<7 {
                    let h = [4, 10, 19, 12, 16, 8, 4][i], x = Double(i) * 3.35 + 2
                    line([CGPoint(x: x, y: 12 - Double(h) / 2), CGPoint(x: x, y: 12 + Double(h) / 2)], 1.9)
                }
            case .notes:
                for (i, pair) in [(3, 9), (12, 8), (6, 6), (12, 10)].enumerated() {
                    let y = CGFloat(19 - i * 5)
                    line([CGPoint(x: CGFloat(pair.0), y: y), CGPoint(x: CGFloat(pair.0 + pair.1), y: y)], 2.7)
                }
            case .arp:
                for i in 0..<4 {
                    let y = 19 - Double(i) * 4.8, x = 1 + Double(i) * 5
                    line([CGPoint(x: x, y: y), CGPoint(x: x + 6, y: y)], 2.9)
                }
            }
        }.frame(width: 20, height: 20)
    }
}
