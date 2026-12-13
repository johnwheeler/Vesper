import Foundation

package struct Sound: Codable, Equatable, Sendable {
    package var id: String
    package var name: String
    package var state: Data?
    package var isVST: Bool { id.hasPrefix("vst3:") }
    package var format: String { isVST ? "VST3" : "Audio Unit" }
    package init(id: String, name: String, state: Data? = nil) {
        self.id = id; self.name = name; self.state = state
    }
}
package struct Expression: Codable, Hashable, Sendable {
    package var velocity: Int
    package var gate: Int
    package var offset: Int
    package init(_ velocity: Int = 96, _ gate: Int = 75, _ offset: Int = 0) {
        self.velocity = velocity; self.gate = gate; self.offset = offset
    }
}
package enum Pitch: Codable, Equatable, Sendable {
    case absolute([Int])
    case relative(interval: Int, octaves: Int)
    // Unlocked generated pitches keep enough information to follow a later voicing change.
    case fitted(interval: Int, quality: Quality)
    case voiced(index: Int, octave: Int)
    case chord(inversion: Int, spread: Bool, register: Int)
    case automatic
    package func notes(root: Int) -> [Int]? {
        switch self {
        case .absolute(let list): list
        case .relative(let interval, let octaves): [(root + interval + octaves * 12).clamped(0...127)]
        case .fitted(let interval, _): [(root + interval).clamped(0...127)]
        case .voiced, .chord, .automatic: nil
        }
    }
}
package struct Cell: Codable, Equatable, Sendable {
    package var on: Bool?
    package var fixed: Bool?
    package var pitch: Pitch?
    package var pitchPin: Bool?
    package var velocity: Int?
    package var gate: Int?
    package var tieBars: Int?
    package var offset: Int?
    package var velocityPin: Bool?
    package var gatePin: Bool?
    package var offsetPin: Bool?
    package init() {}
    package var pinned: Bool {
        fixed == true || pitchPin == true || velocityPin == true || gatePin == true || offsetPin == true
    }
    package mutating func unpin() {
        fixed = false; pitchPin = false; velocityPin = false; gatePin = false; offsetPin = false
    }
    mutating func overlay(_ other: Cell) {
        on = other.on ?? on; fixed = other.fixed ?? fixed
        pitch = other.pitch ?? pitch; pitchPin = other.pitchPin ?? pitchPin
        velocity = other.velocity ?? velocity; velocityPin = other.velocityPin ?? velocityPin
        gate = other.gate ?? gate; gatePin = other.gatePin ?? gatePin
        tieBars = other.tieBars ?? tieBars
        offset = other.offset ?? offset; offsetPin = other.offsetPin ?? offsetPin
    }
}
package enum Control: String, CaseIterable, Sendable {
    case note, velocity, gate, timing, accent, density, low, high, fifth, approach, stability, leap, repetition,
        direction,
        octaves, rate
    package var range: ClosedRange<Int> {
        switch self {
        case .note: 0...127
        case .velocity: 1...127
        case .gate: 5...100
        case .timing: -60...60
        case .low, .high: 0...127
        case .direction: 0...3
        case .octaves, .rate: 1...2
        case .approach: 0...1
        default: 0...100
        }
    }
    package func initial(_ lane: Lane) -> Int {
        switch self {
        case .note: 60
        case .velocity: 96
        case .gate: lane.gate
        case .low: lane.kind == .bass ? 28 : 60
        case .high: lane.kind == .bass ? 47 : 84
        case .stability: 62
        case .leap: 44
        case .density: 100
        case .octaves: 1
        case .rate: 2
        default: 0
        }
    }
}

// A clip is a single lane in one bar. Missing fields inherit individually.
// A negative mask or empty freeze explicitly releases an inherited lock.
package struct Clip: Codable, Equatable, Sendable {
    package var pattern: Int?
    package var cells: [Int: Cell] = [:]
    package var controls: [String: Int] = [:]
    package var curve: Curve?
    package var rhythmFreeze: Int?
    package var pitchFreeze: [Int: [Int]]?
    package var expressionFreeze: [Int: Expression]?
    package var sequence: [Pitch]?
    package var sequencePins: Int?
    package var sequenceHarmony: [Int]?
    package var unlinkedPitches: [Int: [Int]]?
    package var heldMask: Int?
    package var heldPitches: [Int: [Int]]?
    package var heldExpression: [Int: Expression]?
    package var seed: UInt64?
    package init() {}
    package var rhythmLocked: Bool { (rhythmFreeze ?? -1) >= 0 }
    package var pitchLocked: Bool { pitchFreeze?[16] != nil }
    package var expressionLocked: Bool { expressionFreeze?[16] != nil }
    package var wholeLocked: Bool { rhythmLocked && pitchLocked && expressionLocked }
    package func locked(_ dim: EditDimension) -> Bool {
        switch dim {
        case .rhythm: rhythmLocked
        case .pitch: pitchLocked
        case .expression: expressionLocked
        default: false
        }
    }
    package var authored: Int {
        var result = pattern ?? 0
        for (i, cell) in cells {
            if let on = cell.on { result = on ? result | i.bit : result & ~i.bit }
        }
        return result
    }
    package func value(_ c: Control, _ lane: Lane) -> Int { controls[c.rawValue] ?? c.initial(lane) }
    mutating func overlay(_ patch: Clip) {
        pattern = patch.pattern ?? pattern
        controls.merge(patch.controls) { _, new in new }
        curve = patch.curve ?? curve
        seed = patch.seed ?? seed
        sequence = patch.sequence ?? sequence
        sequencePins = patch.sequencePins ?? sequencePins
        sequenceHarmony = patch.sequenceHarmony ?? sequenceHarmony
        unlinkedPitches = patch.unlinkedPitches ?? unlinkedPitches
        heldMask = patch.heldMask ?? heldMask
        heldPitches = patch.heldPitches ?? heldPitches
        heldExpression = patch.heldExpression ?? heldExpression
        rhythmFreeze = patch.rhythmFreeze ?? rhythmFreeze
        pitchFreeze = patch.pitchFreeze ?? pitchFreeze
        expressionFreeze = patch.expressionFreeze ?? expressionFreeze
        for (step, cell) in patch.cells { cells[step, default: Cell()].overlay(cell) }
    }
}

