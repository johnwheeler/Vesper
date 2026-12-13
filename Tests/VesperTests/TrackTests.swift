import Foundation
import Testing
@testable import Composition

@Test func identityAndIndependentCopiesAcrossSections() throws {
    var p = Project.rackFixture
    p[strip: .lead].sound = testSampler
    p[strip: .lead].effects = [Insert(plugin: Sound(id: "61756678:68706173:6170706C", name: "Apple: AUHipass"))]
    let original = p.resolve()
    let copy = p.duplicateTrack(.lead)
    let take = p.resolve()
    #expect(take.parts[copy.lane] == original.parts[.lead])
    #expect(p[strip: copy].sound == p[strip: .lead].sound)
    #expect(p[strip: copy].effects.map(\.plugin) == p[strip: .lead].effects.map(\.plugin))
    #expect(Set(p[strip: copy].effects.map(\.id)).isDisjoint(with: p[strip: .lead].effects.map(\.id)))
    #expect(p.resolve("B").parts[copy.lane] == p.resolve("B").parts[.lead])
    #expect(p.inherited("C").muted(copy.lane))
    try p.editEvent(Address(copy.lane, 0, 0), in: "A", pitch: .absolute([80]), velocity: 116)
    p[strip: copy].sound = nil
    p[strip: copy].effects[0].bypass = true
    p[strip: copy].pan = 0.73
    p[strip: copy].name = "Another line"
    p.moveTrack(copy, to: 0)
    #expect(p[strip: .lead].sound == testSampler)
    #expect(!p[strip: .lead].effects[0].bypass)
    #expect(p.resolve().parts[.lead] == original.parts[.lead])
    #expect(p.resolve("B")[copy.lane, 0][0]?.notes == [80])
    p.removeTrack(.lead)
    #expect(p.tracks.first == copy && p[strip: copy].name == "Another line")
    let restored = try ProjectFile.decode(ProjectFile.encode(p))
    #expect(restored == p)
    #expect(Timeline.song(restored).events == Timeline.song(p).events)
}
@Test func arbitraryTrackLayoutAndIndependentDonors() throws {
    var p = Project.fourBarFixture
    let secondKit = p.addTrack(.drums)
    let bass = p.addTrack(.bass)
    let synth = p.addTrack(.arp)
    try p.apply(.garage, Scope("A", p.bars, lanes: secondKit.lanes))
    try p.borrowRhythm(.follow, to: bass.lane, in: "A", source: secondKit)
    try p.borrowRhythm(.kick, to: synth.lane, in: "A", source: secondKit)
    p.moveTrack(secondKit, to: p.rack.count - 1)
    p[strip: secondKit].mapping[0] = 40
    let b = p.vary("A")
    p.phrases[b]![secondKit.lane, 0].pattern = mask([1, 8, 12, 14])
    p.phrases[b]![.lead].rhythm = .kick
    p.phrases[b]![.lead].drumSource = secondKit.id
    #expect(p.resolve()[bass.lane, 0].mask == mask([1, 7, 11]))
    #expect(p.resolve()[synth.lane, 0].mask == mask([1, 7, 11]))
    #expect(p.resolve()[secondKit.lane, 0][0]?.notes == [40])
    #expect(p.resolve()[.kick, 0][0]?.notes == [36])
    #expect(p.resolve(b)[synth.lane, 0].mask == mask([1, 8, 12, 14]))
    #expect(p.resolve(b)[.lead, 0].mask == mask([1, 8, 12, 14]))
    #expect(throws: MusicError.self) { try p.borrowRhythm(.follow, to: bass.lane, in: "A", source: .drums) }
    let before = p.resolve().parts
    let child = p.resolve(b).parts
    p.removeTrack(secondKit)
    try ProjectFile.validate(p)
    for lane in [bass.lane, synth.lane, .lead] {
        #expect(p.resolve().parts[lane] == before[lane])
        #expect(p.resolve(b).parts[lane] == child[lane])
    }
    for t in p.tracks { p.removeTrack(t) }
    #expect(p.resolve().events.isEmpty && p.tracks.isEmpty)
    try ProjectFile.validate(p)
    for _ in 0..<32 { _ = p.addTrack(.lead) }
    #expect(Set(p.tracks.map(\.id)).count == 32 && p.tracks.count == 32)
    #expect(Set(p.rack.map(\.name)).count == 32)
    #expect(p.tracks.first!.id > secondKit.id)
    #expect(try ProjectFile.decode(ProjectFile.encode(p)) == p)
}

