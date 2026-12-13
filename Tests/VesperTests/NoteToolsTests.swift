import Testing
import Foundation
import StudioHost
@testable import Composition

@Test func auditionCanApplySparseHitsOrMapAHatInEverySection() throws {
    var p = Project.fourBarFixture
    let child = p.vary("A")
    p.phrases[child]![.kick, 0].pattern = mask([2, 5, 8, 10])
    p[strip: .bass].sound = testSampler
    p[strip: .bass].pan = -0.37
    p[strip: .bass].sends = [0.3, 0.4]
    p[strip: .bass].effects = [Insert(plugin: Sound(id: "61756678:68706173:6170706C", name: "Apple: AUHipass"))]
    let before = p
    let scope = Scope("A", Positions([0, 2]), lanes: [.bass], steps: Positions([1, 5]))
    try p.assignNote(100, in: scope, to: .steps)
    for bar in p.bars {
        let old = before.resolve()[.bass, bar]
        let new = p.resolve()[.bass, bar]
        if scope.bars.contains(bar) {
            #expect(new[1]?.notes == [100] && new[5]?.notes == [100])
            for hit in old.hits where !scope.steps!.contains(hit.step) { #expect(new[hit.step] == hit) }
        } else {
            #expect(old == new)
        }
    }
    p = before
    try p.assignNote(0, in: scope, to: .hits)
    for bar in scope.bars {
        #expect(p.resolve()[.bass, bar].mask == before.resolve()[.bass, bar].mask)
        #expect(p.resolve()[.bass, bar].hits.allSatisfy { $0.notes == [0] })
    }
    p = before
    let lane = try p.assignNote(44, in: scope, to: .drum(.closed))
    #expect(lane.kind == .closed && lane.track.id == Track.bass.id)
    let strip = p[strip: lane.track]
    #expect(strip.sound == testSampler && strip.effects == before[strip: .bass].effects)
    #expect(strip.sends == [0.3, 0.4] && strip.pan == -0.37)
    #expect(strip.name == "Closed hat" && strip.mapping[2] == 44)
    for id in p.phrases.keys {
        let a = before.resolve(id), b = p.resolve(id)
        for bar in p.bars {
            #expect(b[lane, bar].mask == a[.bass, bar].mask)
            #expect(b[lane, bar].hits.allSatisfy { $0.notes == [44] })
            #expect(b[lane.track.lane, bar].hits.isEmpty)
            #expect(b[lane, bar].hits.map(\.expression) == a[.bass, bar].hits.map(\.expression))
        }
    }
    #expect(try ProjectFile.decode(ProjectFile.encode(p)) == p)
}

@Test func remappingAKitKeepsPinsAndDoesNotChangeNeighbouringLanes() throws {
    var p = Project.fourBarFixture
    try p.editEvent(Address(.closed, 0, 2), in: "A", pitch: .absolute([55]))
    let a = p.resolve()
    try p.assignNote(127, in: Scope("A", 0...0, lanes: [.closed]), to: .drum(.closed))
    let b = p.resolve()
    #expect(b[.closed, 0][2]?.notes == [55])
    #expect(b[.closed, 1][2]?.notes == [127])
    #expect(b[.kick, 0] == a[.kick, 0])
    #expect(b[.open, 0] == a[.open, 0])
    #expect(p[strip: .drums].mapping == [36, 39, 127, 46, 75])
    try ProjectFile.validate(p)
}

@Test func noteAssignmentIsAtomicAndRespectsLocks() throws {
    var p = Project.fourBarFixture
    p.lock(Scope("A", 2...2, lanes: [.lead]), .pitch, true)
    let prior = p
    let scope = Scope("A", 0...3, lanes: [.lead], steps: 0...1)
    for value in [-1, 64, 128] {
        #expect(throws: MusicError.self) { try p.assignNote(value, in: scope, to: .steps) }
        #expect(p == prior)
    }
    #expect(throws: MusicError.self) { try p.assignNote(45, in: scope, to: .drum(.arp)) }
    #expect(p == prior)
}

@Test func tiesPreserveHiddenPatternsVoicingsAndVariations() throws {
    var p = Project.fourBarFixture
    let child = p.vary("A")
    let original = p.resolve()
    try p.setTie(in: "A", lane: .chords, bar: 0, step: 6, through: 2)
    let tied = p.resolve()
    let held = tied.events.filter { $0.track == .chords && $0.bar < 3 }
    let notes = try #require(original[.chords, 0][6]?.notes)
    #expect(held.filter { $0.step == 6 }.map(\.note) == notes)
    #expect(held.filter { $0.step == 6 }.allSatisfy { $0.tick == 6 * stepTicks && $0.end == 3 * barTicks })
    #expect(
        held.filter { $0.step != 6 } == original.events.filter { $0.track == .chords && $0.bar == 0 && $0.step < 6 })
    #expect(tied[.chords, 1].hits == original[.chords, 1].hits)
    #expect(tied[.chords, 1].tie?.bar == 0 && tied[.chords, 2].tie?.lastBar == 2)
    #expect(tied[.chords, 3].tie == nil)
    #expect(tied.events == p.resolve(child).events)
    try p.setTie(in: child, lane: .chords, bar: 0, step: 6, through: nil)
    #expect(p.resolve(child).events == original.events)
    #expect(p.resolve().events == tied.events)
    let copy = try ProjectFile.decode(ProjectFile.encode(p))
    #expect(copy.resolve().events == tied.events)
    try p.setTie(in: "A", lane: .chords, bar: 0, step: 6, through: nil)
    #expect(p.resolve().events == original.events)
}

