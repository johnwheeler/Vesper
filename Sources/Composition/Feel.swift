import Foundation

package enum SwingGrid: String, Codable, CaseIterable, Sendable {
    case global = "Global", eighth = "1/8", sixteenth = "1/16"
}

package enum Groove: String, Codable, CaseIterable, Sendable {
    case straight = "Straight", pocket = "Pocket", push = "Push", shuffle = "Shuffle", broken = "Broken", clave =
        "Clave"
    // Offset in ticks and velocity change at full strength.
    package func shape(_ step: Int) -> (Int, Int) {
        let i = step % 4
        switch self {
        case .straight: return (0, 0)
        case .pocket:
            return ([0, 10, -3, 16][i] + (step % 8 == 4 ? 12 : 0), [5, -11, 2, -7][i])
        case .push: return ([0, -9, -15, -21][i], [3, -9, -4, 10][i])
        case .shuffle: return ([0, 32, 2, 40][i], [8, -16, 2, -6][i])
        case .broken:
            return ([0, 17, -9, 12, 19, 8, -14, 23][step % 8], [8, -18, 4, -6, 12, -16, 6, -5][step % 8])
        case .clave:
            let accent = [0, 3, 6, 10, 12].contains(step)
            return (accent ? -6 : 9, accent ? 13 : -11)
        }
    }
}

package struct Feel: Codable, Equatable, Sendable {
    package var bypass = false
    package var grid = SwingGrid.global
    package var swing = 56.0
    package var groove = Groove.straight
    package var strength = 70
    package var shift = 0
    package var timing = 0
    package var dynamics = 0
    package var length = 0
    package var seed: UInt64 = 0
    package var evolve = false
    package init() {}
    package var humanized: Bool { timing + dynamics + length > 0 }
    package var active: Bool {
        !bypass && (humanized || grid != .global || shift != 0 || (groove != .straight && strength > 0))
    }
    package var valid: Bool {
        (50...70).contains(swing) && (0...100).contains(strength) && (-48...48).contains(shift)
            && (0...40).contains(timing) && (0...30).contains(dynamics) && (0...35).contains(length)
    }
    /// Eighth swing stretches the *whole* first eighth, including its internal sixteenth.
    package func delay(_ step: Int, global: Double) -> Int {
        let subdivision = bypass ? SwingGrid.global : grid
        let ratio = ((subdivision == .global ? global : swing) - 50) / 100
        let weight = subdivision == .eighth ? [0, 1, 2, 1][step % 4] : step % 2
        return Int((Double(weight * 2 * stepTicks) * ratio).rounded())
    }
    package func perform(_ input: Expression, cell: Cell, step: Int, stream: UInt64) -> Expression {
        guard active else { return input }
        let (time, velocity) = groove.shape(step)
        let amount = Double(strength) / 100
        var random = SplitMix(stream ^ seed, "performance", String(step))
        // A triangular distribution keeps near-center performances more frequent than extremes.
        func variation(_ depth: Int) -> Int {
            random.draw(depth + 1) - random.draw(depth + 1)
        }
        let t = variation(timing), v = variation(dynamics), g = variation(length)
        var e = input
        if cell.offsetPin != true {
            e.offset = (e.offset + shift + Int((Double(time) * amount).rounded()) + t).clamped(-60...60)
        }
        if cell.velocityPin != true {
            e.velocity = (e.velocity + Int((Double(velocity) * amount).rounded()) + v).clamped(1...127)
        }
        if cell.gatePin != true { e.gate = (e.gate + g).clamped(5...100) }
        return e
    }
}
