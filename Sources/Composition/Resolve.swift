import Foundation

package struct Address: Hashable, Codable, Sendable {
    package var lane: Lane
    package var bar: Int
    package var step: Int
    package var voice: Int
    package init(_ lane: Lane, _ bar: Int, _ step: Int, _ voice: Int = 0) {
        self.lane = lane; self.bar = bar; self.step = step; self.voice = voice
    }
}
package struct Event: Equatable, Codable, Sendable {
    package var address: Address
    package var track: Track { address.lane.track }
    package var note: Int
    package var velocity: Int
    package var tick: Int
    package var duration: Int
    package var end: Int { tick + duration }
    package var step: Int { address.step }
    package var bar: Int { address.bar }
    package func shifted(by ticks: Int) -> Event { var e = self; e.tick += ticks; return e }
    package static func ordered(_ a: Event, _ b: Event) -> Bool {
        if a.tick != b.tick { return a.tick < b.tick }
        if a.track.id != b.track.id { return a.track.id < b.track.id }
        if a.address.lane != b.address.lane { return a.address.lane.index < b.address.lane.index }
        return a.address.voice < b.address.voice
    }
}
package struct Hit: Equatable, Sendable {
    package var step: Int
    package var notes: [Int]
    package var base: Expression
    package var expression: Expression
    package var conflict: Bool
    package var clash: Bool
}
package struct ResolvedBar: Equatable, Sendable {
    package var hits: [Hit] = []
    package var tie: Tie?
    package var mask: Int { hits.reduce(0) { $0 | $1.step.bit } }
    package subscript(_ step: Int) -> Hit? { hits.first { $0.step == step } }
    package var dropped: Int = 0
    package var movedFrom: [Int: Int] = [:]
    var motif: [Int] = []
}
package struct Resolution: Equatable, Sendable {
    package var phrase: Phrase
    package var chords: [Chord]
    package var parts: [Lane: [ResolvedBar]]
    package var events: [Event]
    package var audible: [Event]
    package subscript(_ lane: Lane, _ bar: Int) -> ResolvedBar {
        guard let values = parts[lane], values.indices.contains(bar) else { return ResolvedBar() }; return values[bar]
    }
    func arpVoices(_ lane: Lane, bar: Int, step: Int, otherwise chord: Chord) -> [Int] {
        guard let source = phrase[lane].voicingSource, phrase[lane].follows else { return chord.voicing }
        let chordBar = self[Track(source, .chords).lane, bar]
        if let tie = chordBar.tie, tie.bar < bar || tie.step <= step { return tie.notes }
        let hits = chordBar.hits
        return hits.last { $0.step <= step }?.notes ?? hits.first?.notes ?? chord.voicing
    }
    package var fingerprint: UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for event in events {
            for number in [
                event.track.id, event.address.lane.index, event.note, event.velocity, event.tick, event.duration,
            ] {
                hash = (hash ^ UInt64(number)) &* 0x100000001b3
            }
        }
        // Harmony is editable even in a silent project.
        for chord in chords {
            for n in [chord.root] + chord.voicing { hash = (hash ^ UInt64(n)) &* 0x100000001b3 }
        }
        return hash
    }
}

package enum Rhythm {
    // Pinned rests also reserve their step. Protect every non-collision before moving any collisions.
    package static func interlock(_ source: Int, kick: Int, fixed: Int = 0) -> (mask: Int, dropped: Int) {
        let placement = place(source, kick: kick, fixed: fixed)
        return (placement.mask, placement.dropped)
    }
    static func place(_ source: Int, kick: Int, fixed: Int) -> (mask: Int, dropped: Int, movedFrom: [Int: Int]) {
        var result = source & (~kick | fixed)
        var moved: [Int: Int] = [:]
        var dropped = 0
        for step in (source & kick & ~fixed).steps {
            if let gap = (1...16).map({ (step + $0) % 16 }).first(where: { !(result | kick | fixed).has($0) }) {
                result |= gap.bit; moved[gap] = step
            } else {
                dropped |= step.bit
            }
        }
        return (result, dropped, moved)
    }
}

private struct Input: Equatable, Sendable {
    let clip: Clip
    let seed: UInt64
    let feel: Feel
    let bar: Int
    let lane: Lane
    let drumNote: Int
    let kickOrDonor: Int
    let voicedSteps: [Int: [Int]]?
    let link: RhythmLink
    let half: Bool
    let chord: Chord?
    let nextRoot: Int?
    let scale: [Int]
    let motif: [Int]

