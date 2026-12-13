import Foundation
@testable import Composition

let testSampler = Sound(id: "61756D75:73616D70:6170706C", name: "Apple: AUSampler")
extension Project {
    // Deterministic inputs for the harmonic solver, link and pin assertions.
    static func grid(length: Int) -> Project {
        var p = Project(length: length, seed: 0x4e49_4748_5420_4452)
        let chords = [Chord(50, .min9), Chord(46, .maj7), Chord(53, .maj7), Chord(48, .seventh)]
        var a = p.phrases["A"]!
        a[.bass].rhythm = .interlock
        a[.bass].drumSource = Track.drums.id
        for b in p.bars {
            a.harmony[b] = Harmony(chords[b % chords.count])
            for t in p.tracks {
                for lane in t.lanes {
                    var clip = Clip()
                    clip.pattern = StartPattern.choices(t)[0].steps(lane)
                    clip.controls = ["gate": lane.gate, "velocity": 96]
                    if lane.kind == .lead {
                        clip.curve = Curve(Contour.arch.points, b, b)
                        if b == 0 {
                            clip.sequence = [12, 15, 19, 22, 19].map { Pitch.fitted(interval: $0, quality: .min9) }
                        }
                    }
                    a[lane, b] = clip
                }
            }
        }
        p.phrases["A"] = a
        return p
    }
    static var fourBarFixture: Project { grid(length: 4) }
    static var rackFixture: Project {
        var p = grid(length: 8)
        _ = p.duplicateTrack(.lead)
        let free = p.addTrack(.notes).lane
        for b in p.bars {
            p.phrases["A"]![free, b].pattern = mask([1, 4, 8, 10, 14])
            p.phrases["A"]![free, b].sequence = [.absolute([56, 60]), .absolute([48]), .absolute([58, 63])]
        }
        p[strip: .lead].feel.evolve = true
        p[strip: .lead].feel.timing = 10
        p.swing = 56
        let b = p.vary("A")
        p.phrases[b]![.lead].half = true
        p.arrangement.append(Section("A"))
        let c = p.vary("A")
        p.phrases[c]![.lead].muted = true
        return p
    }
}
