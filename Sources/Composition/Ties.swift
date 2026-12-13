import Foundation

/// A tie owns the rest of its lane through the end of the last bar.
/// Underlying hits stay intact, including local overrides in variations.
package struct Tie: Sendable, Equatable {
    package let bar: Int
    package let step: Int
    package let lastBar: Int
    package let notes: [Int]
}

extension Project {
    /// The start must be a sounding attack. Passing nil clears an inherited
    /// or local tie at that position without touching the notes it covered.
    package mutating func setTie(in id: String, lane: Lane, bar: Int, step: Int, through end: Int?) throws {
        guard phrases[id] != nil, tracks.contains(lane.track), !lane.isDrum,
            bars.contains(bar), (0..<16).contains(step)
        else { throw MusicError.blocked("Select a note or chord to tie.") }
        let result = resolve(id)
        if let end {
            guard end > bar, bars.contains(end) else {
                throw MusicError.blocked("Choose a later bar in this section.")
            }
            guard result[lane, bar][step] != nil else {
                throw MusicError.blocked("Select a step that contains a note.")
            }
            if let tie = result[lane, bar].tie, tie.bar < bar || tie.step < step {
                throw MusicError.blocked("Untie the note from bar \(tie.bar + 1) first.")
            }
        } else if (result.phrase[lane, bar].cells[step]?.tieBars ?? 0) == 0 {
            return
        }
        let newEnd = end ?? bar
        let oldEnd = min(length - 1, bar + (result.phrase[lane, bar].cells[step]?.tieBars ?? 0))
        for b in bar...max(newEnd, oldEnd) {
            let clip = result.phrase[lane, b]
            guard !clip.rhythmLocked && !clip.expressionLocked else {
                throw MusicError.blocked("Unlock rhythm and expression in bar \(b+1) to edit this tie.")
            }
        }
        phrases[id]![lane, bar].cells[step, default: Cell()].tieBars = newEnd - bar
    }
}

extension ResolvedBar {
    mutating func resolveTie(_ previous: Tie?, bar: Int, clip: Clip, length: Int) {
        if let previous, previous.lastBar >= bar {
            tie = previous
        } else if let hit = hits.first(where: { (clip.cells[$0.step]?.tieBars ?? 0) > 0 }), bar + 1 < length {
            let end = min(bar + (clip.cells[hit.step]?.tieBars ?? 0), length - 1)
            tie = Tie(bar: bar, step: hit.step, lastBar: end, notes: hit.notes)
        }
    }

    func sounding(_ bar: Int) -> ArraySlice<Hit> {
        guard let tie else { return hits[...] }
        return tie.bar < bar ? [] : hits.prefix(while: { $0.step <= tie.step })
    }
}