package struct Part: Codable, Equatable, Sendable {
    package var bars: [Int: Clip] = [:]
    package var rhythm: RhythmLink?
    package var drumSource: Int?
    package var harmonic: Bool?
    // A linked arp can take step-level voicings from one specific chord track.
    package var voicingSource: Int?
    package var muted: Bool?
    package var half: Bool?
    package init() {}
    package var follows: Bool { harmonic != false }
    mutating func overlay(_ patch: Part) {
        if let link = patch.rhythm { rhythm = link; drumSource = patch.drumSource }
        if let flag = patch.harmonic { harmonic = flag; voicingSource = patch.voicingSource }
        muted = patch.muted ?? muted; half = patch.half ?? half
        for (bar, c) in patch.bars { bars[bar, default: Clip()].overlay(c) }
    }
}
package struct Phrase: Codable, Equatable, Sendable {
    package var id: String
    package var parent: String?
    package var lineage: String
    package var harmony: [Int: Harmony] = [:]
    package var parts: [String: Part] = [:]
    package var mutedTracks: [Int: Bool] = [:]
    package init(_ id: String, parent: String? = nil) {
        self.id = id; self.parent = parent; lineage = parent ?? id
    }
    package subscript(_ lane: Lane) -> Part {
        get { parts[lane.key] ?? Part() }
        set { parts[lane.key] = newValue }
    }
    package subscript(_ lane: Lane, _ bar: Int) -> Clip {
        get { self[lane].bars[bar] ?? Clip() }
        set { self[lane].bars[bar] = newValue }
    }
    package func muted(_ lane: Lane) -> Bool { mutedTracks[lane.track.id] == true || self[lane].muted == true }
    package func chord(_ bar: Int) -> Chord { harmony[bar, default: Harmony()].applying(to: Chord(50, .minor)) }
    package mutating func reset(lane: Lane, bars: Positions, steps: Positions? = nil) {
        for b in bars {
            if let steps { for i in steps { self[lane, b].cells[i] = nil } } else { self[lane].bars[b] = nil }
        }
    }
}
package struct Section: Codable, Equatable, Sendable, Identifiable {
    package var id: UUID
    package var phrase: String
    package var repeats: Int
    package init(_ phrase: String, repeats: Int = 1, id: UUID = UUID()) {
        self.phrase = phrase; self.repeats = repeats; self.id = id
    }
}
package struct Project: Codable, Equatable, Sendable {
    package var formatVersion = 3
    package var generatorVersion = 2
    package var name: String
    package var seed: UInt64
    package var tempo = 124
    package var tonic = 2
    package var mode: Mode = .minor
    package var swing = 50.0
    package var length: Int
    package var phrases: [String: Phrase]
    package var arrangement: [Section]
    package var rack = Track.starter.map(Strip.init)
    package var nextTrackID = Track.starter.count
    package var masterEffects: [Insert] = []
    package var returns = [ReturnBus(), ReturnBus()]
    package var master = 0.76
    package init(
        name: String = "Untitled", length: Int = 8, tonic: Int = 2, mode: Mode = .minor,
        tempo: Int = 124, seed: UInt64 = .random(in: 1...UInt64.max)
    ) {
        self.name = name; self.length = length; self.seed = seed
        self.tonic = tonic; self.mode = mode; self.tempo = tempo
        var a = Phrase("A")
        for b in 0..<length { a.harmony[b] = Harmony(Chord(48 + tonic, mode == .minor ? .minor : .major)) }
        phrases = ["A": a]
        arrangement = [Section("A")]
    }
    package var scale: [Int] { mode.degrees.map { (tonic + $0).pc } }
    package var bars: ClosedRange<Int> { 0...(length - 1) }
    package var ticks: Int { length * barTicks }
    package var songBars: Int { arrangement.reduce(0) { $0 + $1.repeats * length } }
    package func inherited(_ id: String) -> Phrase {
        let local = phrases[id] ?? phrases["A"]!
        guard let parent = local.parent, var base = phrases[parent] else { return local }
        base.id = id; base.parent = parent
        for (b, h) in local.harmony { base.harmony[b] = Harmony(h.applying(to: base.chord(b))) }
        base.mutedTracks.merge(local.mutedTracks) { _, new in new }
        for (key, part) in local.parts { base.parts[key, default: Part()].overlay(part) }
        return base
    }
    package mutating func vary(_ id: String) -> String {
        var number = 1
        var newID = "B"
        while phrases[newID] != nil {
            number += 1
            newID = number < 26 ? String(UnicodeScalar(65 + number)!) : "V\(number+1)"
        }
        var child = id == "A" ? Phrase(newID, parent: "A") : phrases[id]!
        child.id = newID
        if child.parent == nil {
            child.parent = "A"
            for lane in lanes {
                child[lane].harmonic = child[lane].follows
                child[lane].rhythm = child[lane].rhythm ?? RhythmLink.none
            }
        }
        phrases[newID] = child
        arrangement.append(Section(newID))
        return newID
    }
    package mutating func detach(_ id: String) {
        var child = inherited(id)
        child.parent = nil
        phrases[id] = child
    }
}
