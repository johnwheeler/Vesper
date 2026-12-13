import Foundation
import Testing
@testable import Composition

@Test func stableGeneratorStream() {
    // Known SplitMix64 vector makes an accidental change to saved-project playback visible.
    var stream = SplitMix(0)
    #expect(stream.next() == 0xE220_A839_7B1D_CDAF)
    #expect(stream.next() == 0x6E78_9E6A_A1B9_65F4)
    var one = SplitMix(17, "A", "Lead", "0", "Pitch", "2", "4")
    var other = SplitMix(17, "A", "Lead", "0", "Pitch", "3", "4")
    #expect(one.next() != other.next())
}

@Test func allProjectLengthsKeysAndModesRoundTrip() throws {
    for length in [1, 2, 4, 8] {
        for tonic in 0..<12 {
            for mode in Mode.allCases {
                let seed = UInt64(length * 100 + tonic * 2 + (mode == .minor ? 1 : 0))
                var p = Project(
                    length: length, tonic: tonic, mode: mode, tempo: tonic.isMultiple(of: 2) ? 60 : 200, seed: seed)
                p.swing = [50.0, 200.0 / 3, 70.0][tonic % 3]
                for t in Track.starter {
                    let choices = StartPattern.choices(t)
                    try p.apply(choices[(tonic + t.index) % choices.count], Scope("A", p.bars, lanes: t.lanes))
                }
                for b in p.bars {
                    let quality = Quality.allCases[(b + tonic) % Quality.allCases.count]
                    p.phrases["A"]!.harmony[b] = Harmony(
                        Chord(
                            36 + (tonic + b * 7).pc, quality, inversion: b % quality.intervals.count,
                            spread: b % 2 == 1, auto: b % 3 == 2))
                    p.phrases["A"]![.arp, b].controls["direction"] = (b + tonic) % 4
                    p.phrases["A"]![.bass, b].controls["fifth"] = 70
                    p.phrases["A"]![.bass, b].controls["approach"] = 1
                }
                try p.borrowRhythm(.interlock, to: .bass, in: "A")
                let b = p.vary("A")
                p.phrases[b]![.lead].half = true
                p.phrases[b]![.clap].muted = true
                let copy = try ProjectFile.decode(ProjectFile.encode(p))
                #expect(copy == p)
                let song = Timeline.song(p)
                #expect(song.events == Timeline.song(copy).events)
                #expect(
                    song.events.allSatisfy {
                        (0...127).contains($0.note) && $0.duration > 0 && $0.tick >= 0 && $0.end <= song.length
                    })
                let bass = song.events.filter { $0.track == .bass }
                #expect(zip(bass, bass.dropFirst()).allSatisfy { $0.end <= $1.tick })
                #expect(bass.allSatisfy { (28...47).contains($0.note) })
                #expect(song.events.allSatisfy { $0.tick < p.ticks || $0.address.lane != .clap })
            }
        }
    }
}

@Test func everyCandidateRestoresItsExactAuditionedEvents() throws {
    var p = Project.fourBarFixture
    let b = p.vary("A")
    try p.editEvent(Address(.lead, 0, 0), in: b, pitch: .relative(interval: 14, octaves: 0))
    p.lock(Scope(b, 1...1, lanes: [.bass]), .rhythm, true)
    for (lane, dimensions) in [
        (Lane?.none, [EditDimension.harmony, .voicing]), (.closed, [.rhythm, .expression]),
        (.lead, [.rhythm, .pitch, .expression]), (.chords, [.pitch]), (.bass, [.rhythm, .pitch]), (.arp, [.pitch]),
    ] {
        let scope = Scope(b, p.bars, lanes: lane.map { [$0] } ?? [])
        let bank = Explorer(p, scope, dimensions[0]).generate()
        #expect(!bank.candidates.isEmpty)
        for d in dimensions {
            let choices = Explorer(p, scope, d, revision: 42).generate(bank: 1, amount: 65)
            #expect(!choices.candidates.isEmpty)
            for c in choices.candidates {
                var committed = p
                committed.phrases[b] = c.patch
                let reopened = try ProjectFile.decode(ProjectFile.encode(committed)).resolve(b)
                #expect(c.revision == 42 && c.fingerprint == reopened.fingerprint)
                #expect(c.resolved.events == reopened.events)
                #expect(c.resolved.audible == reopened.audible)
            }
        }
    }
}
