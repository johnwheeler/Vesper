import Foundation

extension Explorer {
    private static let rhythmIdeas: [(String, Int)] = [
        ("Push", mask([1, 4, 7, 10, 13, 15])), ("Offbeat", mask([3, 7, 11, 15])),
        ("Space", mask([1, 7, 12])), ("Skips", mask([1, 3, 6, 9, 11, 14, 16])),
        ("Pickup", mask([4, 5, 8, 11, 13, 16])), ("Backbeat", mask([5, 13])),
        ("Sixes", mask([1, 4, 7, 9, 12, 15])), ("Broken", mask([1, 4, 6, 10, 12, 14])),
        ("Rolling", mask([1, 3, 4, 6, 8, 9, 11, 12, 14, 16])), ("Train", mask([1, 5, 9, 13])),
        ("Parallel", mask([1, 3, 5, 7, 9, 11, 13, 15])), ("Sparse", mask([1, 11])),
    ]
    private static let pitchIdeas = ["Lift", "Fall", "Turn", "Fold", "Answer", "Arc", "Reach", "Echo"]
    private static let feelIdeas = [
        "Pulse", "Soft touch", "Ahead", "Laid back", "Legato", "Staccato", "Crescendo", "Ripple",
    ]
    func parts(_ bank: Int, _ amount: Int) -> [Option] {
        var list: [Option] = []
        let positions = scope.steps ?? Positions(0...15)
        var permitted: [Address] = []
        for lane in scope.lanes {
            let part = original.phrase[lane]
            if dimension == .rhythm && (part.rhythm ?? .none) != .none && part.rhythm != .interlock { continue }
            for bar in scope.bars {
                let clip = original.phrase[lane, bar]
                if clip.locked(dimension) { continue }
                let keys = positions.filter { i in
                    let cell = clip.cells[i] ?? Cell()
                    switch dimension {
                    case .rhythm: return !cell.pinned
                    case .pitch: return !lane.isDrum && cell.pitchPin != true && original[lane, bar][i] != nil
                    case .expression:
                        return original[lane, bar][i] != nil
                            && (cell.velocityPin != true || cell.offsetPin != true || cell.gatePin != true)
                    default: return false
                    }
                }
                permitted += keys.map { Address(lane, bar, $0) }
            }
        }
        if permitted.isEmpty { return [] }
        for index in 0..<24 {
            if Task.isCancelled { break }
            var local = snapshot.phrases[scope.id]!
            // Rank addresses independently. Traversing another lane never advances this lane's random stream.
            let priority = permitted.map { address -> (UInt64, Address) in
                var gen = rng(bank, index, address.lane, address.bar)
                gen.state &+= UInt64(address.step + 1) &* 0x94d049bb133111eb
                return (gen.next(), address)
            }.sorted { $0.0 < $1.0 }
            let selection = Set(priority.prefix((priority.count * amount + 99) / 100).map(\.1))
            let choice = index + bank * 5
            for lane in scope.lanes {
                for b in scope.bars {
                    let source = original.phrase[lane, b]
                    let current = original[lane, b]
                    let chord =
                        original.phrase[lane].follows || lane.kind == .chords
                        ? original.chords[b]
                        : Chord(48 + snapshot.tonic, snapshot.mode == .minor ? .minor : .major)
                    let chosen = positions.filter { selection.contains(Address(lane, b, $0)) }
                    guard !chosen.isEmpty else { continue }
                    var patch = local[lane, b]
                    // Auditioning one property must not release a different property.
                    // In particular, pitch choices always keep the heard attack mask.
                    switch dimension {
                    case .rhythm: patch.heldMask = nil
                    case .pitch: patch.heldPitches = nil
                    case .expression: patch.heldExpression = nil
                    default: break
                    }
                    var gen = rng(bank, index, lane, b)
                    if dimension == .rhythm {
                        if let steps = scope.steps, !steps.isContiguous || lane.kind == .notes {
                            patch.keepNeighbours(of: steps, lane: lane, bar: b, in: original, project: snapshot)
                        } else {
                            patch.capture(current, from: source, lane: lane, chord: chord)
                        }
                        let templates = Self.rhythmIdeas
                        let use = templates[(choice + (scope.lanes.count > 1 ? lane.index * 3 : 0)) % templates.count]
                        let shift = bank == 0 && index < templates.count ? 0 : gen.draw(16)
                        let generated = generatedMask(lane, bar: b, index: index, bank: bank)
                        for step in chosen {
                            var on = use.1.has((step + shift) % 16)
                            if index >= templates.count { on = gen.draw(100) < [25, 35, 45, 55, 65, 75][index % 6] }
                            if let generated { on = generated.has(step) }
                            if source.authored.has(step) != on { patch.cells[step, default: Cell()].on = on }
                        }
                    } else if dimension == .pitch {
                        for step in chosen {
                            guard let hit = current[step] else { continue }
                            let voices =
                                lane.kind == .arp
                                ? original.arpVoices(lane, bar: b, step: step, otherwise: chord) : []
                            let pitches = alternatePitch(
                                hit: hit, bar: current, clip: source, chord: chord, lane: lane, voices: voices,
                                choice: choice, noise: gen.draw(7) - 3)
                            if hit.notes == pitches && generator != .smooth && generator != .wide { continue }
                            let pitch: Pitch
                            if lane.kind == .notes {
                                pitch = .absolute(pitches)
                            } else if lane.kind == .chords && generator != .explore {
                                let previous = original.chords[(b + snapshot.length - 1) % snapshot.length].voicing
                                let c = voicing(chord, after: previous, choice: choice)
                                pitch = .chord(
                                    inversion: c.inversion, spread: c.spread, register: (c.root - chord.root) / 12)
                            } else if lane.kind == .chords {
                                let count = chord.quality.intervals.count
                                pitch = .chord(
                                    inversion: (choice + 1) % count, spread: (choice / count) % 2 == 1,
                                    register: choice >= 2 * count ? (choice % 2 == 0 ? 1 : -1) : 0)
                            } else if lane.kind == .arp,
                                let voice = voices.firstIndex(where: { $0.pc == pitches[0].pc }),
                                abs(pitches[0] - voices[voice]) <= 24
                            {
                                pitch = .voiced(index: voice, octave: (pitches[0] - voices[voice]) / 12)
                            } else {
                                pitch = .fitted(interval: pitches[0] - chord.root, quality: chord.quality)
                            }
                            patch.cells[step, default: Cell()].pitch = pitch
                            if source.unlinkedPitches?[step] != nil {
                                if patch.unlinkedPitches == nil { patch.unlinkedPitches = source.unlinkedPitches }
                                patch.unlinkedPitches?[step] = pitches
                            }
                        }
                    } else if dimension == .expression {
                        for step in chosen {
                            guard let hit = current[step] else { continue }
                            let old = source.cells[step] ?? Cell()
                            let expr = hit.base
                            var cell = patch.cells[step] ?? Cell()
                            let initial = [
                                step % 4 == 0 ? 17 : -12, -22, 4, -4, 2, 6, step * 3 - 23, step % 3 == 0 ? 14 : -9,
                            ][choice % 8]
                            let offset = [0, 3, -17, 18, 0, 0, 0, step % 2 == 0 ? 0 : 8][choice % 8]
                            let gate = [2, -7, -6, 3, 24, -30, 5, -4][choice % 8]
                            let (base, timing, diff) = expressionChanges(
                                choice: choice, bar: b, step: step, original: (initial, offset, gate))
                            if old.velocityPin != true {
                                cell.velocity = (expr.velocity + base + gen.draw(9) - 4).clamped(1...127)
                            }
                            if old.gatePin != true {
                                cell.gate = (expr.gate + diff + gen.draw(7) - 3).clamped(5...100)
                            }
                            if old.offsetPin != true {
                                cell.offset = (expr.offset + timing + gen.draw(7) - 3).clamped(-60...60)
                            }
                            patch.cells[step] = cell
                        }
                    }
                    local[lane, b] = patch
                }
            }
            let name: String
            switch dimension {
            case .rhythm: name = Self.rhythmIdeas[choice % Self.rhythmIdeas.count].0
            case .pitch: name = Self.pitchIdeas[choice % 8]
            default: name = Self.feelIdeas[choice % 8]
            }
            list.append((local, generator == .explore ? name : "\(generator.rawValue) \(bank * 8 + index + 1)", ""))
        }
        return list
    }
    private func alternatePitch(
        hit: Hit, bar: ResolvedBar, clip: Clip, chord: Chord, lane: Lane, voices: [Int], choice: Int, noise: Int
    ) -> [Int] {
        if lane.kind == .notes {
            // Free MIDI keeps chord shapes together. Only the explicit Pentatonic
            // generator quantizes individual voices to the project's key.
            let root = hit.notes.min() ?? 60
            let shift: Int
            switch generator {
            case .motif:
                shift = motifTarget(hit, in: bar, choice: choice, noise: noise) - root
            case .answering:
                let roots = bar.hits.compactMap { $0.notes.min() }
                let axis = (roots.min() ?? root) + (roots.max() ?? root)
                shift = axis - root * 2 + (choice % 9 - 4) * 2 + (choice >= 9 ? noise : 0)
            default:
                shift = [2, -2, 5, -5, 7, -7, 12, -12][choice % 8] + (choice >= 8 ? noise : 0)
            }
            let bounded = shift.clamped((-root)...(127 - (hit.notes.max() ?? root)))
            let shifted = hit.notes.sorted().map { $0 + bounded }
            guard generator == .pentatonic else { return shifted }
            let tones = pentatonicRange(0...127)
            var first = 0
            return shifted.enumerated().map { voice, target in
                // Keep space for each remaining voice, even near MIDI note 127.
                let last = tones.count - (shifted.count - voice)
                let best = (first...last).min { abs(tones[$0] - target) < abs(tones[$1] - target) }!
                first = best + 1
                return tones[best]
            }
        }
        if lane.kind == .chords {
            var chord = chord
            let size = chord.quality.intervals.count
            chord.inversion = (choice + 1) % size
            chord.spread = (choice / size) % 2 == 1
            if choice >= 2 * size { chord.root = (chord.root + (choice % 2 == 0 ? 12 : -12)).chordRoot }
            return chord.voicing
        }
        let low = lane.kind == .arp ? 24 : clip.value(.low, lane)
        let high = lane.kind == .arp ? 99 : clip.value(.high, lane)
        let options: [Int]
        if generator == .pentatonic {
            options = pentatonicRange(min(low, high)...max(low, high))
        } else if lane.kind == .arp {
            options = (voices + voices.map { $0 + 12 }).filter { $0 >= low && $0 <= high }.sorted()
        } else {
            let pcs =
                lane.kind == .bass || hit.step % 4 == 0
                ? chord.pitchClasses : Array(Set(snapshot.scale + chord.pitchClasses))
            options = (min(low, high)...max(low, high)).filter { pcs.contains($0.pc) }
        }
        guard !options.isEmpty else { return hit.notes }
        let note = hit.notes[0]
        let center = (low + high) / 2
        let mirror = bar.hits.reversed().first { $0.step <= 15 - hit.step }?.notes.first ?? center
        let distances = [
            3, -3, hit.step % 2 == 0 ? 5 : -5, (center - note) * 2, mirror - note, 11 - abs(hit.step - 8) * 2, 7, -7,
        ]
        var target = note + distances[choice % 8] + (choice < 8 ? 0 : noise * 2)
        if generator == .motif {
            target = motifTarget(hit, in: bar, choice: choice, noise: noise)
        } else if generator == .answering {
            target = center * 2 - note + (choice % 9 - 4) * 2 + noise
        }
        return [options.filter { $0 != note }.min { abs($0 - target) < abs($1 - target) } ?? options[0]]
    }
    private func pentatonicRange(_ range: ClosedRange<Int>) -> [Int] {
        let tones = (snapshot.mode == .major ? [0, 2, 4, 7, 9] : [0, 3, 5, 7, 10]).map { ($0 + snapshot.tonic).pc }
        return range.filter { tones.contains($0.pc) }
    }
    private func motifTarget(_ hit: Hit, in bar: ResolvedBar, choice: Int, noise: Int) -> Int {
        let index = bar.hits.firstIndex { $0.step == hit.step } ?? 0
        let figures = [[0, 2, 4, 2], [0, 5, 3], [7, 4, 2, 0], [0, -3, 4, 0, 7]]
        let motif = figures[choice % figures.count]
        let start = (bar.hits.first?.notes.min() ?? 60) + ((choice / 4) % 7 - 3) * 2
        return start + motif[index % motif.count] + (index == bar.hits.count - 1 ? noise : 0)
    }
    func describe(_ r: Resolution, _ title: String, _ summary: String) -> (String, String) {
        let addresses = scope.lanes.flatMap { lane in scope.bars.map { (lane, $0) } }
        let previous = addresses.flatMap { original[$0.0, $0.1].hits }
        let after = addresses.flatMap { r[$0.0, $0.1].hits }
        let diff = after.count - previous.count
        switch dimension {
        case .rhythm:
            let caption =
                diff == 0
                ? "Same count · new steps"
                : "\(abs(diff)) \(diff>0 ? "more" : "fewer") \(abs(diff)==1 ? "attack" : "attacks")"
            return (title, caption)
        case .pitch:
            let changed = zip(previous, after).filter { $0.notes != $1.notes }
            let movement = changed.compactMap { pair -> Int? in
                guard let a = pair.0.notes.first, let b = pair.1.notes.first else { return nil }
                return b - a
            }
            let rises = movement.filter { $0 > 0 }.count
            let falls = movement.filter { $0 < 0 }.count
            let shape =
                rises == 0 && falls == 0
                ? "New voicing"
                : (falls == 0 ? "\(rises) up" : rises == 0 ? "\(falls) down" : "\(rises) up, \(falls) down")
            return (title, shape + " · same rhythm")
        default:
            let mean = after.reduce(0) { $0 + $1.expression.velocity } / max(1, after.count)
            let gate = after.reduce(0) { $0 + $1.expression.gate } / max(1, after.count)
            return (title, "Vel \(mean) · gate \(gate)%")
        }
    }
}
