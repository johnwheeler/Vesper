import Foundation

package enum MusicError: LocalizedError, Equatable {
    case blocked(String)
    package var errorDescription: String? {
        switch self {
        case .blocked(let text): text
        }
    }
}

package enum LinkChoice: String, CaseIterable, Sendable {
    case keep = "Keep Current", restore = "Restore Authored"
}

extension Clip {
    mutating func capture(_ source: ResolvedBar, from clip: Clip, lane: Lane, chord: Chord) {
        guard !lane.isDrum else { return }
        let pinned = source.hits.filter { clip.cells[$0.step]?.pitchPin == true || clip.pitchFreeze?[$0.step] != nil }
            .reduce(0) { $0 | $1.step.bit }
        let eligible = source.hits.filter {
            clip.cells[$0.step]?.pitchPin != true && clip.pitchFreeze?[$0.step] == nil
        }
        guard !eligible.isEmpty else { return }
        let customized = eligible.contains { (clip.cells[$0.step]?.pitch ?? .automatic) != .automatic }
        if !customized && clip.sequence?.isEmpty == false && (clip.sequencePins ?? 0) == pinned { return }
        if lane.kind == .chords && !customized { return }
        sequence = eligible.map { hit in
            if lane.kind == .notes { return .absolute(hit.notes) }
            if let stored = clip.cells[hit.step]?.pitch, stored != .automatic { return stored }
            if hit.notes.count > 1 { return .chord(inversion: chord.inversion, spread: chord.spread, register: 0) }
            if lane.kind == .arp, let i = chord.voicing.firstIndex(where: { $0.pc == hit.notes[0].pc }) {
                return .voiced(index: i, octave: (hit.notes[0] - chord.voicing[i]) / 12)
            }
            return .fitted(interval: hit.notes[0] - chord.root, quality: chord.quality)
        }
        sequencePins = pinned
        sequenceHarmony = lane.kind == .notes ? nil : [chord.root.pc] + chord.quality.intervals
        for h in eligible where clip.cells[h.step]?.pitch != nil { cells[h.step, default: Cell()].pitch = .automatic }
    }
    // Editing disjoint steps or entering MIDI shouldn't slide a melody along
    // its pitch sequence. Keep existing attacks at their original steps, without
    // pinning them or losing their relationship to future harmony edits.
    mutating func keepNeighbours(of steps: Positions, lane: Lane, bar: Int, in r: Resolution, project: Project) {
        guard !lane.isDrum, steps.count < 16 else { return }
        let clip = r.phrase[lane, bar]
        let chord =
            r.phrase[lane].follows || lane.kind == .chords
            ? r.chords[bar]
            : Chord(48 + project.tonic, project.mode == .minor ? .minor : .major)
        for h in r[lane, bar].hits where !steps.contains(h.step) {
            if clip.pitchFreeze?[h.step] != nil || clip.unlinkedPitches?[h.step] != nil
                || (clip.cells[h.step]?.pitch ?? .automatic) != .automatic
            {
                continue
            }
            let held: Pitch
            switch lane.kind {
            case .notes: held = .absolute(h.notes)
            case .arp:
                let voices = r.arpVoices(lane, bar: bar, step: h.step, otherwise: chord)
                if let i = voices.firstIndex(where: { $0.pc == h.notes[0].pc }),
                    abs(h.notes[0] - voices[i]) <= 24
                {
                    held = .voiced(index: i, octave: (h.notes[0] - voices[i]) / 12)
                } else {
                    held = .absolute(h.notes)
                }
            case .bass, .lead: held = .fitted(interval: h.notes[0] - chord.root, quality: chord.quality)
            default: continue
            }
            cells[h.step, default: Cell()].pitch = held
        }
    }
    // Pinning a displaced bass attack consumes its source once. Otherwise a velocity edit
    // would turn one moved attack into two, creating a new collision on the next resolve.
    mutating func reserve(_ step: Int, from rendered: ResolvedBar) {
        if let origin = rendered.movedFrom[step] { cells[origin, default: Cell()].on = false }
    }
    mutating func freeze(_ dim: EditDimension, from bar: ResolvedBar, lock: Bool) {
        switch dim {
        case .rhythm:
            rhythmFreeze = lock ? bar.mask : -1
            heldMask = lock ? nil : bar.mask
        case .pitch:
            let table = Dictionary(uniqueKeysWithValues: bar.hits.map { ($0.step, $0.notes) })
            pitchFreeze = lock ? table.merging([16: []]) { a, _ in a } : [:]
            heldPitches = lock ? nil : table
        case .expression:
            let table = Dictionary(uniqueKeysWithValues: bar.hits.map { ($0.step, $0.expression) })
            expressionFreeze = lock ? table.merging([16: Expression()]) { a, _ in a } : [:]
            heldExpression = lock ? nil : table
        default: break
        }
    }
    package mutating func releaseHolds() {
        heldMask = nil; heldPitches = nil; heldExpression = nil
    }
    // Hold the last heard note for the unlock itself. The next composition edit
    // discards the hold and lets Harmony drive this address again.
    mutating func releasePitch(_ step: Int, hit: Hit?, source: Cell?) {
        guard source?.pitchPin == true else { return }
        cells[step, default: Cell()].pitchPin = false
        cells[step, default: Cell()].pitch = .automatic
        if let hit {
            if heldPitches == nil { heldPitches = [:] }
            heldPitches?[step] = hit.notes
        }
    }
}

