import Foundation
import Testing
@testable import Composition

private struct Parsed: Decodable {
    struct SectionMarker: Decodable, Equatable {
        let tick: Int
        let name: String
        init(from decoder: Decoder) throws {
            var pair = try decoder.unkeyedContainer()
            tick = try pair.decode(Int.self)
            name = try pair.decode(String.self)
        }
    }
    var notes: [[Int]]
    var tracks: [String]
    var ends: [Int]
    var tempo: Int
    var meter: [Int]
    var markers: [SectionMarker]
}
private func parsed(_ p: Project, id: String? = nil) throws -> Parsed {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Music.mid")
    try MIDIFile.write(p, to: file, phrase: id)
    let runner = Process()
    runner.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    runner.arguments = [root.appending(path: "Scripts/check-midi.py").path, file.path, "--json"]
    let pipe = Pipe()
    runner.standardOutput = pipe
    try runner.run()
    let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
    runner.waitUntilExit()
    #expect(runner.terminationStatus == 0)
    return try JSONDecoder().decode(Parsed.self, from: bytes)
}
private func verify(_ p: Project, id: String? = nil) throws {
    let file = try parsed(p, id: id)
    let timeline: Timeline = id.map { Timeline.phrase(p.resolve($0)) } ?? .song(p)
    let expected = timeline.events.map { e in
        [e.track.index + 1, [10, 1, 2, 3, 4][e.track.id], e.note, e.velocity, e.tick, e.end]
    }.sorted { $0.lexicographicallyPrecedes($1) }
    #expect(file.notes == expected)
    #expect(file.tracks == ["Conductor", "Drums", "Bass", "Chords", "Lead", "Arp"])
    #expect(file.ends == Array(repeating: timeline.length, count: 6))
    #expect(file.tempo == Int((60_000_000.0 / Double(p.tempo)).rounded()))
    #expect(file.meter == [4, 2, 24, 8])
    #expect(file.markers.map(\.name) == timeline.markers.map(\.name))
    #expect(file.markers.map(\.tick) == timeline.markers.map(\.tick))
}

