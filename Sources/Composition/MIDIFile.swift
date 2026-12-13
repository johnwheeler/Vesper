import Foundation

package enum MIDIFile {
    private struct Packet {
        let tick: Int
        let order: Int
        let bytes: [UInt8]
    }
    private static func variable(_ value: Int) -> [UInt8] {
        var result = [UInt8(value & 127)]
        var number = value >> 7
        while number > 0 { result.append(0x80 | UInt8(number & 127)); number >>= 7 }
        return result.reversed()
    }
    private static func big(_ value: Int, _ count: Int) -> [UInt8] {
        (0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }
    private static func meta(_ type: UInt8, _ payload: [UInt8]) -> [UInt8] {
        [0xff, type] + variable(payload.count) + payload
    }
    private static func chunk(_ name: String, _ packets: [Packet], end: Int) -> Data {
        var bytes = Data([0] + meta(3, Array(name.utf8)))
        var tick = 0
        for packet in packets.sorted(by: { ($0.tick, $0.order) < ($1.tick, $1.order) }) {
            bytes.append(contentsOf: variable(packet.tick - tick))
            bytes.append(contentsOf: packet.bytes)
            tick = packet.tick
        }
        bytes.append(contentsOf: variable(end - tick))
        bytes.append(contentsOf: [0xff, 0x2f, 0])
        return Data(Array("MTrk".utf8) + big(bytes.count, 4)) + bytes
    }
    package static func encode(_ p: Project, phrase id: String? = nil) throws -> Data {
        try ProjectFile.validate(p)
        if let id, p.phrases[id] == nil { throw ProjectIssue("Select an existing phrase to export.") }
        let timeline: Timeline = id.map { Timeline.phrase(p.resolve($0)) } ?? .song(p)
        guard p.rack.count < 65535 else { throw ProjectIssue("Too many tracks for a MIDI file.") }
        var file = Data(Array("MThd".utf8) + [0, 0, 0, 6, 0, 1] + big(p.rack.count + 1, 2) + big(ppq, 2))
        let tempo = Int((60_000_000.0 / Double(p.tempo)).rounded())
        var conductor = [
            Packet(tick: 0, order: 0, bytes: meta(0x51, big(tempo, 3))),
            Packet(tick: 0, order: 1, bytes: meta(0x58, [4, 2, 24, 8])),
        ]
        for marker in timeline.markers {
            conductor.append(Packet(tick: marker.tick, order: 2, bytes: meta(0x06, Array(marker.name.utf8))))
        }
        file += chunk("Conductor", conductor, end: timeline.length)
        let grouped = Dictionary(grouping: timeline.events, by: \.track)
        let pitched = (0..<16).filter { $0 != 9 }
        var kit = 0, melody = 0
        for strip in p.rack {
            let track = strip.track
            var packets: [Packet] = []
            let channel: UInt8
            let port: Int
            if track.role == .drums {
                channel = 9; port = kit; kit += 1
            } else {
                channel = UInt8(pitched[melody % pitched.count]); port = melody / pitched.count; melody += 1
            }
            if port > 0 {
                packets.append(Packet(tick: 0, order: -1, bytes: meta(0x21, [UInt8(port % 128)])))
            }
            for e in grouped[track] ?? [] {
                packets.append(
                    Packet(tick: e.tick, order: 1, bytes: [0x90 | channel, UInt8(e.note), UInt8(e.velocity)]))
                packets.append(Packet(tick: e.end, order: 0, bytes: [0x80 | channel, UInt8(e.note), 0]))
            }
            file += chunk(strip.name, packets, end: timeline.length)
        }
        return file
    }
    package static func write(_ p: Project, to url: URL, phrase id: String? = nil) throws {
        try encode(p, phrase: id).write(to: url, options: .atomic)
    }
}