// All edits take a resolved snapshot. They mutate sparse local fields and never write back
// the complete inherited phrase. Generators use the same eligibility rules as the editor.
extension Project {
    package mutating func expireHolds() {
        for key in phrases.keys {
            guard var local = phrases[key] else { continue }
            var changed = false
            for lane in lanes {
                for (b, var c) in local[lane].bars
                where c.heldMask != nil || c.heldPitches != nil || c.heldExpression != nil {
                    c.releaseHolds(); local[lane, b] = c; changed = true
                }
            }
            if changed { phrases[key] = local }
        }
    }
    package mutating func setKey(_ newTonic: Int, _ newMode: Mode) {
        let diff = (newTonic - tonic + 6).pc - 6
        for id in phrases.keys {
            for bar in bars {
                guard let current = phrases[id]?.harmony[bar] else { continue }
                if current.locked == true { continue }
                if let root = current.root {
                    let degree = scale.firstIndex(of: root.pc)
                    var next = root + diff
                    if mode != newMode, let degree {
                        next += newMode.degrees[degree] - mode.degrees[degree]
                        if let quality = current.quality,
                            [.minor, .major, .diminished, .min7, .maj7, .seventh, .min9, .maj9].contains(quality)
                        {
                            let extended = quality.intervals.count
                            let i = (degree + (newMode == .minor ? 5 : 0)) % 7
                            let triad: [Quality] = [.major, .minor, .minor, .major, .major, .minor, .diminished]
                            let seventh: [Quality] = [.maj7, .min7, .min7, .maj7, .seventh, .min7, .diminished]
                            let ninth: [Quality] = [.maj9, .min9, .min9, .maj9, .seventh, .min9, .diminished]
                            phrases[id]?.harmony[bar]?.quality =
                                (extended == 3 ? triad : extended == 4 ? seventh : ninth)[i]
                        }
                    }
                    if next < 12 { next += 12 }
                    if next > 95 { next -= 12 }
                    phrases[id]?.harmony[bar]?.root = next
                }
            }
        }
        tonic = newTonic; mode = newMode
    }

