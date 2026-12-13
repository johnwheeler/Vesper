import Foundation

package enum Bus: Hashable, Sendable {
    case track(Track), auxiliary(Int), master
    package var slot: Int {
        switch self {
        case .track(let t): t.id
        case .master: -1
        case .auxiliary(let n): -2 - n
        }
    }
    package static let returnA = Bus.auxiliary(0)
    package static let returnB = Bus.auxiliary(1)
}

package struct Insert: Identifiable, Codable, Equatable, Sendable {
    package var id = UUID()
    package var plugin: Sound
    package var bypass = false
    package var mix = 1.0
    package var sidechain: Int?
    package var name: String { plugin.name }
    package init(plugin: Sound) {
        self.plugin = plugin
    }
    package func copy() -> Insert {
        var i = self
        i.id = UUID()
        return i
    }
}

package struct ReturnBus: Codable, Equatable, Sendable {
    package var gain = 0.70
    package var mute = false
    package var effects: [Insert] = []
}

package struct Strip: Codable, Equatable, Sendable, Identifiable {
    package var track: Track
    package var id: Int { track.id }
    package var name: String
    package var sound: Sound?
    package var instrument: String { sound?.name ?? "Add instrument" }
    package var gain: Double
    package var pan = 0.0
    package var mute = false
    package var solo = false
    package var sends = [0.0, 0.0]
    package var effects: [Insert] = []
    package var feel = Feel()
    package var mapping: [Int]
    // Duplicating a track preserves its random stream until the musician rerolls it.
    package var seedID: Int
    package static let drumMap = [36, 39, 42, 46, 75]
    init(_ track: Track) {
        self.track = track
        name = track.role.rawValue
        seedID = track.id
        gain = [0.72, 0.60, 0.48, 0.40, 0.22, 0.45][track.role.index]
        mapping = track.role == .drums ? Self.drumMap : []
    }
}
extension Project {
    package var tracks: [Track] { rack.map(\.track) }
    package var lanes: [Lane] { tracks.flatMap(\.lanes) }
    package var buses: [Bus] { tracks.map(Bus.track) + [.returnA, .returnB, .master] }
    package func name(_ bus: Bus) -> String {
        switch bus {
        case .track(let t): self[strip: t].name
        case .auxiliary(let i): i == 0 ? "Return A" : "Return B"
        case .master: "Master"
        }
    }
    package subscript(strip t: Track) -> Strip {
        // SwiftUI may finish a transition on a row already removed by Undo.
        get { rack.first { $0.track == t } ?? Strip(t) }
        set {
            if let index = rack.firstIndex(where: { $0.track == t }) { rack[index] = newValue }
        }
    }
    package subscript(effects bus: Bus) -> [Insert] {
        get {
            switch bus {
            case .track(let t): self[strip: t].effects
            case .auxiliary(let i): returns[i].effects
            case .master: masterEffects
            }
        }
        set {
            switch bus {
            case .track(let t): self[strip: t].effects = newValue
            case .auxiliary(let i): returns[i].effects = newValue
            case .master: masterEffects = newValue
            }
        }
    }
}
