import Foundation

package struct ProjectIssue: LocalizedError, Sendable {
    package let message: String
    package var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}
package enum ProjectFile {
    private struct Version: Decodable { var formatVersion: Int; var generatorVersion: Int }
    package static func encode(_ project: Project) throws -> Data {
        try validate(project)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(project)
    }
    package static func decode(_ bytes: Data) throws -> Project {
        do {
            let decoder = JSONDecoder()
            let version = try decoder.decode(Version.self, from: bytes)
            guard version.formatVersion == 3, version.generatorVersion == 2 else {
                throw ProjectIssue(
                    "Unsupported project format \(version.formatVersion) or generator \(version.generatorVersion). Vesper requires project format 3 and generator 2."
                )
            }
            let p = try decoder.decode(Project.self, from: bytes)
            try validate(p)
            return p
        } catch let issue as ProjectIssue { throw issue } catch DecodingError.keyNotFound(let key, _) {
            throw ProjectIssue("Incomplete Vesper project. Missing “\(key.stringValue)”.")
        } catch {
            throw ProjectIssue("This file isn’t a readable Vesper project. The current project hasn’t changed.")
        }
    }
    package static func save(_ p: Project, to url: URL) throws { try encode(p).write(to: url, options: .atomic) }
    package static func open(_ url: URL) throws -> Project {
        try decode(Data(contentsOf: url, options: .mappedIfSafe))
    }
    package static func validate(_ p: Project) throws {
        func require(_ valid: Bool, _ name: String) throws {
            guard valid else {
                throw ProjectIssue("Invalid \(name) in this project. The current project hasn’t changed.")
            }
        }
        try require(p.formatVersion == 3 && p.generatorVersion == 2, "version")
        try require([1, 2, 4, 8].contains(p.length), "phrase length")
        try require(
            (60...200).contains(p.tempo) && (0...11).contains(p.tonic) && (50...70).contains(p.swing),
            "tempo, key or swing")
        let trackIDs = Set(p.rack.map(\.id))
        try require(trackIDs.count == p.rack.count && (0...1).contains(p.master) && p.returns.count == 2, "mixer")
        try require(
            (0..<Int(Int32.max)).contains(p.nextTrackID)
                && trackIDs.allSatisfy { (0..<p.nextTrackID).contains($0) }, "track identity")
        let lanes = Dictionary(uniqueKeysWithValues: p.lanes.map { ($0.key, $0) })
        let drums = Set(p.tracks.filter { $0.role == .drums }.map(\.id))
        var inserts = Set<UUID>()
        for bus in p.buses {
            for fx in p[effects: bus] {
                try require(inserts.insert(fx.id).inserted && (0...1).contains(fx.mix), "effect")
                if let key = fx.sidechain {
                    try require(trackIDs.contains(key) && key != bus.slot, "sidechain source")
                }
                try require(!fx.plugin.id.isEmpty && !fx.plugin.name.isEmpty, "plug-in reference")
            }
        }
        for bus in p.returns { try require((0...1).contains(bus.gain), "return level") }
        for entry in p.rack {
            try require(
                (0...1).contains(entry.gain) && entry.mapping.count == (entry.track.role == .drums ? 5 : 0)
                    && entry.mapping.allSatisfy { (0...127).contains($0) },
                "\(entry.name) mix or MIDI mapping")
            try require(
                (1...80).contains(entry.name.count)
                    && !entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && (-1...1).contains(entry.pan) && entry.sends.count == 2
                    && entry.sends.allSatisfy { (0...1).contains($0) }
                    && entry.feel.valid && (0..<p.nextTrackID).contains(entry.seedID), "track parameters")
            if let sound = entry.sound {
                try require(!sound.id.isEmpty && !sound.name.isEmpty, "instrument reference")
            }
        }
        try require(p.phrases["A"] != nil && !p.arrangement.isEmpty, "master phrase or arrangement")
        try require(Set(p.arrangement.map(\.id)).count == p.arrangement.count, "section IDs")
        var total = 0
        for card in p.arrangement {
            try require((1...8).contains(card.repeats) && p.phrases[card.phrase] != nil, "section or repeat count")
            total += card.repeats * p.ticks
            try require(total <= 0x0fff_ffff, "song length for MIDI")
        }
        for (id, phrase) in p.phrases {
            try require(id == phrase.id && !id.isEmpty && !phrase.lineage.isEmpty, "phrase ID")
            try require(
                phrase.parent == nil || (id != "A" && phrase.parent == "A"), "phrase parent or inheritance cycle")
            try require(phrase.mutedTracks.keys.allSatisfy { trackIDs.contains($0) }, "section mute")
            if phrase.parent == nil {
                try require(
                    p.bars.allSatisfy { phrase.harmony[$0]?.root != nil && phrase.harmony[$0]?.quality != nil },
                    "incomplete harmony in \(id)")
            }
            for (b, c) in phrase.harmony {
                try require((0...6).contains(c.rootOctave ?? 3), "chord register in \(id)")
                try require(
                    p.bars.contains(b) && (12...95).contains(c.root ?? 48) && (0...4).contains(c.inversion ?? 0),
                    "chord or inversion in \(id)")
            }
            for (key, part) in phrase.parts {
                guard let lane = lanes[key] else { throw ProjectIssue("Unknown part “\(key)”.") }
                if let link = part.rhythm, link != .none {
                    try require(
                        RhythmLink.supported(lane).contains(link) && drums.contains(part.drumSource ?? -1),
                        "rhythm link to \(key)")
                } else {
                    try require(part.drumSource == nil, "unused rhythm donor")
                }
                if let source = part.voicingSource {
                    try require(
                        part.harmonic == true && lane.kind == .arp && p.tracks.contains(Track(source, .chords)),
                        "voicing source")
                }
                if part.harmonic != nil {
                    try require([.bass, .lead, .arp].contains(lane.kind) || part.harmonic == true, "harmonic link")
                }
                for (b, c) in part.bars {
                    try require(p.bars.contains(b), "bar in \(key)")
                    try validate(c, in: p, lane: lane)
                }
            }
        }
    }
    private static func validate(_ c: Clip, in p: Project, lane: Lane) throws {
        let error = ProjectIssue("Invalid step, lock, pitch or control. No changes were made.")
        func notes(_ list: [Int]) -> Bool {
            (1...(lane.allowsChords ? 8 : 1)).contains(list.count) && Set(list).count == list.count
                && list.allSatisfy { (0...127).contains($0) }
        }
        func expression(_ v: Int?, _ g: Int?, _ o: Int?) -> Bool {
            (1...127).contains(v ?? 96) && (5...100).contains(g ?? 75) && (-60...60).contains(o ?? 0)
        }
        func pitch(_ value: Pitch) -> Bool {
            switch value {
            case .absolute(let list): return notes(list)
            case .relative(let interval, let octaves):
                return (-127...127).contains(interval) && (-10...10).contains(octaves)
            case .fitted(let interval, _): return (-127...127).contains(interval)
            case .voiced(let index, let octave): return (0...7).contains(index) && (-2...2).contains(octave)
            case .chord(let inversion, _, let register):
                return lane.kind == .chords && (0...4).contains(inversion) && (-2...2).contains(register)
            case .automatic: return true
            }
        }
        guard (0...65535).contains(c.pattern ?? 0), (-1...65535).contains(c.rhythmFreeze ?? 0),
            (0...65535).contains(c.heldMask ?? 0), (0...65535).contains(c.sequencePins ?? 0)
        else { throw error }
        if let curve = c.curve {
            guard curve.points.count == 5, curve.points.allSatisfy({ (0...100).contains($0) }),
                p.bars.contains(curve.start),
                p.bars.contains(curve.end), curve.start <= curve.end
            else { throw ProjectIssue("Invalid lead contour.") }
        }
        for (name, v) in c.controls {
            guard let control = Control(rawValue: name), control.range.contains(v) else {
                throw ProjectIssue("Invalid control “\(name)”.")
            }
        }
        if let sequence = c.sequence { guard sequence.count <= 16, sequence.allSatisfy(pitch) else { throw error } }
        for (step, cell) in c.cells {
            guard (0...15).contains(step), expression(cell.velocity, cell.gate, cell.offset),
                (0...7).contains(cell.tieBars ?? 0), (!lane.isDrum || cell.tieBars == nil),
                pitch(cell.pitch ?? .automatic)
            else { throw error }
        }
        for table in [c.pitchFreeze, c.heldPitches, c.unlinkedPitches].compactMap({ $0 }) {
            for (key, list) in table {
                if key == 16 && list.isEmpty { continue }
                guard (0...15).contains(key), notes(list) else { throw error }
            }
        }
        for table in [c.expressionFreeze, c.heldExpression].compactMap({ $0 }) {
            for (key, e) in table {
                guard (0...16).contains(key), expression(e.velocity, e.gate, e.offset) else { throw error }
            }
        }
    }
}