@Test func midiMatchesSongAndPhrase() throws {
    var p = Project.fourBarFixture
    p.tempo = 143; p.swing = 200 / 3
    let child = p.vary("A")
    p.arrangement[1].repeats = 2
    p.phrases[child]![.kick].muted = true
    p.phrases[child]![.lead].half = true
    p.phrases[child]!.mutedTracks[Track.arp.id] = true
    p.rack[0].mute = true; p.rack[1].solo = true; p.rack[3].gain = 0
    try p.editEvent(Address(.bass, 0, 1), in: "A", velocity: 121, gate: 100, offset: -28)
    try p.editEvent(Address(.lead, 2, 6), in: child, velocity: 44, gate: 37, offset: 30)
    try verify(p)
    try verify(p, id: child)
    #expect(try parsed(p).ends.last == 46080)
    try verify(Project(length: 8))
}
@Test func persistenceAndMissingInstrument() throws {
    var p = Project.fourBarFixture
    let id = p.vary("A")
    p.lock(Scope(id, 0...1, lanes: [.lead]), .pitch, true, whole: true)
    try p.borrowRhythm(.closed, to: .lead, in: id)
    try p.editEvent(
        Address(.bass, 0, 1), in: id, pitch: .relative(interval: 14, octaves: -2), velocity: 112, offset: -26)
    p.rack[2].sound = Sound(id: "aumu:DEADBEEF:01234567", name: "Missing synth", state: Data([0, 4, 5, 255, 4]))
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".vesper")
    defer { try? FileManager.default.removeItem(at: file) }
    try ProjectFile.save(p, to: file)
    p.master = 0.21
    try ProjectFile.save(p, to: file)
    let copy = try ProjectFile.open(file)
    #expect(copy == p)
    #expect(copy.resolve(id).events == p.resolve(id).events)
    let scope = Scope("A", p.bars, lanes: [.lead])
    let before = Explorer(p, scope, .pitch).generate(bank: 3, amount: 70)
    let after = Explorer(copy, scope, .pitch).generate(bank: 3, amount: 70)
    #expect(before.candidates.map(\.resolved.events) == after.candidates.map(\.resolved.events))
    #expect(copy.rack[2].sound?.state == p.rack[2].sound?.state)
}
@Test func rejectDamagedDocuments() throws {
    let normal = Project.fourBarFixture
    var broken: [Project] = []
    func reject(_ edit: (inout Project) -> Void) { var p = normal; edit(&p); broken.append(p) }
    reject { $0.formatVersion = 900 }
    reject { $0.generatorVersion = 0 }
    reject { $0.tempo = 0 }
    reject { $0.length = 0 }
    reject { $0.tonic = 13 }
    reject { $0.rack.removeLast() }
    reject { $0.rack[0].mapping = [22] }
    reject { $0.phrases["A"]?.parent = "A" }
    reject { $0.phrases["A"]?[.arp, 1].controls["direction"] = 5 }
    reject { $0.phrases["A"]?[.lead, 1].curve = Curve([]) }
    reject { $0.phrases["A"]?[.kick, 0].pattern = -3 }
    reject { $0.phrases["A"]?[.bass, 0].cells[0, default: Cell()].pitch = .absolute([36, 40]) }
    reject { $0.phrases["A"]?.harmony[0]?.rootOctave = 200 }
    reject { $0.arrangement = [] }
    reject { $0.arrangement[0].phrase = "NA" }
    for p in broken {
        let data = try JSONEncoder().encode(p)
        #expect(throws: ProjectIssue.self) { try ProjectFile.decode(data) }
    }
    #expect(throws: ProjectIssue.self) { try ProjectFile.decode(Data("bad".utf8)) }
}
@Test func exportedTracksFollowTheMixerAcrossPortBoundaries() throws {
    var p = Project.rackFixture
    let melody = p.duplicateTrack(.lead)
    let second = p.duplicateTrack(.drums)
    p[strip: melody].name = "Mélodie ♫"
    p[strip: second].name = "B kit"
    p.removeTrack(.bass)
    p.moveTrack(melody, to: 0)
    for i in 0..<13 {
        let t = p.addTrack(.notes, name: "Part \(i)")
        try p.enterNote(33 + i, in: Scope("A", 0...0, lanes: [t.lane], steps: 0...0), stack: false)
    }
    let data = try parsed(p)
    #expect(data.tracks == ["Conductor"] + p.rack.map(\.name))
    let timeline = Timeline.song(p)
    var index = 0, channels = [Track: Int](), ordinals = [Track: Int]()
    let pitched = [1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 14, 15, 16]
    for (i, track) in p.tracks.enumerated() {
        ordinals[track] = i + 1
        if track.role == .drums { channels[track] = 10 } else { channels[track] = pitched[index % 15]; index += 1 }
    }
    let expected = timeline.events.map { event in
        [ordinals[event.track]!, channels[event.track]!, event.note, event.velocity, event.tick, event.end]
    }.sorted { $0.lexicographicallyPrecedes($1) }
    #expect(data.notes == expected)
    #expect(data.ends == Array(repeating: timeline.length, count: p.rack.count + 1))
    #expect(data.tracks[1] == "Mélodie ♫")
}

@Test func tiedChordMIDIHasOneNotePairPerPitchAcrossBars() throws {
    var p = Project(length: 4, seed: 90210)
    for bar in p.bars { p.phrases["A"]![.chords, bar].pattern = 65535 }
    try p.setTie(in: "A", lane: .chords, bar: 0, step: 0, through: 3)
    let rows = try parsed(p, id: "A").notes
    #expect(rows.count == p.resolve().chords[0].voicing.count)
    #expect(rows.allSatisfy { $0[4] == 0 && $0[5] == 4 * barTicks })
    let child = p.vary("A")
    try p.setTie(in: child, lane: .chords, bar: 0, step: 0, through: 1)
    try verify(p)
    try verify(p, id: child)
}