@Test func freeMIDIChordsAreIndependentOfKeyAndHarmony() throws {
    var p = Project.fourBarFixture
    let t = p.addTrack(.notes)
    let positions = Positions([0, 2])
    let hits = Positions([1, 4, 6, 11])
    let scope = Scope("A", positions, lanes: t.lanes, steps: hits)
    try p.enterNote(49, in: scope, stack: false)
    try p.enterNote(64, in: scope, stack: true)
    try p.enterNote(103, in: scope, stack: true)
    #expect(p.resolve()[t.lane, 2][4]?.notes == [49, 64, 103])
    #expect(p.resolve()[t.lane, 1].hits.isEmpty)
    let prior = p.resolve().parts[t.lane]
    p.setKey(9, .major)
    p.phrases["A"]!.harmony[2] = Harmony(Chord(39, .sus4))
    #expect(p.resolve().parts[t.lane] == prior)
    try p.enterNote(64, in: scope, stack: true)
    #expect(p.resolve()[t.lane, 0][6]?.notes == [49, 103])
    for i in 0..<6 { try p.enterNote(72 + i, in: scope, stack: true) }
    #expect(throws: MusicError.self) { try p.enterNote(100, in: scope, stack: true) }
    #expect(p.resolve()[t.lane, 0][1]?.notes.count == 8)
    try ProjectFile.validate(p)
}
@Test func changeRolesAndKeepSoundAndBus() throws {
    var p = Project.rackFixture
    let original = p.resolve()
    p[strip: .chords].effects = [Insert(plugin: Sound(id: "61756678:68706173:6170706C", name: "Apple: AUHipass"))]
    p[strip: .chords].sends = [0.2, 0.1]
    let strip = p[strip: .chords]
    let t = p.changeRole(.chords, to: .notes)
    #expect(t.id == Track.chords.id)
    #expect(p[strip: t].sound == strip.sound)
    #expect(p[strip: t].effects == strip.effects && p[strip: t].sends == strip.sends)
    for b in p.bars {
        #expect(original[.chords, b].hits.map(\.notes) == p.resolve()[t.lane, b].hits.map(\.notes))
    }
    let bass = p.changeRole(t, to: .bass)
    #expect(p.resolve()[bass.lane, 0].mask == original[.chords, 0].mask)
    #expect(p.resolve()[bass.lane, 0].hits.first?.notes.count == 1)
    _ = p.changeRole(.drums, to: .lead)
    try ProjectFile.validate(p)
    #expect(p.resolve()[.bass, 0].mask == original[.bass, 0].mask)
    for role in Role.allCases {
        for next in Role.allCases where next != role {
            var project = Project.rackFixture
            let old = project.tracks.first { $0.role == role }!
            let new = project.changeRole(old, to: next)
            #expect(project.tracks.contains(new))
            try ProjectFile.validate(project)
            #expect(project.resolve("C").parts.keys.contains(new.lane))
        }
    }
}

@Test func rejectInvalidDynamicRacksAndVersions() throws {
    let original = Project.rackFixture
    func reject(_ change: (inout Project) -> Void) throws {
        var p = original
        change(&p)
        let bytes = try JSONEncoder().encode(p)
        #expect(throws: ProjectIssue.self) { try ProjectFile.decode(bytes) }
    }
    try reject {
        $0.formatVersion = 1; $0.generatorVersion = 1
    }
    try reject { $0.nextTrackID = 2 }
    try reject { $0.rack.append($0.rack[0]) }
    try reject { $0.rack[0].pan = 1.04 }
    try reject { $0.rack[1].sends = [0.1] }
    try reject { $0.rack[2].feel.timing = 500 }
    try reject { $0.formatVersion = 2 }
    try reject { $0.rack[0].effects = [Insert(plugin: Sound(id: "", name: ""))] }
    let insert = Insert(plugin: Sound(id: "61756678:68706173:6170706C", name: "Apple: AUHipass"))
    try reject {
        $0.masterEffects = [insert]; $0.rack[0].effects = [insert]
    }
    try reject {
        $0.returns[0].effects = [insert]; $0.returns[0].effects[0].mix = 1.05
    }
    try reject { $0.returns.removeAll() }
    try reject { $0.phrases["A"]![.bass].drumSource = 1 }
    try reject { $0.phrases["A"]!.mutedTracks[99] = true }
}
@Test func specificChordSourceCanDriveEachArp() throws {
    var p = Project.fourBarFixture
    let alternate = p.duplicateTrack(.chords)
    let arp = p.duplicateTrack(.arp)
    let initial = p.resolve().parts[.arp]
    try p.editEvent(Address(alternate.lane, 0, 2), in: "A", pitch: .absolute([61, 65, 70]))
    try p.editEvent(Address(alternate.lane, 0, 6), in: "A", pitch: .absolute([58, 62, 66]))
    try p.followHarmony(true, lane: arp.lane, in: "A", source: alternate)
    p.moveTrack(arp, to: 0)
    p[strip: alternate].mute = true
    let b = p.vary("A")
    let r = p.resolve(b)
    #expect(r[arp.lane, 0][0]?.notes == [61])
    #expect(r[arp.lane, 0][2]?.notes == [65])
    #expect(r[arp.lane, 0][6]?.notes == [58])
    #expect(r.parts[.arp] == initial)
    try p.followHarmony(true, lane: arp.lane, in: b)
    #expect(p.resolve(b).parts[arp.lane] == initial)
    #expect(p.resolve().parts[arp.lane] != initial)
    try ProjectFile.validate(p)
    p.removeTrack(alternate)
    #expect(p.resolve().parts[arp.lane] == initial)
    try ProjectFile.validate(p)
}