    func generate() -> ResolvedBar {
        let root = chord?.root ?? 48
        let pcs = chord?.pitchClasses ?? []
        let locked = clip.rhythmLocked
        let fixed = clip.cells.reduce(0) { $1.value.pinned ? $0 | $1.key.bit : $0 }
        var steps = clip.authored
        var result = ResolvedBar()
        if locked {
            steps = clip.rhythmFreeze!
        } else {
            if lane.isDrum && value(.density) < 100 {
                var rng = SplitMix(seed, "density")
                let eligible = rng.shuffle((steps & ~fixed).steps)
                let count = Int((Double(eligible.count * value(.density)) / 100).rounded())
                for step in eligible.dropFirst(count) { steps &= ~step.bit }
            }
            if link == .interlock {
                (steps, result.dropped, result.movedFrom) = Rhythm.place(steps, kick: kickOrDonor, fixed: fixed)
            } else if link != .none {
                steps = (kickOrDonor & ~fixed) | (steps & fixed)
            }
            if half {
                for (index, step) in (steps & ~fixed).steps.enumerated() where index % 2 == 1 { steps &= ~step.bit }
            }
        }
        if let kept = clip.heldMask { steps = kept }
        let onsets = steps.steps
        let arp = lane.kind == .arp ? arpSequence(at: 0) : []
        let fitting =
            clip.sequenceHarmony == nil || clip.sequenceHarmony == [root.pc] + (chord?.quality.intervals ?? [])
        let sequence = fitting ? (clip.sequence ?? []) : []
        var pitchIndex = 0
        var previous: Int?
        var gen = SplitMix(seed, "pitch")
        for (index, step) in onsets.enumerated() {
            let cell = clip.cells[step] ?? Cell()
            let random = gen.draw(100)
            let override = cell.pitch.flatMap { materialize($0, step: step, previous: previous) }
            let frozen: [Int]?
            if cell.pitchPin == true, case .relative = cell.pitch {
                // An explicitly relative pin remains relative under a wider lock.
                frozen = nil
            } else {
                frozen = clip.pitchFreeze?[step] ?? clip.heldPitches?[step]
            }
            let underlying: [Int]
            if !sequence.isEmpty,
                let notes = materialize(sequence[pitchIndex % sequence.count], step: step, previous: previous)
            {
                underlying = notes
            } else {
                switch lane.kind {
                case .notes: underlying = [value(.note)]
                case .chords: underlying = chord?.voicing ?? []
                case .arp:
                    let phrase = voicedSteps == nil ? arp : arpSequence(at: step)
                    underlying = [phrase[index % phrase.count]]
                case .bass:
                    let approach = value(.approach) != 0 && index > 0 && index == onsets.count - 1
                    let fifth = index > 0 && step % 4 != 0 && random < value(.fifth)
                    let pc = approach ? ((nextRoot ?? root) - 1).pc : (root + (fifth ? 7 : 0)).pc
                    let target = !approach && !fifth ? 33 + (pc - 33).pc : previous ?? 38
                    underlying = [nearest(pc: pc, to: target)]
                case .lead:
                    let repeatNote = !motif.isEmpty && random < value(.repetition) ? motif[index % motif.count] : nil
                    underlying = [lead(step, previous, pcs, repeatNote)]
                default: underlying = [drumNote]
                }
            }
            let stored = clip.unlinkedPitches?[step]
            let pitches = frozen ?? (cell.pitchPin == true ? override : nil) ?? stored ?? override ?? underlying
            // Generated alternatives are a layer over the fitted motif. Feeding a changed
            // note back into the contour would change unselected neighbours as well.
            let anchor = frozen != nil || cell.pitchPin == true || stored != nil ? pitches : underlying
            previous = anchor.first
            if let previous, lane.kind == .lead { result.motif.append(previous) }
            if !(clip.sequencePins ?? 0).has(step) { pitchIndex += 1 }
            let accent = step % 4 == 0 ? value(.accent) : 0
            let base = Expression(
                cell.velocity ?? (value(.velocity) + accent).clamped(1...127),
                cell.gate ?? value(.gate), cell.offset ?? value(.timing))
            let expression =
                clip.expressionFreeze?[step] ?? clip.heldExpression?[step]
                ?? feel.perform(base, cell: cell, step: step, stream: seed)
            let conflict = link == .interlock && kickOrDonor.has(step)
            let pinned = frozen != nil || cell.pitchPin == true
            let clash = pinned && !lane.isDrum && !pcs.isEmpty && pitches.contains { !pcs.contains($0.pc) }
            result.hits.append(
                Hit(step: step, notes: pitches, base: base, expression: expression, conflict: conflict, clash: clash))
        }
        return result
    }

