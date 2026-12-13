import SwiftUI
import Composition

extension Workbench {
    func route(_ id: UUID, on bus: Bus, from source: Track?) {
        guard let index = project[effects: bus].firstIndex(where: { $0.id == id }),
            project[effects: bus][index].sidechain != source?.id,
            source == nil || source?.id != bus.slot
        else { return }
        changeRack("Route sidechain", requiring: .effect(id)) {
            $0[effects: bus][index].sidechain = source?.id
        }
    }
}

/// The detector taps the instrument before its inserts, level and mute.
/// This also permits two channels to key one another without feedback.
struct SidechainMenu: View {
    let w: Workbench
    let bus: Bus
    let index: Int
    let fx: Insert

    var body: some View {
        let source = w.project.tracks.first { $0.id == fx.sidechain }
        let available = w.audio.supportsSidechain(bus, index: index)
        if available || source != nil {
            let tint = source?.color ?? Color.mist
            Menu {
                Button {
                    w.route(fx.id, on: bus, from: nil)
                } label: {
                    if source == nil { Label("None", systemImage: "checkmark") } else { Text("None") }
                }
                Divider()
                ForEach(Array(w.project.tracks.enumerated()), id: \.element.id) { i, t in
                    if t.id != bus.slot {
                        Button {
                            w.route(fx.id, on: bus, from: t)
                        } label: {
                            let name =
                                "\(i+1)  \(w.name(t))" + (w.project[strip: t].sound == nil ? "  ·  MIDI only" : "")
                            if source == t { Label(name, systemImage: "checkmark") } else { Text(name) }
                        }.disabled(!available)
                    }
                }
                Divider()
                Text("Pre-FX and pre-fader · ignores channel mute")
                Text("Select external input in the effect if needed.")
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.turn.down.right").font(.system(size: 10, weight: .semibold))
                    Text("Sidechain").font(.system(size: 11, weight: .medium)).fixedSize()
                    Spacer(minLength: 1)
                    Text(source.map(w.name) ?? "None").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                }.foregroundStyle(Color.mist).padding(.horizontal, 8)
                    .frame(height: 24).plate(6, tint.opacity(0.06), tint.opacity(0.15))
            }.menuFace().disabled(w.loading)
                .help(
                    "Feed another track into the sidechain of \(fx.name). The signal comes directly from the instrument, even when muted."
                )
        }
    }
}
