import Testing
import Foundation
@testable import Composition

@Test func fiveTracksFromNew() throws {
    var p = Project()
    #expect(p.length == 8 && p.tempo == 124 && p.mode == .minor && p.tonic == 2)
    #expect(p.resolve().events.isEmpty)
    for t in Track.starter {
        try p.apply(StartPattern.choices(t)[0], Scope("A", p.bars, lanes: t.lanes))
    }
    let r = p.resolve()
    #expect(Set(r.events.map(\.track)) == Set(Track.starter))
}
@Test func keepOpeningHook() throws {
    var p = Project.fourBarFixture
    let before = p.resolve()
    let hook = Scope("A", 0...0, lanes: [.lead], steps: 0...6)
    let scope = Scope("A", p.bars, lanes: [.lead])
    p.lock(hook, .pitch, true)
    #expect(p.resolve().events == before.events)
    p.lock(scope, .rhythm, true)
    let bank = Explorer(p, scope, .pitch).generate()
    #expect(bank.candidates.count == 8)
    for candidate in bank.candidates {
        let r = candidate.resolved
        #expect(r[.lead, 0].hits.prefix(3).flatMap(\.notes) == [62, 65, 69])
        for b in p.bars {
            #expect(r[.lead, b].mask == before[.lead, b].mask)
            #expect(r[.lead, b].hits.map(\.expression) == before[.lead, b].hits.map(\.expression))
        }
    }
    #expect(Explorer(p, scope, .rhythm).generate().candidates.isEmpty)
    p.lock(scope, .pitch, true, whole: true)
    for d in [EditDimension.rhythm, .pitch, .expression] {
        let blocked = Explorer(p, scope, d).generate()
        #expect(blocked.candidates.isEmpty)
        #expect(blocked.explanation.contains("lock"))
    }
}

@Test func pinsAndClashes() throws {
    var p = Project.fourBarFixture
    try p.editEvent(Address(.lead, 0, 0), in: "A", pitch: .absolute([61]))
    try p.editEvent(Address(.lead, 0, 3), in: "A", pitch: .relative(interval: 14, octaves: 0))
    try p.editEvent(Address(.lead, 0, 6), in: "A", velocity: 51, gate: 31, offset: 29)
    p.phrases["A"]!.harmony[0] = Harmony(Chord(45, .minor))
    let r = p.resolve()
    #expect(r[.lead, 0][0]?.notes == [61])
    #expect(r[.lead, 0][0]?.clash == true)
    #expect(r[.lead, 0][3]?.notes == [59])
    #expect(r[.lead, 0][6]?.expression == Expression(51, 31, 29))
    let scope = Scope("A", 0...0, lanes: [.lead])
    for c in Explorer(p, scope, .rhythm).generate().candidates {
        #expect(c.resolved[.lead, 0][0]?.notes == [61])
        #expect(c.resolved[.lead, 0][3]?.notes == [59])
        #expect(c.resolved[.lead, 0][6]?.expression == Expression(51, 31, 29))
    }
    p.setKey(4, .minor)
    #expect(p.resolve()[.lead, 0][0]?.notes == [61])
    #expect(p.resolve()[.lead, 0][3]?.notes == [61])
}
@Test func linksAndDensity() throws {
    var p = Project.fourBarFixture
    let b = p.vary("A")
    p.phrases[b]![.kick].muted = true
    p.phrases[b]![.lead].half = true
    p.arrangement.append(Section("A"))
    p.phrases["A"]!.harmony[1] = Harmony(Chord(43, .min7))
    let child = p.resolve(b)
    #expect(child.chords[1].name == "Gm7")
    #expect(child[.lead, 0].hits.count == 3)
    #expect(child.audible.allSatisfy { $0.address.lane != .kick })
    #expect(child[.bass, 0] == p.resolve()[.bass, 0])
    #expect(Timeline.song(p).length == 46080)
    let scope = Scope(b, 0...0, lanes: [.bass])
    p.lock(scope, .rhythm, true)
    p.phrases["A"]![.kick, 0].pattern = mask([2, 5, 9, 13])
    let changed = p.resolve(b)
    #expect(changed[.bass, 0][1]?.conflict == true)
    p.lock(scope, .rhythm, false)
    #expect(p.resolve(b)[.bass, 0].mask == changed[.bass, 0].mask)
    p.expireHolds()
    #expect(p.resolve(b)[.bass, 0][1] == nil)
    let previous = p
    #expect(throws: MusicError.self) { try p.borrowRhythm(.follow, to: .bass, in: b) }
    #expect(p == previous)
    try p.borrowRhythm(.follow, to: .bass, in: b, replace: true)
    let maskBefore = p.resolve(b)[.bass, 0].mask
    try p.borrowRhythm(.none, to: .bass, in: b, removal: .keep)
    #expect(p.resolve(b)[.bass, 0].mask == maskBefore)
    p.detach(b)
    let copy = p.resolve(b)
    p.phrases["A"]!.harmony[1] = Harmony(Chord(44, .maj9))
    #expect(p.resolve(b).events == copy.events)
}