    package mutating func lock(_ scope: Scope, _ dim: EditDimension, _ enabled: Bool, whole: Bool = false) {
        let r = resolve(scope.id)
        var local = phrases[scope.id]!
        for b in scope.bars {
            if scope.isHarmony {
                if enabled {
                    var chord = r.chords[b]; chord.auto = false
                    local.harmony[b] = Harmony(chord)
                }
                local.harmony[b, default: Harmony()].locked = enabled
                continue
            }
            for lane in scope.lanes {
                let source = r[lane, b]
                var patch = local[lane, b]
                let dimensions: [EditDimension] = whole ? [.rhythm, .pitch, .expression] : [dim]
                for property in dimensions {
                    if let steps = scope.steps {
                        for i in steps {
                            if enabled { patch.reserve(i, from: source) }
                            let hit = source[i]
                            if property == .pitch && !enabled {
                                patch.releasePitch(i, hit: hit, source: r.phrase[lane, b].cells[i])
                                continue
                            }
                            var cell = patch.cells[i] ?? Cell()
                            switch property {
                            case .rhythm:
                                cell.fixed = enabled
                                if enabled { cell.on = hit != nil }
                            case .pitch:
                                if let hit {
                                    cell.pitchPin = true; cell.pitch = .absolute(hit.notes); cell.on = true
                                }
                            case .expression:
                                if let hit {
                                    cell.velocityPin = enabled; cell.gatePin = enabled; cell.offsetPin = enabled
                                    if enabled {
                                        cell.on = true
                                        cell.velocity = hit.expression.velocity
                                        cell.offset = hit.expression.offset
                                        cell.gate = hit.expression.gate
                                    }
                                }
                            default: break
                            }
                            patch.cells[i] = cell
                        }
                    } else {
                        patch.freeze(property, from: source, lock: enabled)
                    }
                }
                local[lane, b] = patch
            }
        }
        phrases[scope.id] = local
    }
    package mutating func unpin(_ scope: Scope) {
        guard let steps = scope.steps else { return }
        let r = resolve(scope.id)
        var local = phrases[scope.id]!
        for lane in scope.lanes {
            for b in scope.bars {
                var patch = local[lane, b]
                for i in steps {
                    let source = r.phrase[lane, b].cells[i]
                    guard source?.pinned == true else { continue }
                    patch.releasePitch(i, hit: r[lane, b][i], source: source)
                    patch.cells[i, default: Cell()].unpin()
                    if patch.heldMask == nil { patch.heldMask = r[lane, b].mask }
                }
                local[lane, b] = patch
            }
        }
        phrases[scope.id] = local
    }
    package mutating func editEvent(
        _ address: Address, in id: String, pitch: Pitch? = nil,
        velocity: Int? = nil, gate: Int? = nil, offset: Int? = nil
    ) throws {
        let r = resolve(id), lane = address.lane, b = address.bar, step = address.step
        guard let hit = r[lane, b][step] else { throw MusicError.blocked("Add an onset before editing the event.") }
        let source = r.phrase[lane, b]
        var c = phrases[id]![lane, b]
        c.reserve(step, from: r[lane, b])
        var cell = c.cells[step] ?? Cell()
        cell.on = true
        if let pitch {
            cell.pitch = pitch; cell.pitchPin = pitch != .automatic
            if source.pitchLocked {
                c.pitchFreeze = source.pitchFreeze
                if case .relative = pitch {
                    c.pitchFreeze?[step] = nil
                } else {
                    c.pitchFreeze?[step] = pitch.notes(root: r.chords[b].root)
                }
            }
        }
        var exp = hit.expression
        if let velocity {
            exp.velocity = velocity.clamped(1...127); cell.velocity = exp.velocity; cell.velocityPin = true
        }
        if let gate { exp.gate = gate.clamped(5...100); cell.gate = exp.gate; cell.gatePin = true }
        if let offset { exp.offset = offset.clamped(-60...60); cell.offset = exp.offset; cell.offsetPin = true }
        if source.expressionLocked {
            c.expressionFreeze = source.expressionFreeze
            c.expressionFreeze?[step] = exp
        }
        c.cells[step] = cell
        phrases[id]![lane, b] = c
    }
    package mutating func paint(_ scope: Scope, on: Bool) throws {
        guard let steps = scope.steps else { return }
        let r = resolve(scope.id)
        var local = phrases[scope.id]!
        for lane in scope.lanes {
            for b in scope.bars {
                let source = r.phrase[lane, b]
                guard !source.rhythmLocked else {
                    throw MusicError.blocked("Rhythm is locked in bar \(b+1). Unlock it to paint.")
                }
                var clip = local[lane, b]
                if steps.isContiguous && lane.kind != .notes {
                    clip.capture(r[lane, b], from: source, lane: lane, chord: r.chords[b])
                } else {
                    clip.keepNeighbours(of: steps, lane: lane, bar: b, in: r, project: self)
                }
                for i in steps {
                    clip.reserve(i, from: r[lane, b])
                    clip.cells[i, default: Cell()].on = on
                    if !on, source.cells[i]?.tieBars != nil { clip.cells[i, default: Cell()].tieBars = 0 }
                    clip.cells[i, default: Cell()].fixed = true
                }
                local[lane, b] = clip
            }
        }
        phrases[scope.id] = local
    }
    package mutating func apply(_ pattern: StartPattern, _ scope: Scope) throws {
        let r = resolve(scope.id)
        var local = phrases[scope.id]!
        var changed = false
        for lane in scope.lanes where StartPattern.choices(lane.track).contains(pattern) {
            for b in scope.bars {
                let source = r.phrase[lane, b]
                if source.rhythmLocked { continue }
                var clip = local[lane, b]
                clip.capture(r[lane, b], from: source, lane: lane, chord: r.chords[b])
                clip.pattern = pattern.steps(lane)
                for (i, cell) in source.cells where cell.on != nil && !cell.pinned {
                    clip.cells[i, default: Cell()].on = clip.pattern!.has(i)
                }
                if lane.kind == .arp { clip.controls["rate"] = pattern == .eighths ? 2 : 1 }
                if [.sustain, .hold].contains(pattern) { clip.controls["gate"] = 98 }
                if pattern == .stab { clip.controls["gate"] = 30 }
                if pattern == .offbeat { clip.controls["gate"] = lane.gate }
                local[lane, b] = clip; changed = true
            }
        }
        guard changed else { throw MusicError.blocked("Unlock rhythm to change the starting pattern.") }
        phrases[scope.id] = local
    }
    package mutating func borrowRhythm(
        _ link: RhythmLink, to lane: Lane, in id: String,
        replace: Bool = false, removal: LinkChoice = .restore, source: Track? = nil
    ) throws {
        guard RhythmLink.supported(lane).contains(link) || (link == .none && !RhythmLink.supported(lane).isEmpty)
        else {
            throw MusicError.blocked("This rhythm link isn’t supported.")
        }
        let r = resolve(id)
        let old = r.phrase[lane].rhythm ?? .none
        let current = r.phrase[lane].drumSource
        let donor = source ?? tracks.first { $0.id == current } ?? tracks.first { $0.role == .drums }
        if link != .none && (donor?.role != .drums || !tracks.contains(where: { $0 == donor })) {
            throw MusicError.blocked("Add a drum track to provide a rhythm.")
        }
        if old != .none && link != .none && (old != link || current != donor?.id) && !replace {
            throw MusicError.blocked("Replace the current rhythm link first.")
        }
        if link == .none && removal == .keep {
            for b in bars {
                let result = r[lane, b]
                var clip = phrases[id]![lane, b]
                clip.pattern = result.mask
                for i in 0..<16 where r.phrase[lane, b].cells[i]?.on != nil {
                    clip.cells[i, default: Cell()].on = result.mask.has(i)
                }
                phrases[id]![lane, b] = clip
            }
            if r.phrase[lane].half == true { phrases[id]![lane].half = false }
        }
        phrases[id]![lane].rhythm = link
        phrases[id]![lane].drumSource = link == .none ? nil : donor?.id
    }
    package mutating func followHarmony(
        _ enabled: Bool, lane: Lane, in id: String, removal: LinkChoice = .restore, source: Track? = nil
    )
        throws
    {
        guard [.bass, .lead, .arp].contains(lane.kind) else {
            throw MusicError.blocked("This track has no harmonic link.")
        }
        if let source, !enabled || lane.kind != .arp || source.role != .chords || !tracks.contains(source) {
            throw MusicError.blocked("Choose a chord track as the arp’s voicing source.")
        }
        let r = resolve(id)
        for b in bars {
            if !enabled && removal == .keep {
                phrases[id]![lane, b].unlinkedPitches = Dictionary(
                    uniqueKeysWithValues: r[lane, b].hits.map { ($0.step, $0.notes) })
            } else {
                phrases[id]![lane, b].unlinkedPitches = [:]
            }
        }
        phrases[id]![lane].harmonic = enabled
        phrases[id]![lane].voicingSource = source?.id
    }
    package mutating func repeatFragment(_ scope: Scope, to destination: Int) throws {
        guard let lane = scope.lanes.first, let steps = scope.steps, scope.bars.count == 1 else {
            throw MusicError.blocked("Select steps in one bar before repeating a fragment.")
        }
        let r = resolve(scope.id)
        let target = r.phrase[lane, destination]
        guard !target.rhythmLocked && !target.pitchLocked && !target.expressionLocked else {
            throw MusicError.blocked("Unlock the destination bar first.")
        }
        var clip = phrases[scope.id]![lane, destination]
        for i in steps {
            var cell = Cell()
            cell.fixed = true
            if let h = r[lane, scope.bars.lowerBound][i] {
                cell.on = true; cell.pitch = .absolute(h.notes); cell.pitchPin = true
                cell.gate = h.expression.gate; cell.velocity = h.expression.velocity;
                cell.offset = h.expression.offset
                cell.gatePin = true; cell.velocityPin = true; cell.offsetPin = true
            } else {
                cell.on = false
            }
            clip.cells[i] = cell
        }
        phrases[scope.id]![lane, destination] = clip
    }
}
extension Project {
    package mutating func enterNote(_ note: Int, in scope: Scope, stack: Bool) throws {
        guard let lane = scope.lanes.first, lane.kind == .notes, let steps = scope.steps, (0...127).contains(note)
        else { throw MusicError.blocked("Select Free MIDI steps to enter notes.") }
        let r = resolve(scope.id)
        var local = phrases[scope.id]!
        for b in scope.bars {
            let source = r.phrase[lane, b]
            guard !source.pitchLocked else { throw MusicError.blocked("Unlock pitch to edit the notes.") }
            if steps.contains(where: { r[lane, b][$0] == nil }) {
                local[lane, b].keepNeighbours(of: steps, lane: lane, bar: b, in: r, project: self)
            }
            for i in steps {
                let old = r[lane, b][i]?.notes ?? []
                var list = stack ? old : []
                if list.contains(note) && list.count > 1 {
                    list.removeAll { $0 == note }
                } else if !list.contains(note) {
                    list.append(note)
                }
                guard list.count <= 8 else { throw MusicError.blocked("A step can play up to eight notes.") }
                if source.rhythmLocked && old.isEmpty { throw MusicError.blocked("Unlock rhythm to add an attack.") }
                var cell = local[lane, b].cells[i] ?? Cell()
                cell.on = true
                cell.pitch = .absolute(list.sorted())
                cell.pitchPin = true
                local[lane, b].cells[i] = cell
            }
        }
        phrases[scope.id] = local
    }
}