    private func materialize(_ pitch: Pitch, step: Int, previous: Int?) -> [Int]? {
        guard let chord else { return pitch.notes(root: 48) }
        switch pitch {
        case .voiced(let index, let octave):
            let voices = voicedSteps?[step] ?? chord.voicing
            return [(voices[index % voices.count] + octave * 12).clamped(0...127)]
        case .chord(let inversion, let spread, let register):
            return Chord((chord.root + register * 12).chordRoot, chord.quality, inversion: inversion, spread: spread)
                .voicing
        case .fitted(let interval, let quality):
            let goal = (chord.root + interval).clamped(lane.kind == .arp ? 0...127 : range)
            if chord.quality == quality { return [goal] }
            if lane.kind == .bass { return [nearest(pc: chord.root.pc, to: goal)] }
            return [lead(step, previous, chord.pitchClasses, goal)]
        default: return pitch.notes(root: chord.root)
        }
    }

    private func value(_ c: Control) -> Int { clip.value(c, lane) }
    private var range: ClosedRange<Int> { min(value(.low), value(.high))...max(value(.low), value(.high)) }
    private func nearest(pc: Int, to target: Int) -> Int {
        range.filter { $0.pc == pc }.min { abs($0 - target) < abs($1 - target) } ?? target.clamped(range)
    }
    private func lead(_ step: Int, _ previous: Int?, _ pcs: [Int], _ repeatNote: Int?) -> Int {
        let height = (clip.curve ?? Curve(Contour.arch.points, bar, bar)).height(bar, step)
        let target =
            repeatNote.map(Double.init)
            ?? (Double(range.lowerBound) + Double(range.upperBound - range.lowerBound) * height)
        let stability = Double(value(.stability)) / 100
        let leap = Double(value(.leap)) / 100
        var best = Int(target.rounded()).clamped(range)
        var cost = Double.infinity
        for note in range {
            let member = pcs.contains(note.pc)
            guard member || scale.contains(note.pc) else { continue }
            let distance = Double(abs((previous ?? note) - note))
            let motion = (distance * 0.16 + max(0, distance - 5) * 0.9) * (1 - leap)
            let harmony = member ? 0 : (step % 4 == 0 ? 3.5 : 0.0) + stability * 3.3
            let score = abs(target - Double(note)) + motion + harmony
            if score < cost { cost = score; best = note }
        }
        return best
    }
    private func arpSequence(at step: Int) -> [Int] {
        var list = voicedSteps?[step] ?? chord?.voicing ?? [48, 52, 55]
        if value(.octaves) == 2 {
            let upper = list.map { $0 + 12 }.filter { $0 <= 127 }
            list = Array(Set(list + upper)).sorted()
        }
        switch Direction.allCases[value(.direction)] {
        case .up: return list
        case .down: return Array(list.reversed())
        case .bounce: return list + list.dropFirst().dropLast().reversed()
        case .shuffle:
            var gen = SplitMix(seed, "shuffle")
            return gen.shuffle(list)
        }
    }
}

