import Foundation
import Testing
@testable import Composition

@Test func timingGridPerTrackAndProject() throws {
    var p = Project(length: 1, seed: 10)
    try p.apply(.sixteenths, Scope("A", p.bars, lanes: [.arp]))
    let t = p.duplicateTrack(.arp)
    p.swing = 62.5
    p[strip: t].feel.grid = .eighth
    p[strip: t].feel.swing = 62.5
    let first = p.resolve()
    #expect(first.events.filter { $0.track == .arp }.prefix(5).map(\.tick) == [0, 300, 480, 780, 960])
    #expect(first.events.filter { $0.track == t }.prefix(5).map(\.tick) == [0, 300, 600, 780, 960])
    p[strip: t].feel.grid = .sixteenth
    p[strip: t].feel.swing = 50
    #expect(p.resolve().events.filter { $0.track == t }.prefix(5).map(\.tick) == [0, 240, 480, 720, 960])
    p[strip: t].feel.bypass = true
    #expect(p.resolve().events.filter { $0.track == t }.prefix(5).map(\.tick) == [0, 300, 480, 780, 960])
}

@Test func repeatablePerformanceAndDimensionsRespectPins() throws {
    var p = Project.fourBarFixture
    let dry = p.resolve()
    try p.editEvent(Address(.lead, 0, 3), in: "A", velocity: 90, gate: 55, offset: 16)
    p.lock(Scope("A", 1...1, lanes: [.lead]), .expression, true)
    var f = Feel()
    f.timing = 27; f.dynamics = 21; f.length = 22; f.seed = 40; f.groove = .shuffle
    p[strip: .lead].feel = f
    let one = p.resolve()
    #expect(one[.lead, 0][3]?.expression == Expression(90, 55, 16))
    #expect(one[.lead, 1].hits.map(\.expression) == dry[.lead, 1].hits.map(\.expression))
    #expect(one[.lead, 2].hits.map(\.expression) != dry[.lead, 2].hits.map(\.expression))
    #expect(one.events.filter { $0.track != .lead } == dry.events.filter { $0.track != .lead })
    #expect(try ProjectFile.decode(ProjectFile.encode(p)).resolve() == one)
    p[strip: .lead].feel.seed &+= 1
    let two = p.resolve()
    #expect(one.events != two.events)
    #expect(one[.lead, 0][3] == two[.lead, 0][3])
    p[strip: .lead].feel.bypass = true
    #expect(p.resolve()[.lead, 2] == dry[.lead, 2])
    p[strip: .lead].feel = f
    p.arrangement[0].repeats = 3
    let song = Timeline.song(p)
    func take(_ i: Int, _ timeline: Timeline) -> [Event] {
        timeline.events.filter { ($0.tick / p.ticks) == i }.map { $0.shifted(by: -i * p.ticks) }
    }
    #expect(take(0, song) == take(2, song))
    p[strip: .lead].feel.evolve = true
    let evolving = Timeline.song(p)
    #expect(take(0, evolving) != take(2, evolving))
    #expect(evolving.events == Timeline.song(p).events)
    #expect(take(0, evolving).filter { $0.track != .lead } == take(2, evolving).filter { $0.track != .lead })
    #expect(try Timeline.song(ProjectFile.decode(ProjectFile.encode(p))).events == evolving.events)
}

@Test func maximumTimingCannotReverseHitsOrOverlap() throws {
    var p = Project(length: 8, tempo: 200, seed: 12345)
    try p.apply(.sixteenths, Scope("A", p.bars, lanes: [.arp]))
    p.swing = 70
    for g in Groove.allCases {
        for clock in SwingGrid.allCases {
            var f = Feel()
            f.groove = g; f.grid = clock; f.swing = 70; f.strength = 100
            f.timing = 40; f.dynamics = 30; f.length = 35; f.shift = 25
            p[strip: .arp].feel = f
            for b in p.bars {
                p.phrases["A"]![.arp, b].controls["gate"] = 100
                for i in 0..<16 { p.phrases["A"]![.arp, b].cells[i, default: Cell()].offset = i % 2 == 0 ? -60 : 60 }
            }
            let events = p.resolve().events
            #expect(events.count == 128)
            #expect(
                events.allSatisfy {
                    $0.duration > 0 && $0.tick >= 0 && $0.end <= p.ticks && (1...127).contains($0.velocity)
                })
            #expect(zip(events, events.dropFirst()).allSatisfy { $0.end <= $1.tick })
            #expect(events.enumerated().allSatisfy { $0.offset == $0.element.bar * 16 + $0.element.step })
            p.lock(Scope("A", p.bars, lanes: [.arp]), .expression, true)
            try ProjectFile.validate(p)
            p.lock(Scope("A", p.bars, lanes: [.arp]), .expression, false)
            p.expireHolds()
        }
    }
}
@Test func sparseBarsAndStepsAreNotExpandedByEdits() throws {
    let chosen = Positions(0).toggling(2).toggling(4).toggling(5)
    #expect(chosen.label == "1, 3, 5–6")
    #expect(chosen.toggling(4) == Positions([0, 2, 5]))
    let scope = Scope("A", Positions([0, 2]), lanes: [.lead], steps: Positions([0, 6, 14]))
    var p = Project.fourBarFixture
    let before = p.resolve()
    p.lock(scope, .pitch, true)
    for b in p.bars {
        for hit in before[.lead, b].hits {
            #expect(
                (p.inherited("A")[.lead, b].cells[hit.step]?.pitchPin == true)
                    == (scope.bars.contains(b) && scope.steps!.contains(hit.step)))
        }
    }
    var q = Project.fourBarFixture
    try q.paint(scope, on: false)
    for bar in q.bars {
        let expected =
            scope.bars.contains(bar) ? before[.lead, bar].mask & ~mask([1, 7, 15]) : before[.lead, bar].mask
        let result = q.resolve()[.lead, bar]
        #expect(result.mask == expected)
        for hit in result.hits {
            #expect(before[.lead, bar][hit.step] == hit)
        }
    }
    for dim in [EditDimension.pitch, .expression, .rhythm] {
        let x = Explorer(.fourBarFixture, scope, dim)
        for c in x.generate().candidates {
            for b in q.bars {
                for h in before[.lead, b].hits where !scope.bars.contains(b) || !scope.steps!.contains(h.step) {
                    #expect(c.resolved[.lead, b][h.step] == h)
                }
            }
        }
    }
}

