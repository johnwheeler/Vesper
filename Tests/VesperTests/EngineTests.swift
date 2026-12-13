import Testing
import Foundation
@testable import Composition

@Test func fourBarFixture() {
    var p = Project.fourBarFixture
    let r = p.resolve()
    #expect(r.chords.map(\.name) == ["Dm9", "B♭maj7", "Fmaj7", "C7"])
    #expect(r[.lead, 0].hits.flatMap(\.notes) == [62, 65, 69, 72, 69])
    for b in p.bars {
        #expect(r[.bass, b].mask == mask([2, 4, 7, 10, 12, 15]))
        #expect(Set(r[.bass, b].hits.flatMap(\.notes)) == [[38], [34], [41], [36]][b])
        #expect(r[.chords, b].mask == mask([3, 7, 11, 15]))
    }
    #expect(r.events.allSatisfy { $0.velocity == 96 && $0.tick % 240 == 0 })
    p.phrases["A"]![.kick, 0].pattern = mask([1, 5, 13])
    let moved = p.resolve()
    #expect(moved[.bass, 0].mask == mask([2, 4, 7, 9, 12, 15]))
    p.phrases["A"]!.harmony[3] = Harmony(Chord(45, .seventh))
    let changed = p.resolve()
    #expect(changed[.bass, 3].hits.first?.notes == [33])
    #expect(changed[.chords, 3].hits.first?.notes == [45, 49, 52, 55])
    #expect(changed[.arp, 3].hits.first?.notes == [45])
    p.phrases["A"]!.harmony[3]?.inversion = 1
    let inverted = p.resolve()
    #expect(inverted[.arp, 3].hits.first?.notes == [49])
    #expect(inverted[.bass, 3] == changed[.bass, 3])
}

@Test func interlockAndCache() {
    #expect(Rhythm.interlock(65535, kick: 65535).dropped == 65535)
    #expect(Rhythm.interlock(mask([1, 2, 16]), kick: mask([1, 16])).mask == mask([2, 3, 4]))
    #expect(Rhythm.interlock(mask([1, 2, 16]), kick: mask([1, 16]), fixed: mask([1, 3])).mask == mask([1, 2, 4]))
    var resolver = Resolver()
    var p = Project.fourBarFixture
    let a = resolver.resolve(p, "A")
    p.phrases["A"]![.closed, 1].pattern = 0
    let b = resolver.resolve(p, "A")
    #expect(resolver.generated == 1)
    #expect(a.parts[.bass] == b.parts[.bass])
    #expect(a.parts[.lead] == b.parts[.lead])
}

@Test func inversionSpreadAutoAndBoundaries() {
    #expect(Chord(45, .seventh, inversion: 1).voicing == [49, 52, 55, 57])
    #expect(Chord(45, .seventh, spread: true).voicing == [45, 52, 61, 67])
    var p = Project.fourBarFixture
    p.phrases["A"]!.harmony[1]?.auto = true
    let r = p.resolve()
    let previous = r.chords[0].voicing, auto = r.chords[1]
    for i in 0..<4 {
        for octave in -1...1 {
            let possible = Chord(46 + octave * 12, .maj7, inversion: i)
            #expect(Chord.motion(previous, auto.voicing) <= Chord.motion(previous, possible.voicing))
        }
    }
    let before = r[.bass, 1]
    p.phrases["A"]!.harmony[1]?.inversion = 2
    p.phrases["A"]!.harmony[1]?.auto = false
    let manual = p.resolve()
    #expect(manual.chords[1].inversion == 2)
    #expect(manual[.bass, 1] == before)
}

@Test func swingOffsetsAndGate() throws {
    var p = Project(length: 2)
    try p.apply(.sixteenths, Scope("A", 0...1, lanes: [.arp]))
    p.swing = 200 / 3
    try p.editEvent(Address(.arp, 0, 0), in: "A", gate: 100, offset: -30)
    try p.editEvent(Address(.arp, 0, 1), in: "A", gate: 100, offset: 20)
    try p.editEvent(Address(.arp, 1, 0), in: "A", gate: 100, offset: -20)
    let r = p.resolve()
    #expect(r.events[0].tick == 0)
    #expect(r.events[0].duration == 340)
    #expect(r.events[1].tick == 340)
    #expect(r.events[2].tick == 480)
    #expect(r.events[16].tick == 3820)
    #expect(zip(r.events, r.events.dropFirst()).allSatisfy { $0.end <= $1.tick })
    #expect(r.events.last!.end <= p.ticks)
}

