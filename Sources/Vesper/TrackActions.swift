import SwiftUI
import Composition
import StudioHost

enum TrackDialog: Identifiable {
    case add, settings(Track), remove(Track)
    var id: String {
        switch self {
        case .add: "add"
        case .settings(let t): "settings\(t.id)"
        case .remove(let t): "remove\(t.id)"
        }
    }
}

extension Workbench {
    func normalizeSelection(_ focus: Track? = nil) {
        let new = focus ?? track.flatMap { current in project.tracks.first { $0.id == current.id } }
        if let new, new != track {
            select(new.lane, all: new.role == .drums)
        } else if new == nil && track != nil {
            select(project.tracks.first?.lane)
        }
        if case .track(let t) = mixer {
            mixer = .trackIfPresent(project.tracks.first { $0.id == t.id } ?? track)
        }
        if let focus, showMixer { mixer = .track(focus) }
        if let grooveTrack, !project.tracks.contains(grooveTrack) { self.grooveTrack = nil }
        if let keyboard, !project.tracks.contains(keyboard.lane.track) { closeKeys() }
        if let openLinks, !project.tracks.contains(openLinks.track) { self.openLinks = nil }
    }
    func openMixer(_ bus: Bus? = nil) {
        guard !browsing else { return }
        grooveTrack = nil
        mixer = bus ?? .trackIfPresent(track)
        if processors.isEmpty { scan() }
    }
    func addTrack(
        _ role: Role, name: String = "", pattern: StartPattern? = nil, sound: Sound? = nil
    ) {
        let id = project.nextTrackID
        changeRack(
            "Add track", requiring: sound == nil ? nil : .instrument(id),
            selectAfter: { p in p.tracks.first { $0.id == id } }
        ) { p in
            let t = p.addTrack(role, name: name)
            p[strip: t].sound = sound
            if let pattern {
                for b in p.bars {
                    for lane in t.lanes { p.phrases["A"]![lane, b].pattern = pattern.steps(lane) }
                }
            }
        }
    }
    func duplicateTrack(_ t: Track) {
        let id = project.nextTrackID
        changeRack("Duplicate track", selectAfter: { p in p.tracks.first { $0.id == id } }) {
            _ = $0.duplicateTrack(t)
        }
    }
    func removeTrack(_ t: Track) {
        let index = project.tracks.firstIndex(of: t) ?? 0
        changeRack(
            "Remove track", selectAfter: { p in p.rack.isEmpty ? nil : p.rack[min(index, p.rack.count - 1)].track }
        ) {
            $0.removeTrack(t)
        }
    }
    func settings(_ t: Track, name: String, role: Role, sound: Sound?) {
        changeRack(
            "Edit track", requiring: sound == nil ? nil : .instrument(t.id),
            selectAfter: { p in p.tracks.first { $0.id == t.id } }
        ) { p in
            let target = p.changeRole(t, to: role)
            let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty && text != project[strip: t].name { p[strip: target].name = String(text.prefix(80)) }
            p[strip: target].sound = sound
        }
    }
    func moveTrack(_ t: Track, by amount: Int) {
        guard let i = project.tracks.firstIndex(of: t) else { return }
        edit("Move track") { $0.moveTrack(t, to: i + amount) }
    }
    func addEffect(_ effect: Insert, to bus: Bus) {
        changeRack("Add " + effect.name, requiring: .effect(effect.id)) {
            $0[effects: bus].append(effect)
        }
    }
    func changeEffect(_ id: UUID, on bus: Bus, _ update: (inout Insert) -> Void) {
        guard let index = project[effects: bus].firstIndex(where: { $0.id == id }) else { return }
        var p = project
        update(&p[effects: bus][index])
        commit("Adjust " + p[effects: bus][index].name, to: p, reschedule: false)
    }
    func moveEffect(_ id: UUID, on bus: Bus, by delta: Int) {
        guard let index = project[effects: bus].firstIndex(where: { $0.id == id }),
            project[effects: bus].indices.contains(index + delta)
        else { return }
        changeRack("Reorder inserts") { $0[effects: bus].swapAt(index, index + delta) }
    }
    func removeEffect(_ id: UUID, from bus: Bus) {
        changeRack("Remove insert") { $0[effects: bus].removeAll { $0.id == id } }
    }
    func setFeel(_ t: Track, _ update: (inout Feel) -> Void) {
        edit("Change groove") { update(&$0[strip: t].feel) }
    }
}

extension Bus {
    static func trackIfPresent(_ t: Track?) -> Self { t.map(Bus.track) ?? .master }
    var color: Color {
        switch self {
        case .track(let t): t.color
        case .auxiliary(let n): n == 0 ? Color(rgb: 0x9CCEFF) : Color(rgb: 0xE1A8FF)
        case .master: .sea
        }
    }
}

struct TrackMenu: View {
    let w: Workbench
    let t: Track
    var body: some View {
        Button("Name & musical role…", systemImage: "pencil") { w.trackDialog = .settings(t) }
        Button("Audition notes…", systemImage: "pianokeys") { w.openKeys(w.track == t ? w.lane : t.lane) }
        Button("Duplicate track", systemImage: "plus.square.on.square") { w.duplicateTrack(t) }
        Button("Groove & humanize…", systemImage: "metronome") { w.grooveTrack = t }
        Button("Mixer & effects", systemImage: "slider.vertical.3") { w.openMixer(.track(t)) }
        Divider()
        Button("Move up", systemImage: "arrow.up") { w.moveTrack(t, by: -1) }.disabled(w.project.tracks.first == t)
        Button("Move down", systemImage: "arrow.down") { w.moveTrack(t, by: 1) }.disabled(w.project.tracks.last == t)
        Divider()
        Button("Remove track…", systemImage: "trash", role: .destructive) { w.trackDialog = .remove(t) }
    }
}