@Test func everyGeneratorCommitsRepeatably() throws {
    let p = Project.rackFixture
    let roles: [(Lane?, EditDimension)] = [
        (nil, .harmony), (nil, .voicing), (.lead, .pitch), (.chords, .pitch),
        (.closed, .rhythm), (.lead, .expression), (.arp, .pitch), (p.tracks.last!.lane, .pitch),
    ]
    for (lane, dimension) in roles {
        let scope = Scope("A", Positions([0, 2, 3, 5, 6]), lanes: lane.map { [$0] } ?? [])
        for kind in Generator.choices(dimension, lane) {
            var explorer = Explorer(p, scope, dimension)
            explorer.generator = kind
            let bank = explorer.generate(bank: 3, amount: 75)
            #expect(!bank.candidates.isEmpty)
            let fingerprints = Set(bank.candidates.map(\.fingerprint))
            #expect(fingerprints.count == bank.candidates.count)
            for c in bank.candidates.prefix(2) {
                var q = p
                q.phrases["A"] = c.patch
                try ProjectFile.validate(q)
                #expect(q.resolve().events == c.resolved.events)
                #expect(c.resolved.chords[1] == explorer.original.chords[1])
                if let lane { #expect(c.resolved[lane, 1] == explorer.original[lane, 1]) }
            }
        }
    }
}

@Test func freshBanksContinueBeyondEight() {
    let p = Project.rackFixture
    for (lane, dimension) in [
        (Lane?.some(.lead), EditDimension.pitch), (.closed, .rhythm), (nil, .harmony), (.arp, .expression),
    ] {
        var seen = Set<UInt64>()
        let x = Explorer(p, Scope("A", p.bars, lanes: lane.map { [$0] } ?? []), dimension)
        for index in 0..<9 {
            let variants = x.generate(bank: index, excluding: seen).candidates
            #expect(variants.count == 8)
            for c in variants { #expect(seen.insert(c.fingerprint).inserted) }
        }
        #expect(seen.count == 72)
    }
}
@Test func partialRhythmEditsLeaveOtherChordsAndNotesAlone() throws {
    var p = Project.rackFixture
    let free = p.tracks.last!.lane
    let b = 0
    let selected = Positions([0, 1, 3, 7])
    let original = p.resolve()
    for lane in [Lane.arp, free, .lead] {
        let scope = Scope("A", Positions(b), lanes: [lane], steps: selected)
        let bank = Explorer(p, scope, .rhythm).generate()
        #expect(!bank.candidates.isEmpty)
        for choice in bank.candidates {
            for hit in original[lane, b].hits where !selected.contains(hit.step) {
                #expect(choice.resolved[lane, b][hit.step] == hit)
            }
        }
        try p.paint(scope, on: true)
        let painted = p.resolve()
        for hit in original[lane, b].hits where !selected.contains(hit.step) {
            #expect(painted[lane, b][hit.step] == hit)
            #expect(painted.phrase[lane, b].cells[hit.step]?.pitchPin != true)
        }
    }
    try ProjectFile.validate(p)
}

@Test func freeMIDIGeneratorsRespectChordShapeOrScale() throws {
    var p = Project(length: 1, seed: 8500)
    let lane = p.addTrack(.notes, name: "Octaves").lane
    p.phrases["A"]![lane, 0].pattern = mask([1, 3, 7, 10, 14, 16])
    p.phrases["A"]![lane, 0].sequence = [60, 64, 65, 68, 71, 124].map { .absolute([$0, $0 + 3]) }
    let scope = Scope("A", p.bars, lanes: [lane])
    #expect(scope.title(in: p).contains("Octaves"))
    var starts = Set<UInt64>()
    for generator in Generator.choices(.pitch, lane) {
        var explorer = Explorer(p, scope, .pitch)
        explorer.generator = generator
        let variants = explorer.generate()
        let first = try #require(variants.candidates.first)
        #expect(starts.insert(first.fingerprint).inserted)
        for c in variants.candidates {
            for h in c.resolved[lane, 0].hits {
                #expect(h.notes.count == 2)
                if generator == .pentatonic {
                    #expect(h.notes.allSatisfy { [2, 5, 7, 9, 0].contains($0.pc) })
                } else {
                    #expect(h.notes.last! - h.notes.first! == 3)
                }
            }
        }
    }
}
