import SwiftUI
import Composition
import StudioHost

struct EffectRack: View {
    var w: Workbench
    let bus: Bus
    var showNavigation = true
    @State private var picker = false
    @State private var vst = false
    var body: some View {
        let chain = w.project[effects: bus]
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Micro("Effects chain", bus.color)
                    Text(w.project.name(bus)).font(.system(size: 20, weight: .semibold)).lineLimit(1)
                }
                Spacer()
                if w.loading { ProgressView().controlSize(.small) }
                Button {
                    picker = true
                } label: {
                    Label("Add effect", systemImage: "plus").font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 12).frame(height: 33).foregroundStyle(Color.ink)
                        .background(bus.color.gradient, in: Capsule())
                }.disabled(w.loading)
                    .popover(isPresented: $picker, arrowEdge: .leading) {
                        EffectPicker(w: w, bus: bus, vst: $vst)
                    }
            }
            HStack(spacing: 7) {
                Image(systemName: "arrow.down.right")
                Text(input).lineLimit(1)
                Spacer(minLength: 2)
                if case .track(let t) = bus {
                    Button {
                        w.grooveTrack = t
                    } label: {
                        Chip(
                            "Groove", "metronome", color: t.color, active: w.project[strip: t].feel.active,
                            compact: true)
                    }
                }
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(Color.mist)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 10) {
                        if chain.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                Label("No inserts", systemImage: "arrow.right")
                                    .font(.system(size: 14, weight: .semibold))
                                Text(routing)
                                    .font(.system(size: 12.5)).foregroundStyle(Color.mist)
                                    .fixedSize(horizontal: false, vertical: true)
                                VStack(spacing: 8) {
                                    browse("Audio Units", isVST: false)
                                    browse("VST3", isVST: true)
                                }
                            }
                            .padding(.vertical, 5)
                        }
                        ForEach(Array(chain.enumerated()), id: \.element.id) { index, fx in
                            InsertPanel(w: w, bus: bus, index: index, fx: fx).id(fx.id)
                        }
                    }.padding(.trailing, 3)
                }.scrollBounceBehavior(.basedOnSize).disabled(w.loading)
                    .onChange(of: chain.count) { old, next in
                        if next > old, let id = chain.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                    }
            }
            Divider()
            HStack {
                Image(systemName: "arrow.turn.down.right").foregroundStyle(bus.color)
                Text(bus == .master ? "Stereo out" : "Master").font(.system(size: 12, weight: .semibold))
                Spacer()
                if showNavigation && bus != .master {
                    Button {
                        w.openMixer(.master)
                    } label: {
                        Chip("Master FX", "chevron.right", compact: true)
                    }
                } else {
                    if w.audio.latencyFrames > 0 {
                        Text("\(w.audio.latencyFrames) samples").mono(11).foregroundStyle(Color.sea)
                            .help(
                                "Total plug-in delay. Tracks and returns are aligned. Stop and play after changing lookahead."
                            )
                    }
                    Text("\(Int(w.audio.rate)) Hz").mono(11).foregroundStyle(Color.mist)
                }
            }.frame(height: 26)
        }.padding(19).frame(maxHeight: .infinity).modifier(GlassPanel(color: bus.color))
    }
    var routing: String {
        switch bus {
        case .track: "This track goes straight to the mixer. Choose an installed plug-in to process it."
        case .auxiliary(let i):
            "This return is silent. Add a plug-in, then turn up Send \(i == 0 ? "A" : "B") on a track."
        case .master: "The mix goes straight to the output fader. Add a plug-in to process the full mix."
        }
    }

    func browse(_ label: String, isVST: Bool) -> some View {
        let count = w.processors.count { $0.isVST == isVST }
        return Button {
            vst = isVST
            picker = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus").foregroundStyle(bus.color)
                Text(label).font(.system(size: 13, weight: .medium))
                Spacer()
                if !w.scanning { Text("\(count)").mono(11).foregroundStyle(Color.mist) }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(bus.color)
            }.padding(.horizontal, 13).frame(height: 42)
                .plate(10, bus.color.opacity(0.085), bus.color.opacity(0.19))
                .hoverAccent(bus.color, radius: 10)
        }.help("Browse installed " + label + " effects")
    }

    var input: String {
        switch bus {
        case .track(let t): w.project[strip: t].instrument.components(separatedBy: ": ").last ?? "Instrument"
        case .auxiliary(let i): "Send " + (i == 0 ? "A" : "B") + " from all tracks"
        case .master: "Tracks and returns"
        }
    }
}

