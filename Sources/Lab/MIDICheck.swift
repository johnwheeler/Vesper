import Foundation
import Composition
import AudioToolbox

extension Lab {
    static let testSampler = Sound(id: "61756D75:73616D70:6170706C", name: "Apple: AUSampler")
    static func testGrid() -> Project {
        var p = Project(name: "MIDI check", length: 4, seed: 558)
        for t in p.tracks {
            let pattern = StartPattern.choices(t)[0]
            for b in p.bars {
                for lane in t.lanes { p.phrases["A"]![lane, b].pattern = pattern.steps(lane) }
            }
        }
        return p
    }
    static func midiCheck(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var p = testGrid()
        let b = p.vary("A")
        p.phrases[b]![.kick].muted = true
        p.arrangement.append(Section("A"))
        try p.setTie(in: "A", lane: .chords, bar: 0, step: 2, through: 2)
        try p.setTie(in: b, lane: .chords, bar: 0, step: 2, through: nil)
        try p.setTie(in: b, lane: .lead, bar: 0, step: 0, through: 3)
        try write(p, folder: folder)
    }
    static func write(_ p: Project, folder: URL) throws {
        let url = folder.appending(path: p.name + ".vesper")
        let mid = folder.appending(path: p.name + ".mid")
        try ProjectFile.save(p, to: url)
        let reopened = try ProjectFile.open(url)
        guard reopened == p else { throw Check.failed("Round trip changed the test grid") }
        try MIDIFile.write(reopened, to: mid)
        try sequencerCheck(mid, project: p)
    }
    static func sequencerCheck(_ file: URL, project: Project) throws {
        var sequence: MusicSequence?
        guard NewMusicSequence(&sequence) == noErr, let sequence else {
            throw Check.failed("MusicSequence unavailable")
        }
        defer { DisposeMusicSequence(sequence) }
        let code = MusicSequenceFileLoad(sequence, file as CFURL, .midiType, [])
        guard code == noErr else { throw Check.failed("Apple sequencer import failed \(code)") }
        var tracks: UInt32 = 0
        MusicSequenceGetTrackCount(sequence, &tracks)
        var notes: [[Int]] = []
        for index in 0..<tracks {
            var track: MusicTrack?
            MusicSequenceGetIndTrack(sequence, index, &track)
            var iterator: MusicEventIterator?
            guard let track, NewMusicEventIterator(track, &iterator) == 0, let it = iterator else { continue }
            defer { DisposeMusicEventIterator(it) }
            var has: DarwinBoolean = false
            while MusicEventIteratorHasCurrentEvent(it, &has) == 0 && has.boolValue {
                var beat: MusicTimeStamp = 0
                var kind: MusicEventType = 0
                var ptr: UnsafeRawPointer?
                var size: UInt32 = 0
                if MusicEventIteratorGetEventInfo(it, &beat, &kind, &ptr, &size) == 0,
                    kind == kMusicEventType_MIDINoteMessage, let ptr
                {
                    let note = ptr.loadUnaligned(as: MIDINoteMessage.self)
                    notes.append([
                        Int(note.channel) + 1, Int(note.note), Int(note.velocity), Int((beat * 960).rounded()),
                        Int((Double(note.duration) * 960).rounded()),
                    ])
                }
                MusicEventIteratorNextEvent(it)
            }
        }
        let timeline = Timeline.song(project)
        var channels = [Track: Int]()
        var index = 0
        let available = (1...16).filter { $0 != 10 }
        for track in project.tracks {
            if track.role == .drums {
                channels[track] = 10
            } else {
                channels[track] = available[index % available.count]; index += 1
            }
        }
        let expected = timeline.events.map { e in [channels[e.track]!, e.note, e.velocity, e.tick, e.duration] }
        let sort: ([Int], [Int]) -> Bool = { $0.lexicographicallyPrecedes($1) }
        guard notes.sorted(by: sort) == expected.sorted(by: sort) else {
            throw Check.failed("Imported MIDI mismatch \(notes.count) vs \(expected.count)")
        }
        print(
            "Apple MusicSequence imported", file.lastPathComponent, "·", notes.count, "notes match ·",
            timeline.length, "ticks")
    }
}