@Test func followRhythmLinksOnly() throws {
    var p = Project.fourBarFixture
    try p.borrowRhythm(.open, to: .lead, in: "A")
    #expect(p.resolve()[.lead, 0].hits.isEmpty)
    try p.borrowRhythm(.closed, to: .lead, in: "A", replace: true)
    let before = p.resolve()
    #expect(before[.closed, 0].mask == before[.lead, 0].mask)
    try p.borrowRhythm(.none, to: .lead, in: "A", removal: .restore)
    #expect(p.resolve()[.lead, 0].mask == mask([1, 4, 7, 11, 15]))
    try p.followHarmony(false, lane: .arp, in: "A", removal: .keep)
    let pattern = p.resolve()[.arp, 1]
    p.phrases["A"]!.harmony[1] = Harmony(Chord(60, .sus2))
    #expect(p.resolve()[.arp, 1] == pattern)
    try p.followHarmony(true, lane: .arp, in: "A")
    #expect(p.resolve()[.arp, 1] != pattern)
    try p.borrowRhythm(.kick, to: .arp, in: "A")
    #expect(p.resolve()[.arp, 0].mask == p.resolve()[.kick, 0].mask)
    #expect(throws: MusicError.self) { try p.borrowRhythm(.kick, to: .kick, in: "A") }
}
@Test func repeatedAAndSiblingInheritance() throws {
    var p = Project.fourBarFixture
    let b = p.vary("A")
    try p.editEvent(Address(.lead, 0, 0), in: b, velocity: 112)
    let c = p.vary(b)
    try p.editEvent(Address(.lead, 0, 0), in: "A", gate: 54)
    #expect(p.resolve(b)[.lead, 0][0]?.expression == Expression(112, 54, 0))
    #expect(p.resolve(c)[.lead, 0][0]?.expression == Expression(112, 54, 0))
    p.phrases[b]!.reset(lane: .lead, bars: Positions(0), steps: Positions(0))
    #expect(p.resolve(b)[.lead, 0][0]?.expression.velocity == 96)
    #expect(p.resolve(c)[.lead, 0][0]?.expression.velocity == 112)
    p.arrangement.append(Section("A"))
    let song = Timeline.song(p)
    let first = song.events.filter { $0.tick < p.ticks }
    let last = song.events.filter { $0.tick >= p.ticks * 3 }.map { $0.shifted(by: -3 * p.ticks) }
    #expect(first == last)
}
@Test func historyMoreThan100AndExactRedo() {
    var p = Project.fourBarFixture
    var h = History()
    let initial = p
    for n in 1...150 {
        h.record("Change \(n)", p, 0)
        p.seed += 1
    }
    let last = p
    for _ in 1...150 { p = h.move(redo: false, from: p, card: 0)!.project }
    #expect(initial == p)
    for _ in 1...150 { p = h.move(redo: true, from: p, card: 0)!.project }
    #expect(p == last)
}

@Test func voicingOverridesLeaveInheritedHarmonyLive() throws {
    var p = Project.fourBarFixture
    let id = p.vary("A")
    let x = Explorer(p, Scope(id, 3...3), .voicing)
    let bank = x.generate()
    #expect(bank.candidates.count == 8)
    for option in bank.candidates {
        var edited = p
        edited.phrases[id] = option.patch
        edited.phrases["A"]!.harmony[3] = Harmony(Chord(45, .seventh))
        edited = try ProjectFile.decode(ProjectFile.encode(edited))
        let child = edited.resolve(id)
        #expect(child.chords[3].root.pc == 9)
        #expect(child[.bass, 3].hits[0].notes == [33])
        #expect(child.chords[3].inversion == option.resolved.chords[3].inversion)
    }
    p.phrases[id]!.harmony[1, default: Harmony()].setOctave(4)
    p.phrases["A"]!.harmony[1] = Harmony(Chord(43, .min7))
    #expect(p.resolve(id).chords[1].root == 67)
}

@Test func voicingsRemainInRangeAndPreservePitchClass() {
    for root in [12, 13, 24, 70, 91, 92, 93, 94, 95] {
        for quality in Quality.allCases {
            for index in quality.intervals.indices {
                let chord = Chord(root, quality, inversion: index, spread: true)
                #expect(chord.voicing.allSatisfy { (0...127).contains($0) })
                #expect(Set(chord.pitchClasses) == Set(chord.voicing.map(\.pc)))
                let up = (root + 12).chordRoot
                let down = (root - 12).chordRoot
                #expect((12...95).contains(up) && (12...95).contains(down))
                #expect(up.pc == root.pc && down.pc == root.pc)
            }
        }
    }
}

@Test func twoOctaveArpUsesSortedVoicesAndDoesNotRepeatEnds() {
    var p = Project.fourBarFixture
    p.phrases["A"]!.harmony[0] = Harmony(Chord(50, .min9, inversion: 2, spread: true))
    p.phrases["A"]![.arp, 0].controls["octaves"] = 2
    p.phrases["A"]![.arp, 0].pattern = 65535
    let voices = p.resolve().chords[0].voicing
    let up = Array(Set(voices + voices.map { $0 + 12 })).sorted()
    for (index, direction) in Direction.allCases.enumerated() {
        p.phrases["A"]![.arp, 0].controls["direction"] = index
        let pitches = p.resolve()[.arp, 0].hits.flatMap(\.notes)
        switch direction {
        case .up: #expect(Array(pitches.prefix(up.count)) == up)
        case .down: #expect(Array(pitches.prefix(up.count)) == up.reversed())
        case .bounce:
            let cycle = up + up.dropFirst().dropLast().reversed()
            #expect(pitches == (0..<16).map { cycle[$0 % cycle.count] })
        case .shuffle:
            #expect(Set(pitches.prefix(up.count)) == Set(up))
            #expect(p.resolve()[.arp, 0].hits.flatMap(\.notes) == pitches)
        }
    }
}

@Test func arrangementReusesResolvedBarsAndMatchesColdRender() throws {
    var p = Project.fourBarFixture
    let section = p.vary("A")
    p.arrangement.append(Section("A"))
    var cache = Resolver()
    _ = Timeline.song(p, using: &cache)
    let warm = Timeline.song(p, using: &cache)
    #expect(cache.generated == 0)
    #expect(warm.events == Timeline.song(p).events)
    try p.paint(Scope("A", 2...2, lanes: [.closed], steps: 4...4), on: true)
    let updated = Timeline.song(p, using: &cache)
    #expect(cache.generated == 1)
    #expect(updated.events == Timeline.song(p).events)
    let scope = Scope(section, p.bars, lanes: [.lead])
    let a = Explorer(p, scope, .pitch, cache: cache).generate()
    let b = Explorer(p, scope, .pitch).generate()
    #expect(a.candidates.map(\.resolved.events) == b.candidates.map(\.resolved.events))
}
