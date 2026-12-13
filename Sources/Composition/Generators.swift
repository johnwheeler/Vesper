import Foundation

package enum Generator: String, CaseIterable, Sendable {
    case explore = "Classic", cadences = "Cadences", shades = "Modal colors"
    case smooth = "Voice leading", wide = "Open voicings"
    case euclidean = "Euclidean", syncopated = "Syncopation", reply = "Call & response"
    case motif = "Motif", answering = "Contrary motion", pentatonic = "Pentatonic"
    case ghost = "Ghost notes", breathe = "Swell", pocket = "Push & pull"

    package static func choices(_ dimension: EditDimension, _ lane: Lane?) -> [Self] {
        switch dimension {
        case .harmony: [.explore, .cadences, .shades]
        case .voicing: [.explore, .smooth, .wide]
        case .rhythm: [.explore, .euclidean, .syncopated, .reply]
        case .pitch:
            lane?.kind == .chords ? [.explore, .smooth, .wide] : [.explore, .motif, .answering, .pentatonic]
        case .expression: [.explore, .ghost, .breathe, .pocket]
        }
    }
    package var detail: String {
        switch self {
        case .explore: "Mix familiar shapes with new variations."
        case .cadences: "Build a progression around a destination chord and its dominant."
        case .shades: "Mix borrowed chords, suspensions and seventh or ninth chords."
        case .smooth: "Choose inversions near the preceding chord."
        case .wide: "Open the spaces between chord voices."
        case .euclidean: "Distribute pulses evenly across a sixteen-step cycle and rotate the pattern."
        case .syncopated: "Trade strong beats for anticipations and offbeats."
        case .reply: "Let the second half answer the first with a related rhythm."
        case .motif: "Repeat a short group of intervals, changing the ending."
        case .answering: "Move against the lead contour, using nearby chord and scale tones."
        case .pentatonic: "Trace a shape using five notes from the current key."
        case .ghost: "Tuck quieter, shorter attacks between the stronger beats."
        case .breathe: "Shape a gradual rise and fall in dynamics through the selection."
        case .pocket: "Alternate early and late attacks around the beat."
        }
    }
}
extension Explorer {
    func generatedMask(_ lane: Lane, bar: Int, index: Int, bank: Int) -> Int? {
        let variation = bank * 8 + index
        let cycle = scope.bars.firstIndex(of: bar) ?? 0
        var gen = rng(bank, index, lane, generator == .reply ? cycle / 2 : bar)
        var pattern = 0
        switch generator {
        case .euclidean:
            let weights = [5, 3, 7, 9, 4, 11, 6, 13]
            let pulses = ((weights[index % 8] + bank * 3 + (lane.isDrum ? lane.index * 3 : 0) - 1) % 15) + 1
            let phase = (bank * 5 + index * 3 + (lane.isDrum ? lane.index : 0)) % 16
            for i in 0..<16 where ((i + phase) * pulses) % 16 < pulses { pattern |= i.bit }
        case .syncopated:
            let density = gen.draw(5) * 7 - 14
            for i in 0..<16 where gen.draw(100) < [14, 27, 51, 68][i % 4] + density { pattern |= i.bit }
            if index % 2 == 0 { pattern |= 1 }
        case .reply:
            let accents = gen.shuffle(Array(1...7)).prefix(1 + gen.draw(4)).sorted()
            let call = [0] + accents
            let answer = call.dropLast().map { ($0 + (variation % 3) + 1) % 8 } + [6 + gen.draw(2)]
            let sides = cycle % 2 == 0 ? [call, answer] : [answer, call]
            for (half, hits) in sides.enumerated() {
                for position in hits { pattern |= (position + half * 8).bit }
            }
        default: return nil
        }
        return pattern
    }

    func expressionChanges(choice: Int, bar: Int, step: Int, original: (Int, Int, Int)) -> (Int, Int, Int) {
        let ordinal = scope.bars.firstIndex(of: bar) ?? 0
        let position = Double(ordinal * 16 + step) / Double(scope.bars.count * 16)
        switch generator {
        case .ghost:
            let strong = (step + choice / 3) % (choice % 2 == 0 ? 4 : 3) == 0
            return strong ? (7 + choice % 10, -2, 5) : (-22 - choice % 7 * 4, 4 + choice % 6, -18 - choice % 12)
        case .breathe:
            let phase = position * (choice % 2 == 0 ? 0.5 : 1) + Double(choice / 2 % 8) / 8
            let wave = sin(phase * 2 * Double.pi)
            return (Int(wave * Double(14 + choice % 12)), Int(-wave * 5), Int(wave * 14))
        case .pocket:
            let side = (step + choice / 4) % 4
            let speed = 6 + (choice % 4) * 5
            return ([5, -6, 2, -4][side], [0, speed, -speed, speed / 2][side], [0, -8, 4, -6][side])
        default: return original
        }
    }

    func harmonize(_ position: Int, index: Int, bank: Int) -> Chord {
        let scale = snapshot.scale
        let target = (index + bank * 3) % 7
        let left = scope.bars.count - position - 1
        var gen = rng(bank, index, nil, position)
        var degree = (target + [0, 4, 1, 5, 3, 0, 2, 6][left % 8]) % 7
        if left > 2 { degree = (degree + gen.draw(3)) % 7 }
        let ordinal = (degree + (snapshot.mode == .major ? 0 : 5)) % 7
        let qualities: [Quality] = [.maj7, .min7, .min7, .maj7, .seventh, .min7, .diminished]
        var pc = scale[degree]
        var quality = qualities[ordinal]
        if generator == .cadences {
            if left == 1 || scope.bars.count == 1 && index % 2 == 0 {
                pc = (scale[target] + 7).pc
                quality = index % 3 == 1 ? .sus4 : .seventh
            } else if left == 2 {
                pc = (scale[target] + 2).pc
                quality = .min7
            } else if (bank + index + position) % 2 == 1 {
                quality = quality == .maj7 ? .maj9 : (quality == .min7 ? .min9 : quality)
            }
        } else if generator == .shades {
            let colors: [Quality] = [.maj9, .min9, .sus2, .maj7, .sus4, .min7, .seventh]
            quality = colors[gen.draw(colors.count)]
            if (index + position) % 3 != 0 {
                pc = (snapshot.tonic + [1, 3, 5, 8, 10][gen.draw(5)]).pc
            }
        } else {
            let textures: [Quality] = [.sus2, .sus4, quality, quality, quality == .min7 ? .minor : .major]
            quality = textures[gen.draw(textures.count)]
        }
        return Chord(43 + (pc - 43).pc, quality)
    }

    func voicing(_ current: Chord, after previous: [Int], choice: Int) -> Chord {
        var variants: [Chord] = []
        for shift in [-12, 0, 12] {
            for inv in current.quality.intervals.indices {
                variants.append(
                    Chord(
                        (current.root + shift).chordRoot, current.quality, inversion: inv, spread: generator == .wide)
                )
            }
        }
        variants.sort { Chord.motion(previous, $0.voicing) < Chord.motion(previous, $1.voicing) }
        return variants[choice % variants.count]
    }
}
