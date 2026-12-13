import Foundation

/// An audition never edits a project. The explicit Apply action uses one of these destinations.
package enum NoteDestination: Hashable, Sendable {
    case steps, hits, drum(LaneKind)
}

extension Project {
    /// Apply the choice in one edit. A drum conversion moves the current pulse to
    /// the requested lane, keeping the track slot, instrument, inserts and mix.
    @discardableResult
    package mutating func assignNote(_ note: Int, in scope: Scope, to destination: NoteDestination) throws -> Lane {
        guard (0...127).contains(note), let lane = scope.lanes.first, tracks.contains(lane.track),
            phrases[scope.id] != nil, scope.bars.allSatisfy(bars.contains)
        else { throw MusicError.blocked("Select a track and a MIDI note.") }
        if case .drum(let kind) = destination {
            guard kind.role == .drums else { throw MusicError.blocked("Choose a drum lane.") }
            let original = self[strip: lane.track].name
            let t = changeRole(lane.track, to: .drums, drumLane: kind)
            self[strip: t].mapping[kind.index] = note
            if !lane.isDrum && original == lane.track.role.rawValue {
                self[strip: t].name = suggestedName(kind.rawValue)
            }
            return Lane(t, kind)
        }
        let r = resolve(scope.id)
        var local = phrases[scope.id]!
        var count = 0
        for b in scope.bars {
            let bar = r[lane, b], source = r.phrase[lane, b]
            let positions = destination == .steps ? scope.steps.map(Array.init) ?? [] : bar.hits.map(\.step)
            guard !positions.isEmpty else { continue }
            guard positions.allSatisfy({ (0..<16).contains($0) }) else {
                throw MusicError.blocked("Select a valid step.")
            }
            guard !source.pitchLocked else {
                throw MusicError.blocked("Unlock pitch in bar \(b + 1) to change the note.")
            }
            if source.rhythmLocked && positions.contains(where: { bar[$0] == nil }) {
                throw MusicError.blocked("Unlock rhythm in bar \(b + 1) to add a note.")
            }
            var clip = local[lane, b]
            clip.keepNeighbours(of: Positions(positions), lane: lane, bar: b, in: r, project: self)
            for i in positions {
                clip.reserve(i, from: bar)
                var cell = clip.cells[i] ?? Cell()
                cell.on = true
                if bar[i] == nil { cell.fixed = true }
                cell.pitch = .absolute([note])
                cell.pitchPin = true
                clip.cells[i] = cell
                count += 1
            }
            local[lane, b] = clip
        }
        guard count > 0 else { throw MusicError.blocked("Choose a step or a bar with notes first.") }
        phrases[scope.id] = local
        return lane
    }
}
