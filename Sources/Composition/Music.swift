import Foundation

package let ppq = 960
package let barTicks = 3840
package let stepTicks = 240

extension Int {
    package func clamped(_ range: ClosedRange<Int>) -> Int {
        Swift.max(range.lowerBound, Swift.min(range.upperBound, self))
    }
    package var pc: Int { (self % 12 + 12) % 12 }
    package var tone: String { ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"][pc] }
    package var noteName: String { tone + String(self / 12 - 1) }
    // Bring a chord root into the supported register without changing pitch class.
    var chordRoot: Int { self < 12 ? 12 + pc : self > 95 ? 84 + pc : self }
    package var bit: Int { 1 << self }
    package func has(_ step: Int) -> Bool { self & step.bit != 0 }
    package var steps: [Int] { (0..<16).filter(has) }
}
package func mask(_ oneBased: [Int]) -> Int { oneBased.reduce(0) { $0 | ($1 - 1).bit } }

package enum Mode: String, Codable, CaseIterable, Sendable {
    case minor = "Minor", major = "Major"
    package var degrees: [Int] { self == .minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11] }
}

package enum Quality: String, Codable, CaseIterable, Sendable {
    case major = "Major", minor = "Minor", diminished = "Diminished", sus2 = "Sus 2", sus4 = "Sus 4"
    case seventh = "Dominant 7", maj7 = "Major 7", min7 = "Minor 7", maj9 = "Major 9", min9 = "Minor 9"
    package var intervals: [Int] {
        switch self {
        case .major: [0, 4, 7]
        case .minor: [0, 3, 7]
        case .diminished: [0, 3, 6]
        case .sus2: [0, 2, 7]
        case .sus4: [0, 5, 7]
        case .seventh: [0, 4, 7, 10]
        case .maj7: [0, 4, 7, 11]
        case .min7: [0, 3, 7, 10]
        case .maj9: [0, 4, 7, 11, 14]
        case .min9: [0, 3, 7, 10, 14]
        }
    }
    package var suffix: String {
        ["", "m", "dim", "sus2", "sus4", "7", "maj7", "m7", "maj9", "m9"][Self.allCases.firstIndex(of: self)!]
    }
}

package struct Chord: Equatable, Sendable {
    package var root: Int
    package var quality: Quality
    package var inversion: Int
    package var spread: Bool
    package var auto: Bool
    package var locked: Bool
    package init(
        _ root: Int, _ quality: Quality, inversion: Int = 0, spread: Bool = false, auto: Bool = false,
        locked: Bool = false
    ) {
        self.root = root
        self.quality = quality
        self.inversion = inversion
        self.spread = spread
        self.auto = auto
        self.locked = locked
    }
    package var name: String { root.tone + quality.suffix }
    package var pitchClasses: [Int] { quality.intervals.map { (root + $0).pc } }
    package var voicing: [Int] {
        var values = quality.intervals.map { root + $0 }
        for _ in 0..<min(inversion, values.count - 1) {
            let bass = values.removeFirst()
            values.append(bass + 12)
            values.sort()
        }
        if spread { for index in stride(from: 1, to: values.count, by: 2) { values[index] += 12 } }
        return values.sorted()
    }
    func autoVoiced(after previous: [Int]) -> Chord {
        guard auto, !previous.isEmpty else { return self }
        var best = self
        var distance = Int.max
        for i in 0..<quality.intervals.count {
            for octave in -7...7 {
                var c = self
                c.inversion = i
                c.root += 12 * octave
                let v = c.voicing
                guard v[0] >= 33, v.last! <= 92 else { continue }
                let d = Self.motion(previous, v)
                if d < distance { best = c; distance = d }
            }
        }
        return best
    }
    static func motion(_ a: [Int], _ b: [Int]) -> Int {
        let count = max(a.count, b.count)
        return (0..<count).reduce(0) { sum, i in
            let x = a[i * a.count / count]
            let y = b[i * b.count / count]
            return sum + abs(x - y)
        }
    }
}

