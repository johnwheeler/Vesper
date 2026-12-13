import SwiftUI
import Composition

struct LinkControl: View {
    let w: Workbench
    let lane: Lane
    var harmonic: Bool { lane.kind != .notes && w.phrase[lane].follows }
    var source: String { w.voicingTrack(lane).map(w.name) ?? "Harmony" }
    var rhythm: RhythmLink { w.phrase[lane].rhythm ?? .none }
    var summary: String {
        if rhythm != .none { return (harmonic ? source + " + " : "") + rhythm.rawValue }
        return harmonic ? source : "Add link"
    }
    var body: some View {
        let off = !harmonic && rhythm == .none
        let count = (harmonic ? 1 : 0) + (rhythm == .none ? 0 : 1)
        Button {
            w.openLinks = lane; w.proposedLink = nil; w.proposedDonor = nil
        } label: {
            HStack(spacing: 2) {
                Image(systemName: off ? "plus" : "link").font(.system(size: 10.5, weight: .medium))
                if count > 1 { Text("\(count)").mono(9, .semibold) }
            }.padding(.horizontal, 5).frame(height: 16)
                .foregroundStyle(lane.track.color).plate(
                    5, lane.track.color.opacity(0.085), lane.track.color.opacity(0.16))
        }.help(summary + " · Inspect or add link").disabled(w.browsing)
            .onHover { inside in
                w.highlightHarmony = inside && harmonic && w.voicingTrack(lane) == nil
                w.highlight = inside ? w.voicingTrack(lane)?.lane ?? w.sourceLane(for: lane) : nil
            }.popover(
                isPresented: Binding(
                    get: { w.openLinks == lane },
                    set: { show in
                        if !show {
                            w.openLinks = nil; w.highlight = nil; w.highlightHarmony = false; w.proposedLink = nil
                        }
                    }), arrowEdge: .trailing
            ) {
                LinkPanel(w: w, lane: lane)
            }
    }
}

