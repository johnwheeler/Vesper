import SwiftUI
import Composition
import StudioHost

struct TrackSheet: View {
    let w: Workbench
    let dialog: TrackDialog
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Group {
            switch dialog {
            case .add: TrackForm(w: w, track: nil)
            case .settings(let t): TrackForm(w: w, track: t)
            case .remove(let t):
                VStack(alignment: .leading, spacing: 17) {
                    Label("Remove \(w.name(t))?", systemImage: "trash").font(.title2.weight(.semibold))
                    Text(
                        "This removes the track and its effects from every section. Parts that borrow its rhythm keep their current hits. You can undo this change."
                    )
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(Color.mist)
                    HStack {
                        Spacer()
                        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.bordered)
                        Button("Remove Track", role: .destructive) {
                            w.removeTrack(t); dismiss()
                        }.buttonStyle(.borderedProminent)
                    }
                }.padding(24).frame(width: 400)
            }
        }.preferredColorScheme(.dark)
    }
}
struct TrackForm: View {
    var w: Workbench
    let track: Track?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var role: Role
    @State private var sound: Sound?
    @State private var starter: StartPattern?
    init(w: Workbench, track: Track?) {
        self.w = w; self.track = track
        let strip = track.map { w.project[strip: $0] }
        _name = State(initialValue: strip?.name ?? "")
        _role = State(initialValue: track?.role ?? .lead)
        _sound = State(initialValue: strip?.sound)
    }
    var color: Color { Track(0, role).color }
    var changingRole: Bool { track != nil && track?.role != role }
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 12) {
                TrackSymbol(track: Track(0, role)).frame(width: 42, height: 42)
                    .foregroundStyle(color).plate(13, color.opacity(0.14), color.opacity(0.25))
                VStack(alignment: .leading, spacing: 3) {
                    Text(track == nil ? "New track" : "Track settings").font(.title2.weight(.semibold))
                    Text("Choose how the part plays and what you hear.").font(.callout).foregroundStyle(Color.mist)
                }
            }
            TextField(w.project.suggestedName(role.rawValue), text: $name)
                .textFieldStyle(.roundedBorder).controlSize(.large)
            VStack(alignment: .leading, spacing: 9) {
                Micro("Musical role")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(Role.allCases, id: \.self) { item in
                        let t = Track(0, item)
                        let selected = role == item
                        Button {
                            role = item; starter = nil
                        } label: {
                            HStack(spacing: 9) {
                                TrackSymbol(track: t).foregroundStyle(t.color)
                                Text(item.rawValue).font(.system(size: 13, weight: .semibold))
                                Spacer(minLength: 0)
                                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(t.color) }
                            }.padding(.horizontal, 12).frame(height: 45)
                                .plate(
                                    11, selected ? t.color.opacity(0.16) : Color.tile,
                                    selected ? t.color.opacity(0.52) : Color.line
                                )
                                .hoverAccent(t.color, radius: 11)
                        }.buttonStyle(.plain).help(item.detail)
                    }
                }
                Text(role.detail).font(.system(size: 12)).foregroundStyle(color).frame(
                    minHeight: 20, alignment: .leading)
            }
            HStack {
                Text("Instrument").fontWeight(.medium)
                Spacer()
                if w.scanning { ProgressView().controlSize(.small) }
                Menu {
                    Button("None · MIDI only") { sound = nil }
                    if !w.instruments.isEmpty {
                        Divider()
                        ForEach([false, true], id: \.self) { vst in
                            Menu(vst ? "VST3" : "Audio Units") {
                                let group = w.instruments.filter { $0.isVST == vst }
                                let makers = Dictionary(grouping: group) { item -> String in
                                    if item.unclassified { return "Check type on load" }
                                    return item.name.contains(": ")
                                        ? item.name.components(separatedBy: ": ")[0] : "Other"
                                }
                                ForEach(makers.keys.sorted(), id: \.self) { maker in
                                    Menu(maker) {
                                        ForEach(makers[maker] ?? []) { item in
                                            Button(item.shortName) {
                                                sound = item.sound
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Text(
                        sound.map {
                            ($0.isVST ? "VST3" : "AU") + " · "
                                + ($0.name.components(separatedBy: ": ").last ?? $0.name)
                        } ?? "None · MIDI only"
                    ).lineLimit(1)
                }.frame(width: 240)
            }
            if track == nil {
                HStack {
                    Text("Starting pattern").fontWeight(.medium)
                    Spacer()
                    Picker("Pattern", selection: $starter) {
                        Text("Empty").tag(StartPattern?.none)
                        ForEach(StartPattern.choices(Track(0, role)), id: \.self) { p in
                            Text(p.rawValue).tag(Optional(p))
                        }
                    }.labelsHidden().frame(width: 240)
                }
            }
            if changingRole {
                let detail =
                    role == .notes
                    ? "Keeps the sounding pitches and rhythm."
                    : "Keeps the rhythm and regenerates pitches across all sections."
                Text(
                    detail + (role == .drums || track?.role == .drums ? " Drum conversions use the kick lane." : "")
                        + " You can undo this change."
                )
                .font(.callout).foregroundStyle(Color.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                Button(track == nil ? "Add Track" : "Apply") {
                    if let track {
                        w.settings(track, name: name, role: role, sound: sound)
                    } else {
                        w.addTrack(role, name: name, pattern: starter, sound: sound)
                    }
                    dismiss()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 512)
            .onAppear { if w.instruments.isEmpty { w.scan() } }
    }
}