// A value cache can be copied with the snapshot and used independently by a preview worker.
// Keys deliberately exclude monitor state, unrelated lanes and non-dependent harmony.
package struct Resolver: Sendable {
    private var cache: [String: [Lane: [(Input, ResolvedBar)]]] = [:]
    package private(set) var generated = 0
    package init() {}
    package mutating func resolve(_ p: Project, _ id: String, take: Int = 0) -> Resolution {
        let phrase = p.inherited(id)
        var chords: [Chord] = []
        for b in p.bars {
            let c = phrase.chord(b)
            let previous = chords.last?.voicing ?? phrase.chord(p.length - 1).voicing
            chords.append(c.autoVoiced(after: previous))
        }
        var parts: [Lane: [ResolvedBar]] = [:]
        var events: [Event] = []
        var muted = Set<Lane>()
        var newCache: [Lane: [(Input, ResolvedBar)]] = [:]
        generated = 0
        // Resolve donors first regardless of their visual order in the mixer.
        let strips =
            p.rack.filter { $0.track.role == .drums }
            + p.rack.filter { $0.track.role == .chords }
            + p.rack.filter { $0.track.role != .drums && $0.track.role != .chords }
        let drumTracks = strips.filter { $0.track.role == .drums }.map(\.track)
        for strip in strips {
            var feel = strip.feel
            if feel.evolve { feel.seed &+= UInt64(take) &* 0x9E3779B97F4A7C15 }
            for lane in strip.track.lanes {
                let part = phrase[lane]
                if phrase.muted(lane) { muted.insert(lane) }
                let link = part.rhythm ?? .none
                let drum = part.drumSource.flatMap { slot in drumTracks.first { $0.id == slot } } ?? drumTracks.first
                let donor = drum.flatMap { t in link.source.map { Lane(t, $0) } }
                var bars: [ResolvedBar] = []
                for b in p.bars {
                    let clip = phrase[lane, b]
                    let chord: Chord?
                    if lane.isDrum || lane.kind == .notes {
                        chord = nil
                    } else if part.follows || lane.kind == .chords {
                        let c = chords[b]
                        chord = lane.kind == .bass || lane.kind == .lead ? Chord(c.root, c.quality) : c
                    } else {
                        chord = Chord(48 + p.tonic, p.mode == .minor ? .minor : .major)
                    }
                    let needsNext = lane.kind == .bass && clip.value(.approach, lane) == 1 && part.follows
                    let motif = lane.kind == .lead && clip.value(.repetition, lane) > 0 ? bars.last?.motif ?? [] : []
                    var stream = SplitMix(p.seed, phrase.lineage, String(strip.seedID), lane.kind.rawValue, String(b))
                    var voiced: [Int: [Int]]?
                    if let source = part.voicingSource, lane.kind == .arp, part.follows,
                        let sourceBar = parts[Track(source, .chords).lane]?[b],
                        let first = sourceBar.tie?.notes ?? sourceBar.hits.first?.notes
                    {
                        // Before the first attack, anticipate its voicing. A silent source bar
                        // falls back to the project's voicing instead of losing the arp.
                        voiced = [:]
                        let hits = sourceBar.sounding(b)
                        var current = hits.first?.notes ?? first
                        for i in 0..<16 {
                            if let change = hits.first(where: { $0.step == i }) { current = change.notes }
                            voiced?[i] = current
                        }
                    }
                    let input = Input(
                        clip: clip, seed: clip.seed ?? stream.next(), feel: feel, bar: b, lane: lane,
                        drumNote: lane.isDrum ? strip.mapping[lane.index] : 0,
                        kickOrDonor: donor.flatMap { parts[$0]?[b].mask } ?? 0, voicedSteps: voiced,
                        link: link, half: part.half == true, chord: chord,
                        nextRoot: needsNext ? chords[(b + 1) % p.length].root : nil,
                        scale: lane.kind == .lead ? p.scale : [], motif: motif)
                    let result: ResolvedBar
                    if let old = cache[id]?[lane], old.indices.contains(b), old[b].0 == input {
                        result = old[b].1
                    } else {
                        result = input.generate()
                        generated += 1
                    }
                    newCache[lane, default: []].append((input, result))
                    var bar = result
                    if !lane.isDrum { bar.resolveTie(bars.last?.tie, bar: b, clip: clip, length: p.length) }
                    bars.append(bar)
                }
                parts[lane] = bars
                events += Self.timed(bars, lane: lane, swing: p.swing, feel: feel)
            }
        }
        cache[id] = newCache
        events.sort(by: Event.ordered)
        return Resolution(
            phrase: phrase, chords: chords, parts: parts, events: events,
            audible: events.filter { !muted.contains($0.address.lane) })
    }

    private static func timed(_ bars: [ResolvedBar], lane: Lane, swing: Double, feel: Feel) -> [Event] {
        let length = bars.count * barTicks
        var events: [Event] = []
        var next = length
        // Walk backwards so an early first attack in the next bar can trim this bar's tail.
        for (b, bar) in bars.enumerated().reversed() {
            if let tie = bar.tie, tie.bar < b { continue }
            next = min(next, ((bar.tie?.lastBar ?? b) + 1) * barTicks)
            for hit in bar.sounding(b).reversed() {
                let nominal = b * barTicks + hit.step * stepTicks
                let start = max(
                    0, min(next - 1, nominal + feel.delay(hit.step, global: swing) + hit.expression.offset))
                let gate = bar.tie?.step == hit.step ? 100 : hit.expression.gate
                let duration = max(1, ((next - start) * gate + 50) / 100)
                for (voice, note) in hit.notes.enumerated() {
                    events.append(
                        Event(
                            address: Address(lane, b, hit.step, voice), note: note,
                            velocity: hit.expression.velocity, tick: start, duration: duration))
                }
                next = start
            }
        }
        return events
    }
}
extension Project {
    package func resolve(_ id: String = "A") -> Resolution {
        var r = Resolver()
        return r.resolve(self, id)
    }
}