@Test func determinismAndScope() {
    let p = Project.fourBarFixture
    let x = Explorer(p, Scope("A", 0...3, lanes: [.closed]), .rhythm)
    let a = x.generate(bank: 2, amount: 45)
    _ = x.generate(bank: 2, amount: 86)
    let b = x.generate(bank: 2, amount: 45)
    #expect(a.candidates.map(\.fingerprint) == b.candidates.map(\.fingerprint))
    #expect(a.candidates.count == 8)
    for c in a.candidates {
        #expect(c.resolved.parts[.kick] == x.original.parts[.kick])
        #expect(c.resolved.parts[.bass] == x.original.parts[.bass])
        #expect(c.resolved.parts[.lead] == x.original.parts[.lead])
    }
}

@Test func pitchSequenceRecovers() throws {
    var p = Project.fourBarFixture
    let r = p.resolve()
    let selection = Scope("A", 0...0, lanes: [.lead], steps: 3...3)
    try p.paint(selection, on: false)
    #expect(p.resolve()[.lead, 0].hits.flatMap(\.notes) == [62, 65, 69, 72])
    try p.paint(selection, on: true)
    #expect(p.resolve()[.lead, 0].hits == r[.lead, 0].hits)
}

@Test func editingInterlockedEventsDoesNotDuplicateThem() throws {
    var p = Project.fourBarFixture
    let before = p.resolve()[.bass, 0]
    try p.editEvent(Address(.bass, 0, 1), in: "A", velocity: 70)
    let after = p.resolve()[.bass, 0]
    #expect(before.mask == after.mask)
    #expect(after[1]?.expression.velocity == 70)
    try p.paint(Scope("A", 0...0, lanes: [.bass], steps: 9...9), on: false)
    #expect(p.resolve()[.bass, 0].mask == mask([2, 4, 7, 12, 15]))
}

@Test func releaseAnEventWithoutChangingWhatIsPlaying() throws {
    let event = Address(.lead, 0, 0)
    let scope = Scope("A", 0...0, lanes: [.lead], steps: 0...0)
    for all in [false, true] {
        var p = Project.fourBarFixture
        try p.editEvent(event, in: "A", pitch: .absolute([87]), velocity: 110, gate: 34, offset: 3)
        let heard = p.resolve().events
        if all { p.unpin(scope) } else { p.lock(scope, .pitch, false) }
        #expect(p.resolve().events == heard)
        let cell = try #require(p.inherited("A")[.lead, 0].cells[0])
        #expect(cell.pitchPin == false)
        #expect(cell.pinned == !all)
        p = try ProjectFile.decode(ProjectFile.encode(p))
        #expect(p.resolve().events == heard)
        p.expireHolds()
        p.phrases["A"]!.harmony[0] = Harmony(Chord(45, .seventh))
        let changed = try #require(p.resolve()[.lead, 0][0])
        #expect(changed.notes != [87])
        #expect(changed.expression == Expression(110, 34, 3))
    }
}

@Test func relativePinTakesPrecedenceOverBarLock() throws {
    var p = Project.fourBarFixture
    let scope = Scope("A", 0...0, lanes: [.lead])
    try p.editEvent(Address(.lead, 0, 0), in: "A", pitch: .relative(interval: 14, octaves: 1))
    p.lock(scope, .pitch, true)
    try p.editEvent(Address(.lead, 0, 3), in: "A", pitch: .relative(interval: 14, octaves: 0))
    let frozen = p.resolve()[.lead, 0][6]?.notes
    p.phrases["A"]!.harmony[0] = Harmony(Chord(45, .seventh))
    let r = p.resolve()
    #expect(r[.lead, 0][0]?.notes == [71])
    #expect(r[.lead, 0][3]?.notes == [59])
    #expect(r[.lead, 0][6]?.notes == frozen)
}

@Test func unlockAndExploreKeepOtherDimensions() throws {
    var p = Project.fourBarFixture
    let scope = Scope("A", 0...0, lanes: [.bass])
    p.lock(scope, .rhythm, true)
    p.phrases["A"]![.kick, 0].pattern = mask([2, 5, 9, 13])
    p.lock(scope, .rhythm, false)
    let original = p.resolve()[.bass, 0]
    #expect(original[1]?.conflict == true)
    let bank = Explorer(p, scope, .pitch).generate()
    #expect(!bank.candidates.isEmpty)
    for choice in bank.candidates {
        #expect(choice.resolved[.bass, 0].mask == original.mask)
        #expect(choice.resolved[.bass, 0].hits.map(\.expression) == original.hits.map(\.expression))
    }
}
