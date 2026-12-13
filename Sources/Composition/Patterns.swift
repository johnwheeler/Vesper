import Foundation

package enum StartPattern: String, CaseIterable, Sendable {
    case four = "Four on the floor", broken = "Broken beat", half = "Half-time"
    case sustain = "Sustained", offbeat = "Offbeat", rolling = "Rolling"
    case hold = "Hold", stab = "Stab"
    case hook = "Hook", pulse = "Pulse", echo = "Echo"
    case eighths = "Eighths", sixteenths = "Sixteenths"
    case garage = "Two-step", clave = "Clave", bounce = "Bounce", train = "Gallop", sparse = "Space"
    case tresillo = "Tresillo", cascade = "Cascade", answer = "Answer", rush = "Pickup"
    package static func choices(_ track: Track) -> [StartPattern] {
        switch track.role {
        case .drums: [.four, .broken, .half, .garage, .clave, .bounce]
        case .bass: [.rolling, .offbeat, .sustain, .tresillo, .train, .sparse, .eighths]
        case .chords: [.offbeat, .hold, .stab, .tresillo, .answer, .sparse]
        case .lead: [.hook, .pulse, .echo, .answer, .rush, .cascade, .sparse]
        case .arp: [.eighths, .sixteenths, .train, .cascade, .tresillo, .rush]
        case .notes: [.hold, .pulse, .offbeat, .tresillo, .eighths, .sixteenths]
        }
    }
    package func steps(_ lane: Lane) -> Int {
        let hits: [Int]
        switch self {
        case .four: hits = [[1, 5, 9, 13], [5, 13], [3, 7, 11, 15], [], []][lane.index]
        case .broken:
            hits = [[1, 4, 7, 11, 12, 15], [5, 13], [1, 3, 6, 9, 11, 14], [7, 15], [4, 12, 16]][lane.index]
        case .half: hits = [[1, 7, 12], [9], [1, 3, 5, 7, 11, 13, 15, 16], [4, 14], [6, 8, 12]][lane.index]
        case .garage: hits = [[1, 7, 11], [5, 13], [3, 6, 8, 11, 14, 16], [7, 15], [4, 10, 12]][lane.index]
        case .clave:
            hits = [[1, 7, 9, 15], [4, 11, 13], [1, 3, 5, 9, 11, 13], [8, 16], [1, 4, 7, 11, 13]][lane.index]
        case .bounce:
            hits =
                [[1, 4, 8, 11, 15], [5, 12, 13], [1, 3, 4, 7, 9, 10, 11, 15], [6, 14], [2, 8, 16]][lane.index]
        case .tresillo: hits = [1, 4, 7, 9, 12, 15]
        case .train: hits = [1, 3, 4, 5, 7, 8, 9, 11, 12, 13, 15, 16]
        case .sparse: hits = [1, 11]
        case .cascade: hits = [1, 2, 3, 6, 7, 10, 11, 12, 15]
        case .answer: hits = [3, 6, 9, 12, 13, 15]
        case .rush: hits = [1, 5, 10, 12, 14, 15, 16]
        case .sustain, .hold: hits = [1]
        case .offbeat: hits = [3, 7, 11, 15]
        case .rolling: hits = [1, 4, 7, 9, 12, 15]
        case .stab: hits = [1, 4, 8, 11, 14]
        case .hook: hits = [1, 4, 7, 11, 15]
        case .pulse: hits = [1, 3, 5, 7, 9, 12, 14]
        case .echo: hits = [2, 5, 8, 10, 13, 16]
        case .eighths: hits = [1, 3, 5, 7, 9, 11, 13, 15]
        case .sixteenths: hits = Array(1...16)
        }
        return mask(hits)
    }
}
