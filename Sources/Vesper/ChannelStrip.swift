import SwiftUI
import Composition
import StudioHost

/// The selected channel lives beside the score. The full mixer is only needed
/// when comparing channels, never to add an instrument or an insert.
struct ChannelStrip: View {
    let w: Workbench
    let t: Track
    var strip: Strip { w.project[strip: t] }
    var color: Color { t.color }
    @State private var instruments = false
    @State private var effects = false
    @State private var vst = false
    @State private var bus: Bus?
    @State private var selected: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                TrackSymbol(track: t).foregroundStyle(color)
                    .frame(width: 32, height: 32).plate(10, color.opacity(0.13), color.opacity(0.25))
                VStack(alignment: .leading, spacing: 3) {
                    Micro("Channel \(w.project.tracks.firstIndex(of: t).map { $0+1 } ?? 1)", color)
                    Text(strip.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).help(strip.name)
                }
                Spacer(minLength: 1)
                Menu {
                    TrackMenu(w: w, t: t)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 21, height: 24).contentShape(Rectangle())
                }.menuFace()
            }
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                Micro("Instrument")
                HStack(spacing: 0) {
                    if strip.sound != nil && !w.missing.contains(t) {
                        Button {
                            Task { await w.rack.openEditor(t, title: strip.name) }
                        } label: {
                            slotTitle(strip.instrument, icon: "slider.horizontal.3", tint: color)
                        }.help("Open " + strip.instrument)
                        Divider().frame(height: 17)
                        IconButton("chevron.down", "Change instrument", tint: color, size: 26) { instruments = true }
                    } else {
                        Button {
                            instruments = true
                        } label: {
                            slotTitle(
                                w.missing.contains(t) ? "Missing instrument" : "Add instrument", icon: "plus",
                                tint: w.missing.contains(t) ? .orange : color)
                        }
                    }
                }.frame(height: 33).plate(8, color.opacity(0.14), color.opacity(0.29))
                    .hoverAccent(color, radius: 8).popover(isPresented: $instruments, arrowEdge: .trailing) {
                        Instrument(w: w, track: t)
                    }
                Button {
                    w.openKeys(w.lane ?? t.lane)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "pianokeys").font(.system(size: 14))
                        Text("Keyboard").font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        Text("N").mono(10.5, .semibold).foregroundStyle(Color.mist)
                            .frame(width: 18, height: 18).plate(5)
                    }.padding(.horizontal, 10).frame(height: 32).plate(8).hoverAccent(color, radius: 8)
                }.help("Listen to notes without writing them  N")
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Micro("Audio FX")
                    Spacer()
                    if w.loading {
                        ProgressView().controlSize(.mini)
                    } else if !strip.effects.isEmpty {
                        Text("\(strip.effects.count)").mono(10).foregroundStyle(Color.mist)
                    }
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(Array(strip.effects.enumerated()), id: \.element.id) { n, fx in
                                let missing = w.missingEffects.contains(fx.id)
                                let tint: Color = missing ? .orange : (fx.bypass ? .quiet : color)
                                HStack(spacing: 0) {
                                    IconButton("power", fx.bypass ? "Enable" : "Bypass", tint: tint, size: 25) {
                                        w.changeEffect(fx.id, on: .track(t)) { $0.bypass.toggle() }
                                    }
                                    Button {
                                        if missing {
                                            selected = fx.id
                                        } else {
                                            Task { await w.rack.openEditor(slot: .effect(fx.id), title: strip.name) }
                                        }
                                    } label: {
                                        Text(fx.name.components(separatedBy: ": ").last ?? fx.name)
                                            .lineLimit(1).truncationMode(.tail).font(
                                                .system(size: 12, weight: .medium)
                                            )
                                            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 28)
                                            .foregroundStyle(missing ? Color.orange : (fx.bypass ? .mist : .white))
                                            .contentShape(Rectangle())
                                    }.help(fx.name)
                                    IconButton("slider.horizontal.3", "Insert settings", tint: tint, size: 26) {
                                        selected = fx.id
                                    }
                                    .popover(
                                        isPresented: Binding(
                                            get: { selected == fx.id }, set: { if !$0 { selected = nil } }),
                                        arrowEdge: .trailing
                                    ) {
                                        InsertPanel(w: w, bus: .track(t), index: n, fx: fx)
                                            .padding(9).frame(width: 362).buttonStyle(.plain)
                                    }
                                }.frame(height: 30).plate(8, tint.opacity(0.09), tint.opacity(0.19))
                                    .contextMenu {
                                        Button("Move up") { w.moveEffect(fx.id, on: .track(t), by: -1) }.disabled(
                                            n == 0)
                                        Button("Move down") { w.moveEffect(fx.id, on: .track(t), by: 1) }.disabled(
                                            n + 1 == strip.effects.count)
                                        Divider()
                                        Button("Remove insert", role: .destructive) {
                                            w.removeEffect(fx.id, from: .track(t))
                                        }
                                    }
                                SidechainMenu(w: w, bus: .track(t), index: n, fx: fx)
                            }
                            Button {
                                effects = true
                            } label: {
                                slotTitle("Add effect", icon: "plus", tint: .mist).frame(height: 31)
                                    .plate(8).hoverAccent(color, radius: 8)
                            }.popover(isPresented: $effects, arrowEdge: .trailing) {
                                EffectPicker(w: w, bus: .track(t), vst: $vst)
                            }.id("add")
                        }.padding(.horizontal, 1)
                    }.scrollBounceBehavior(.basedOnSize)
                        .onChange(of: strip.effects.count) { old, new in
                            if new > old { proxy.scrollTo("add", anchor: .bottom) }
                        }
                }.frame(minHeight: 64, maxHeight: 156)
            }
            Divider()
            HStack(spacing: 4) {
                ForEach(0..<2, id: \.self) { n in
                    StudioKnob(
                        label: n == 0 ? "Send A" : "Send B", value: strip.sends[n],
                        color: Bus.auxiliary(n).color, size: 36
                    ) { amount in
                        w.mix { $0[strip: t].sends[n] = amount }
                    }.frame(maxWidth: .infinity)
                }
                StudioKnob(label: "Pan", value: (strip.pan + 1) / 2, color: color, centered: true, size: 36) {
                    amount in
                    w.mix { $0[strip: t].pan = amount * 2 - 1 }
                }.frame(maxWidth: .infinity)
            }
            HStack(spacing: 5) {
                routing(.returnA, "A")
                routing(.returnB, "B")
                routing(.master, "Master")
            }
            Divider()
            HStack(spacing: 12) {
                MixerFader(clock: w.clock, bus: .track(t), gain: strip.gain) { level in
                    w.mix { $0[strip: t].gain = level }
                }.frame(minHeight: 91, maxHeight: .infinity)
                VStack(spacing: 10) {
                    Text(strip.gain > 0.0001 ? String(format: "%.1f dB", 20 * log10(strip.gain)) : "−∞ dB")
                        .mono(12, .semibold).foregroundStyle(color)
                    HStack(spacing: 5) {
                        Button {
                            w.mix { $0[strip: t].mute.toggle() }
                        } label: {
                            monitor("M", .orange, strip.mute)
                        }.help("Mute")
                        Button {
                            w.mix { $0[strip: t].solo.toggle() }
                        } label: {
                            monitor("S", .yellow, strip.solo)
                        }.help("Solo")
                    }
                    Button {
                        w.openMixer(.track(t))
                    } label: {
                        Chip("Mixer", "slider.vertical.3", compact: true)
                    }.help("All channels  M")
                }.frame(width: 83)
            }
        }.padding(14).frame(maxHeight: .infinity)
            .modifier(GlassPanel(color: color))
            .disabled(w.loading)
    }
    func slotTitle(_ label: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(tint)
            Text(label.components(separatedBy: ": ").last ?? label).font(.system(size: 12.5, weight: .medium))
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 1)
        }.padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle())
    }
    func routing(_ target: Bus, _ label: String) -> some View {
        Button {
            bus = target
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.turn.down.right").font(.system(size: 9))
                Text(label).font(.system(size: 11, weight: .medium))
            }.fixedSize().frame(maxWidth: label.count > 1 ? .infinity : 42).frame(height: 23)
                .foregroundStyle(target.color).plate(6, target.color.opacity(0.07), target.color.opacity(0.17))
        }.help("Edit inserts on " + w.project.name(target))
            .popover(
                isPresented: Binding(get: { bus == target }, set: { if !$0 { bus = nil } }), arrowEdge: .trailing
            ) {
                EffectRack(w: w, bus: target, showNavigation: false).frame(width: 387, height: 479)
                    .buttonStyle(.plain)
            }
    }
    func monitor(_ letter: String, _ color: Color, _ on: Bool) -> some View {
        Text(letter).font(.system(size: 11, weight: .bold)).foregroundStyle(on ? Color.ink : .mist)
            .frame(width: 34, height: 25).plate(7, on ? color : .tile, on ? color : .line)
    }
}