struct LinkPanel: View {
    let w: Workbench
    let lane: Lane
    var harmonyName: String {
        lane.kind == .arp
            ? (w.voicingTrack(lane).map(w.name) ?? "Harmony") + " · Voicing"
            : lane.kind == .bass ? "Harmony · Root" : "Harmony · Fit pitches"
    }
    var link: RhythmLink { w.phrase[lane].rhythm ?? .none }
    var description: String {
        switch lane.kind {
        case .lead: "Unlocked notes fit the contour and harmony. A linked drum lane supplies the rhythm."
        case .bass:
            "Interlock moves bass hits into gaps between kicks. Removing a kick returns the bass to its authored step."
        case .notes: "A drum lane can provide the rhythm. Pitches stay independent of harmony."
        case .chords: "Harmony supplies the voicing. Choose a drum lane to control when it plays."
        default: "Follow global harmony or a chord track’s voicings, even when its instrument is muted."
        }
    }
    @State private var removing: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                TrackSymbol(track: lane.track).foregroundStyle(lane.track.color)
                Text(w.name(lane.track) + " links").font(.headline)
                Spacer()
                IconButton("xmark", "Done", size: 22) { w.openLinks = nil }
            }
            Text(description).font(.system(size: 12)).foregroundStyle(Color.mist).fixedSize(
                horizontal: false, vertical: true)
            if lane.kind == .chords {
                Label("Global harmony", systemImage: "link").foregroundStyle(lane.track.color)
            } else if lane.kind != .notes && w.phrase[lane].follows {
                chip(harmonyName, harmonic: true)
            }
            if link != .none {
                chip(
                    (w.sourceLane(for: lane).map { w.name($0.track) } ?? "Drums") + " · " + link.rawValue,
                    harmonic: false)
            }
            if let removing {
                Text("Remove " + removing + "?").font(.system(size: 12, weight: .medium))
                HStack {
                    ForEach(LinkChoice.allCases, id: \.self) { choice in
                        Button {
                            unlink(choice)
                        } label: {
                            Chip(choice.rawValue)
                        }
                    }
                }
            } else {
                if !w.phrase[lane].follows && lane.kind != .notes && lane.kind != .chords {
                    Button {
                        w.edit("Add link") { try $0.followHarmony(true, lane: lane, in: w.id) }
                    } label: {
                        Chip(harmonyName, "plus", color: lane.track.color)
                    }
                }
                if lane.kind == .arp {
                    Menu {
                        Button("Global harmony") { w.linkVoicing(lane, source: nil) }
                        ForEach(w.project.tracks.filter { $0.role == .chords }) { track in
                            Button(w.name(track)) { w.linkVoicing(lane, source: track) }
                        }
                    } label: {
                        Chip("Voicing source", "chevron.down", compact: true)
                    }.menuFace()
                }
                if !RhythmLink.supported(lane).isEmpty {
                    Divider()
                    Micro(link == .none ? "Add rhythm link" : "Replace rhythm link")
                    let kits = w.project.tracks.filter { $0.role == .drums }
                    let current = w.sourceLane(for: lane)?.track
                    let donor = w.proposedDonor ?? current ?? kits.first
                    if kits.isEmpty {
                        Text("Add a drum track to use rhythm links.").foregroundStyle(Color.mist)
                    } else {
                        Menu {
                            ForEach(kits) { drum in
                                Button(w.name(drum)) {
                                    w.proposedDonor = drum; if link != .none { w.proposedLink = link }
                                }
                            }
                        } label: {
                            Chip(
                                donor.map { w.name($0) } ?? "Drum track", "chevron.down", color: .accent, active: true
                            )
                        }.menuFace()
                    }
                    HStack {
                        Menu {
                            ForEach(RhythmLink.supported(lane), id: \.self) { next in
                                Button(next.rawValue) { w.proposedLink = next }.disabled(
                                    next == link && current == donor)
                            }
                        } label: {
                            Chip(w.proposedLink?.rawValue ?? "Choose source", "chevron.down")
                        }.menuFace()
                        Spacer()
                        Button(link == .none ? "Add Link" : "Replace") {
                            guard let next = w.proposedLink else { return }
                            w.edit("Link rhythm") {
                                try $0.borrowRhythm(next, to: lane, in: w.id, replace: true, source: donor)
                            }
                            w.proposedLink = nil
                        }.buttonStyle(.borderedProminent).disabled(
                            donor == nil || w.proposedLink == nil || (w.proposedLink == link && current == donor))
                    }
                    if lane.kind == .bass {
                        let collisions = w.display.parts[lane]?.flatMap(\.hits).filter(\.conflict).count ?? 0
                        let dropped = w.display.parts[lane]?.map { $0.dropped.nonzeroBitCount }.reduce(0, +) ?? 0
                        if collisions + dropped > 0 {
                            Text("\(collisions) locked collisions · \(dropped) attacks without a free step").font(
                                .caption
                            ).foregroundStyle(.orange)
                        }
                    }
                }
            }
        }.padding(18).frame(width: 345)
    }
    func chip(_ text: String, harmonic: Bool) -> some View {
        HStack {
            Label(text, systemImage: "link").font(.system(size: 12, weight: .semibold))
            Spacer()
            IconButton("xmark.circle.fill", "Remove link", tint: lane.track.color, size: 25) { removing = text }
        }.padding(.horizontal, 10).padding(.vertical, 4).foregroundStyle(lane.track.color)
            .plate(10, lane.track.color.opacity(0.085), lane.track.color.opacity(0.23))
            .onHover { inside in
                w.highlightHarmony = inside && harmonic && w.voicingTrack(lane) == nil
                w.highlight = inside ? (harmonic ? w.voicingTrack(lane)?.lane : w.sourceLane(for: lane)) : nil
            }
    }
    func unlink(_ choice: LinkChoice) {
        if removing == harmonyName {
            w.edit("Unlink harmony") { try $0.followHarmony(false, lane: lane, in: w.id, removal: choice) }
        } else {
            w.edit("Unlink rhythm") { try $0.borrowRhythm(.none, to: lane, in: w.id, removal: choice) }
        }
        removing = nil; w.proposedLink = nil
    }
}
extension Workbench {
    func voicingTrack(_ target: Lane) -> Track? {
        project.tracks.first { $0.id == phrase[target].voicingSource }
    }
    func linkVoicing(_ target: Lane, source: Track?) {
        edit("Link voicing") { try $0.followHarmony(true, lane: target, in: id, source: source) }
    }
    func sourceLane(for target: Lane) -> Lane? {
        guard let kind = phrase[target].rhythm?.source,
            let t = project.tracks.first(where: { $0.id == phrase[target].drumSource })
        else { return nil }
        return Lane(t, kind)
    }
    func acceptLink(_ payload: String?, to target: Lane) -> Bool {
        guard let payload, !blocked, !target.isDrum else { return false }
        let track = project.tracks.first { "vesper:" + String($0.id) == payload }
        let donor = project.lanes.first { "lane:" + $0.key == payload } ?? track?.lane
        proposedDonor = nil
        if (payload == "vesper:harmony" || (track?.role == .chords && target.kind == .arp)),
            [.bass, .lead, .arp].contains(target.kind)
        {
            linkVoicing(target, source: track)
            proposedLink = nil
        } else if let donor, donor.isDrum {
            if target.kind == .bass && donor.kind != .kick {
                status("Use a kick lane for a bass link."); return false
            }
            proposedDonor = donor.track
            proposedLink =
                target.kind == .bass
                ? (phrase[target].rhythm == .interlock ? .follow : .interlock)
                : (RhythmLink(rawValue: donor.kind.rawValue) ?? .kick)
        } else {
            status("Drag a drum part or the harmony row to link."); return false
        }
        openLinks = target
        return true
    }
}
