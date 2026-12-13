import Foundation

/// A musical role decides how the pattern produces notes. The instrument is selected separately.
package enum Role: String, Codable, CaseIterable, Sendable {
    case drums = "Drums", bass = "Bass", chords = "Chords", lead = "Lead", arp = "Arp", notes = "Free MIDI"
    package var index: Int { Self.allCases.firstIndex(of: self)! }
    package var detail: String {
        switch self {
        case .drums: "Five independent percussion lanes with MIDI mapping."
        case .bass: "Follow roots and fifths, or interlock with any kick."
        case .chords: "Play the harmony with inversions and open voicings."
        case .lead: "Shape a melody with a contour, register and phrasing."
        case .arp: "Turn chord tones into rhythmic runs across octaves."
        case .notes: "Place your own notes and chords independent of the key."
        }
    }
    package var kinds: [LaneKind] { LaneKind.allCases.filter { $0.role == self } }
}
/// The slot is a persistent address. It never depends on a track's position in the rack.
package struct Track: Hashable, Codable, Identifiable, Sendable {
    package let index: Int
    package let role: Role
    package var id: Int { index }
    package init(_ index: Int, _ role: Role) { self.index = index; self.role = role }
    package var lanes: [Lane] { role.kinds.map { Lane(self, $0) } }
    package var lane: Lane { lanes[0] }
    package static let drums = Track(0, .drums)
    package static let bass = Track(1, .bass)
    package static let chords = Track(2, .chords)
    package static let lead = Track(3, .lead)
    package static let arp = Track(4, .arp)
    package static let starter: [Track] = [.drums, .bass, .chords, .lead, .arp]
}

package enum LaneKind: String, Codable, CaseIterable, Sendable {
    case kick = "Kick", clap = "Clap", closed = "Closed hat", open = "Open hat", perc = "Percussion"
    case bass = "Bass", chords = "Chords", lead = "Lead", arp = "Arp", notes = "Free MIDI"
    package var role: Role {
        switch self {
        case .bass: .bass
        case .chords: .chords
        case .lead: .lead
        case .arp: .arp
        case .notes: .notes
        default: .drums
        }
    }
    package var index: Int { Self.allCases.firstIndex(of: self)! }
}

package struct Lane: Hashable, Codable, Sendable {
    package let track: Track
    package let kind: LaneKind
    package init(_ track: Track, _ kind: LaneKind) {
        self.track = track
        self.kind = kind
    }
    package var key: String { "\(track.id).\(kind.rawValue)" }
    package var index: Int { kind.index }
    package var isDrum: Bool { track.role == .drums }
    package var allowsChords: Bool { kind == .chords || kind == .notes }
    package var gate: Int { [65, 60, 42, 85, 50, 70, 55, 75, 45, 80][index] }
    package static let kick = Lane(.drums, .kick)
    package static let clap = Lane(.drums, .clap)
    package static let closed = Lane(.drums, .closed)
    package static let open = Lane(.drums, .open)
    package static let perc = Lane(.drums, .perc)
    package static let bass = Track.bass.lane
    package static let chords = Track.chords.lane
    package static let lead = Track.lead.lane
    package static let arp = Track.arp.lane
    package static let starter = Track.starter.flatMap(\.lanes)
}
