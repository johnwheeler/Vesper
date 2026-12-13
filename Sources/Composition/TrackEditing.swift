import Foundation

extension Project {
    package func suggestedName(_ base: String) -> String {
        let names = Set(rack.map(\.name))
        if !names.contains(base) { return base }
        var suffix = 2
        while names.contains("\(base) \(suffix)") { suffix += 1 }
        return "\(base) \(suffix)"
    }
    @discardableResult
    package mutating func addTrack(_ role: Role, name: String = "", after: Track? = nil) -> Track {
        let track = Track(nextTrackID, role)
        nextTrackID += 1
        var strip = Strip(track)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        strip.name = trimmed.isEmpty ? suggestedName(role.rawValue) : String(trimmed.prefix(80))
        let position = after.flatMap { tracks.firstIndex(of: $0) }.map { $0 + 1 } ?? rack.count
        rack.insert(strip, at: position)
        return track
    }
    @discardableResult
    package mutating func duplicateTrack(_ t: Track) -> Track {
        var strip = self[strip: t]
        let name = suggestedName(String(strip.name.prefix(70)))
        let copy = addTrack(t.role, name: name, after: t)
        strip.track = copy
        strip.name = name
        strip.effects = strip.effects.map { $0.copy() }
        self[strip: copy] = strip
        for id in phrases.keys {
            var local = phrases[id]!
            for (from, to) in zip(t.lanes, copy.lanes) { local.parts[to.key] = local.parts[from.key] }
            local.mutedTracks[copy.id] = local.mutedTracks[t.id]
            phrases[id] = local
        }
        return copy
    }
    package mutating func moveTrack(_ t: Track, to index: Int) {
        guard rack.indices.contains(index), let from = tracks.firstIndex(of: t), from != index else { return }
        let strip = rack.remove(at: from)
        rack.insert(strip, at: index)
    }
    /// Materialize dependents before their drum source disappears. Each phrase reads the same
    /// pre-edit snapshot, including variations with an inherited link and a local kick override.
    private mutating func releaseDependents(_ t: Track) {
        if t.role == .chords {
            for id in phrases.keys {
                for lane in lanes where lane.kind == .arp && phrases[id]?[lane].voicingSource == t.id {
                    phrases[id]![lane].voicingSource = nil
                }
            }
        }
        guard t.role == .drums else { return }
        let before = self
        for id in phrases.keys {
            let phrase = before.inherited(id)
            let affected = before.lanes.filter {
                phrase[$0].drumSource == t.id && (phrase[$0].rhythm ?? .none) != .none
            }
            if affected.isEmpty { continue }
            let r = before.resolve(id)
            for lane in affected {
                for b in bars {
                    let mask = r[lane, b].mask
                    var clip = phrases[id]![lane, b]
                    clip.pattern = mask
                    for i in 0..<16 where phrase[lane, b].cells[i]?.on != nil {
                        clip.cells[i, default: Cell()].on = mask.has(i)
                    }
                    phrases[id]![lane, b] = clip
                }
                phrases[id]![lane].half = false
                phrases[id]![lane].rhythm = RhythmLink.none
                phrases[id]![lane].drumSource = nil
            }
        }
    }
    package mutating func removeTrack(_ t: Track) {
        guard tracks.contains(t) else { return }
        releaseDependents(t)
        for bus in buses {
            var chain = self[effects: bus]
            for i in chain.indices where chain[i].sidechain == t.id { chain[i].sidechain = nil }
            self[effects: bus] = chain
        }
        rack.removeAll { $0.track == t }
        for key in phrases.keys {
            for lane in t.lanes { phrases[key]!.parts[lane.key] = nil }
            phrases[key]!.mutedTracks[t.id] = nil
        }
    }
    /// Preserve the instrument, inserts, mix and pulse. The incoming generator owns the pitches.
    /// Free MIDI instead captures what is sounding, including individual chord voicings.
    @discardableResult
    package mutating func changeRole(_ t: Track, to role: Role, drumLane: LaneKind = .kick) -> Track {
        guard t.role != role, let index = tracks.firstIndex(of: t) else { return t }
        let target = Track(t.id, role)
        let destination = role == .drums && drumLane.role == .drums ? Lane(target, drumLane) : target.lane
        releaseDependents(t)
        let before = self
        for key in phrases.keys {
            let r = before.resolve(key)
            let from = t.lane
            var local = phrases[key]!
            let part = r.phrase[from]
            var replacement = Part()
            replacement.muted = part.muted
            for b in bars {
                let bar = r[from, b]
                let source = part.bars[b] ?? Clip()
                var c = Clip()
                c.pattern = bar.mask
                if source.rhythmLocked { c.rhythmFreeze = bar.mask }
                if source.expressionLocked { c.expressionFreeze = source.expressionFreeze }
                for (i, cell) in source.cells where cell.fixed == true {
                    c.cells[i, default: Cell()].fixed = true
                    c.cells[i, default: Cell()].on = bar.mask.has(i)
                }
                for h in bar.hits {
                    var cell = c.cells[h.step] ?? Cell()
                    if role == .notes { cell.pitch = .absolute(h.notes) }
                    let old = source.cells[h.step]
                    cell.velocity = h.base.velocity
                    cell.gate = h.base.gate
                    if role != .drums { cell.tieBars = old?.tieBars }
                    cell.offset = h.base.offset
                    cell.velocityPin = old?.velocityPin
                    cell.gatePin = old?.gatePin
                    cell.offsetPin = old?.offsetPin
                    c.cells[h.step] = cell
                }
                if r.phrase.parent == nil || local[from].bars[b] != nil || local[from].rhythm != nil
                    || local[from].half != nil || role == .notes || (part.rhythm ?? .none) != .none
                {
                    replacement.bars[b] = c
                }
            }
            for lane in t.lanes { local.parts[lane.key] = nil }
            local[destination] = replacement
            phrases[key] = local
        }
        if rack[index].name == t.role.rawValue { rack[index].name = suggestedName(role.rawValue) }
        rack[index].track = target
        rack[index].mapping = role == .drums ? Strip.drumMap : []
        return target
    }
}