struct InsertPanel: View {
    var w: Workbench
    let bus: Bus
    var index: Int
    var fx: Insert
    var missing: Bool { w.missingEffects.contains(fx.id) }
    var color: Color { missing ? .orange : (fx.bypass ? Color.quiet : bus.color) }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) {
                IconButton("power", fx.bypass ? "Enable effect" : "Bypass effect", tint: color, size: 23) {
                    w.changeEffect(fx.id, on: bus) { $0.bypass.toggle() }
                }.plate(7, color.opacity(0.12), color.opacity(0.17))
                Text(String(format: "%02d", index + 1)).mono(10).foregroundStyle(Color.quiet)
                Text(fx.name.components(separatedBy: ": ").last ?? fx.name)
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1).help(fx.name)
                Spacer(minLength: 1)
                IconButton("chevron.up", "Move earlier", size: 20) { w.moveEffect(fx.id, on: bus, by: -1) }.disabled(
                    index == 0)
                IconButton("chevron.down", "Move later", size: 20) { w.moveEffect(fx.id, on: bus, by: 1) }
                    .disabled(index + 1 == w.project[effects: bus].count)
                IconButton("trash", "Remove effect", size: 21) { w.removeEffect(fx.id, from: bus) }
            }
            HStack {
                Text(missing ? "Unavailable · Skipped" : fx.plugin.format).font(
                    .system(size: 11.5)
                )
                .foregroundStyle(missing ? .orange : Color.mist)
                Spacer()
                if missing {
                    Button {
                        w.syncRack(resume: w.playing ? w.clock.songTick : nil)
                    } label: {
                        Chip("Retry", "arrow.clockwise", compact: true)
                    }
                } else {
                    Button {
                        Task { await w.rack.openEditor(slot: .effect(fx.id), title: w.project.name(bus)) }
                    } label: {
                        Chip("Open editor", "slider.horizontal.3", color: bus.color, active: true, compact: true)
                    }
                }
            }
            SidechainMenu(w: w, bus: bus, index: index, fx: fx)
            ControlRail(
                label: "Wet mix", value: Int((fx.mix * 100).rounded()), range: 0...100, color: bus.color, width: 70
            ) { value in
                guard let n = w.project[effects: bus].firstIndex(where: { $0.id == fx.id }) else { return }
                w.live("Adjust " + fx.name) { $0[effects: bus][n].mix = Double(value) / 100 }
            } end: {
                w.endGesture()
            }
        }.padding(13).plate(13, .black.opacity(0.155), color.opacity(0.25))
            .opacity(fx.bypass ? 0.66 : 1)
    }
}

struct EffectPicker: View {
    var w: Workbench
    let bus: Bus
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @Binding var vst: Bool
    var filtered: [UnitInfo] {
        w.processors.filter {
            $0.isVST == vst && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Add effect").font(.headline)
                Spacer()
                IconButton("xmark", "Cancel", size: 22) { dismiss() }
            }
            Segments(items: [false, true], value: vst, color: bus.color, name: { $0 ? "VST3" : "Audio Units" }) {
                vst = $0
            }
            HStack {
                TextField(vst ? "Search VST3 effects" : "Search Audio Unit effects", text: $search)
                    .textFieldStyle(
                        .roundedBorder)
                if w.scanning {
                    ProgressView().controlSize(.small)
                } else {
                    IconButton("arrow.clockwise", "Rescan plug-ins", size: 22) { w.scan() }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if filtered.isEmpty && !w.scanning {
                        Text("No matching effects").foregroundStyle(Color.mist).padding()
                    }
                    ForEach(filtered) { item in
                        Button {
                            dismiss(); w.addEffect(Insert(plugin: item.sound), to: bus)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.shortName).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                    Text(
                                        item.unclassified
                                            ? "Category checked on load"
                                            : (item.name.contains(": ")
                                                ? item.name.components(separatedBy: ": ").first!
                                                : item.sound.format)
                                    ).font(.caption)
                                        .foregroundStyle(Color.mist).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "plus").foregroundStyle(bus.color)
                            }.padding(.horizontal, 10).frame(height: 40).plate(8, .white.opacity(0.044), .clear)
                                .hoverAccent(bus.color, radius: 8)
                        }
                    }
                }
            }.frame(height: 298)
        }.padding(17).frame(width: 344).buttonStyle(.plain).onAppear { if w.processors.isEmpty { w.scan() } }
    }
}