@Test func tiesHandleMicrotimingLocksAndRoleChanges() throws {
    var p = Project.fourBarFixture
    try p.editEvent(Address(.lead, 0, 0), in: "A", gate: 5, offset: 45)
    try p.editEvent(Address(.lead, 3, 0), in: "A", offset: -42)
    try p.setTie(in: "A", lane: .lead, bar: 0, step: 0, through: 2)
    let first = try #require(p.resolve().events.first { $0.track == .lead })
    #expect(first.tick == 45 && first.end == 3 * barTicks - 42)
    let saved = p
    for (lane, bar, step, end) in [
        (Lane.kick, 0, 0, 3), (.lead, 0, 0, 4), (.lead, 0, 0, 0), (.lead, 1, 0, 3), (.lead, 0, 2, 2),
    ] {
        #expect(throws: MusicError.self) { try p.setTie(in: "A", lane: lane, bar: bar, step: step, through: end) }
    }
    #expect(p == saved)
    let free = p.changeRole(.lead, to: .notes)
    #expect(p.resolve()[free.lane, 2].tie?.step == 0)
    p.lock(Scope("A", 1...1, lanes: [free.lane]), .expression, true)
    #expect(throws: MusicError.self) { try p.setTie(in: "A", lane: free.lane, bar: 0, step: 0, through: nil) }
    let kit = p.changeRole(free, to: .drums)
    #expect(p.resolve()[kit.lane, 2].tie == nil)
    try ProjectFile.validate(p)
    p.phrases["A"]![.bass, 0].cells[1, default: Cell()].tieBars = 8
    #expect(throws: ProjectIssue.self) { try ProjectFile.validate(p) }
}

@Test func sidechainUsesPersistentSlotsAndClearsOnSourceRemoval() throws {
    var p = Project.fourBarFixture
    let key = p.duplicateTrack(.drums)
    let plug = Sound(id: "test-key", name: "External insert")
    for target in [Bus.track(.bass), .returnA, .returnB, .master] {
        var insert = Insert(plugin: plug)
        insert.sidechain = key.id
        p[effects: target] = [insert]
    }
    let clone = p.duplicateTrack(.bass)
    p.moveTrack(key, to: 0)
    let saved = try ProjectFile.decode(ProjectFile.encode(p))
    #expect(saved[strip: clone].effects.first?.sidechain == key.id)
    p[strip: .bass].effects[0].sidechain = Track.bass.id
    #expect(throws: ProjectIssue.self) { try ProjectFile.validate(p) }
    p[strip: .bass].effects[0].sidechain = p.nextTrackID
    #expect(throws: ProjectIssue.self) { try ProjectFile.validate(p) }
    p = saved
    p.removeTrack(key)
    for bus in p.buses {
        #expect(p[effects: bus].allSatisfy { $0.sidechain == nil })
    }
    #expect(p[strip: .bass].effects.count == 1)
    try ProjectFile.validate(p)
}