// A chord patch only has the properties overridden here. Absent values follow the parent.
package struct Harmony: Codable, Equatable, Sendable {
    package var root: Int?
    // A linked section can override just the register while inheriting the pitch class.
    package var rootOctave: Int?
    package var quality: Quality?
    package var inversion: Int?
    package var spread: Bool?
    package var auto: Bool?
    package var locked: Bool?
    package init() {}
    package init(_ c: Chord) {
        root = c.root; quality = c.quality; inversion = c.inversion; spread = c.spread; auto = c.auto;
        locked = c.locked
    }
    package mutating func setOctave(_ octave: Int) {
        if let root { self.root = (octave + 1) * 12 + root.pc } else { rootOctave = octave }
    }
    func applying(to c: Chord) -> Chord {
        let q = quality ?? c.quality
        let register = rootOctave.map { ($0 + 1) * 12 + c.root.pc }
        return Chord(
            root ?? register ?? c.root, q, inversion: min(inversion ?? c.inversion, q.intervals.count - 1),
            spread: spread ?? c.spread, auto: auto ?? c.auto, locked: locked ?? c.locked)
    }
}

package enum EditDimension: String, Codable, CaseIterable, Sendable {
    case harmony = "Harmony", voicing = "Voicing", rhythm = "Rhythm", pitch = "Pitch", expression = "Expression"
}
package enum RhythmLink: String, Codable, CaseIterable, Sendable {
    case none = "Off", follow = "Follow kick", interlock = "Interlock", kick = "Kick", clap = "Clap"
    case closed = "Closed hat", open = "Open hat", perc = "Percussion"
    package var source: LaneKind? {
        if self == .none { return nil }
        return LaneKind(rawValue: rawValue) ?? .kick
    }
    package static func supported(_ lane: Lane) -> [Self] {
        switch lane.kind {
        case .bass: [.follow, .interlock]
        case .lead, .notes, .chords, .arp: [.kick, .clap, .closed, .open, .perc]
        default: []
        }
    }
}
package enum Direction: String, CaseIterable, Sendable {
    case up = "Up", down = "Down", bounce = "Up / Down", shuffle = "Shuffle"
}
package enum Contour: String, CaseIterable, Sendable {
    case rise = "Rise", fall = "Fall", arch = "Arch", valley = "Valley", flat = "Flat"
    package var points: [Int] {
        switch self {
        case .rise: [12, 30, 50, 65, 86]
        case .fall: [88, 68, 50, 28, 12]
        case .arch: [12, 44, 79, 56, 25]
        case .valley: [78, 45, 14, 42, 75]
        case .flat: [50, 50, 50, 50, 50]
        }
    }
}
package struct Curve: Equatable, Codable, Sendable {
    package var points: [Int]
    package var start: Int
    package var end: Int
    package init(_ points: [Int] = Contour.arch.points, _ start: Int = 0, _ end: Int = 0) {
        self.points = points; self.start = start; self.end = end
    }
    func height(_ bar: Int, _ step: Int) -> Double {
        let span = max(1, (end - start + 1) * 16 - 1)
        let x = 4 * Double(((bar - start) * 16 + step).clamped(0...span)) / Double(span)
        let i = min(3, Int(x))
        return (Double(points[i]) + Double(points[i + 1] - points[i]) * (x - Double(i))) / 100
    }
}

package struct SplitMix: Sendable {
    var state: UInt64
    package init(_ seed: UInt64, _ components: String...) {
        state = seed
        for part in components {
            for byte in part.utf8 { state = (state ^ UInt64(byte)) &* 0x100000001b3 }
            state = (state ^ 0xff) &* 0x100000001b3
        }
    }
    package mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    package mutating func draw(_ count: Int) -> Int { Int(next() % UInt64(max(1, count))) }
    package mutating func shuffle<T>(_ input: [T]) -> [T] {
        var output = input
        for i in output.indices.reversed() where i > 0 { output.swapAt(i, draw(i + 1)) }
        return output
    }
}
