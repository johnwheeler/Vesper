import SwiftUI
import Composition
import StudioHost

struct MixerView: View {
    var w: Workbench
    let bus: Bus
    var body: some View {
        GeometryReader { g in
            let sidebar = min(430, max(356, g.size.width * 0.298))
            let rest = g.size.width - sidebar - 14
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 11) {
                        Image(systemName: "slider.vertical.3").font(.system(size: 18, weight: .medium))
                            .foregroundStyle(Color.sea)
                        Text("Mixer").font(.system(size: 21, weight: .semibold))
                        Menu {
                            ForEach(w.project.buses, id: \.self) { target in
                                Button(w.project.name(target)) {
                                    w.openMixer(target);
                                    if case .track(let t) = target { w.select(t.lane, all: true) }
                                }
                            }
                        } label: {
                            Chip("\(w.project.rack.count) tracks", "chevron.down", compact: true)
                        }.menuFace()
                        Button {
                            w.openMixer(.returnA)
                        } label: {
                            Chip("Return A", color: Bus.returnA.color, active: bus == .returnA, compact: true)
                        }
                        Button {
                            w.openMixer(.returnB)
                        } label: {
                            Chip("Return B", color: Bus.returnB.color, active: bus == .returnB, compact: true)
                        }
                        Spacer()
                        if w.project.rack.contains(where: \.solo) {
                            Button {
                                w.mix { p in for i in p.rack.indices { p.rack[i].solo = false } }
                            } label: {
                                Chip("Clear solo", "speaker.wave.2", color: .yellow, active: true, compact: true)
                            }
                        }
                        Button {
                            w.mixer = nil
                        } label: {
                            Chip("Close  ⎋", "xmark", compact: true)
                        }
                    }.padding(.horizontal, 5)
                    let width = min(
                        139,
                        max(
                            106,
                            (rest - 30 - 10 * CGFloat(w.project.rack.count + 2) - 118)
                                / CGFloat(w.project.rack.count + 2)))
                    HStack(spacing: 10) {
                        ScrollViewReader { proxy in
                            ScrollView(.horizontal) {
                                LazyHStack(spacing: 10) {
                                    ForEach(w.project.buses.filter { $0 != .master }, id: \.self) { channel in
                                        MixerStrip(w: w, bus: channel, active: channel == bus).frame(width: width).id(
                                            channel)
                                    }
                                }
                            }.scrollBounceBehavior(.basedOnSize)
                                .onChange(of: bus) { _, channel in proxy.scrollTo(channel) }
                                .onAppear { proxy.scrollTo(bus) }
                        }
                        MixerStrip(w: w, bus: .master, active: bus == .master).frame(width: 118)
                    }
                }.padding(14).frame(width: rest)
                    .plate(20, .black.opacity(0.16), .white.opacity(0.09))
                EffectRack(w: w, bus: bus).id(bus).frame(width: sidebar)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MixerStrip: View {
    var w: Workbench
    let bus: Bus
    let active: Bool
    @State private var instrument = false
    var track: Track? { if case .track(let t) = bus { t } else { nil } }
    var color: Color { bus.color }
    var gain: Double {
        switch bus {
        case .track(let t): w.project[strip: t].gain
        case .auxiliary(let i): w.project.returns[i].gain
        case .master: w.project.master
        }
    }
    var muted: Bool {
        switch bus {
        case .track(let t): w.project[strip: t].mute
        case .auxiliary(let i): w.project.returns[i].mute
        case .master: false
        }
    }
    func changeLevel(_ level: Double) {
        w.mix { p in
            switch bus {
            case .track(let t): p[strip: t].gain = level
            case .auxiliary(let i): p.returns[i].gain = level
            case .master: p.master = level
            }
        }
    }
    func choose() {
        w.mixer = bus
        if let t = track, w.track != t { w.select(t.lane, all: true) }
    }
    var body: some View {
        let chain = w.project[effects: bus]
        VStack(spacing: 11) {
            Capsule().fill(color.opacity(active ? 1 : 0.38)).frame(height: 3)
                .padding(.horizontal, 9).shadow(color: color.opacity(0.45), radius: active ? 7 : 0)
            VStack(spacing: 6) {
                HStack {
                    if let t = track {
                        TrackSymbol(track: t).foregroundStyle(color)
                        Menu {
                            TrackMenu(w: w, t: t)
                        } label: {
                            Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(
                                Color.mist
                            ).frame(width: 20, height: 19)
                        }.menuFace()
                    } else {
                        Image(systemName: bus == .master ? "waveform" : (bus == .returnA ? "a.circle" : "b.circle"))
                            .font(.system(size: 16, weight: .medium)).frame(height: 20).foregroundStyle(color)
                    }
                }
                Text(w.project.name(bus)).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    .truncationMode(.tail).help(w.project.name(bus))
                if let t = track {
                    Button {
                        choose(); instrument = true
                    } label: {
                        HStack(spacing: 2) {
                            Text(w.project[strip: t].instrument.components(separatedBy: ": ").last ?? "").lineLimit(1)
                            Image(systemName: "chevron.down").font(.system(size: 8))
                        }.font(.system(size: 11)).foregroundStyle(w.missing.contains(t) ? .orange : Color.mist)
                    }.popover(isPresented: $instrument) { Instrument(w: w, track: t) }
                } else {
                    Text(bus == .master ? "Stereo out" : (chain.isEmpty ? "Empty" : "Shared FX"))
                        .font(.system(size: 11)).foregroundStyle(Color.mist)
                }
            }.frame(height: 69)
            Button {
                choose()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "waveform.path").font(.system(size: 11))
                    Text(chain.isEmpty ? "Add FX" : "\(chain.count) FX").font(.system(size: 11, weight: .semibold))
                }.frame(maxWidth: .infinity).frame(height: 27)
                    .foregroundStyle(
                        chain.contains(where: { w.missingEffects.contains($0.id) })
                            ? .orange : (chain.isEmpty ? Color.mist : color)
                    )
                    .plate(
                        8, chain.isEmpty ? Color.tile : color.opacity(0.11),
                        chain.isEmpty ? Color.line : color.opacity(0.22))
            }.help("View inserts for " + w.project.name(bus))
            VStack(spacing: 9) {
                if let t = track {
                    let strip = w.project[strip: t]
                    HStack(spacing: 5) {
                        ForEach(0..<2, id: \.self) { n in
                            StudioKnob(
                                label: n == 0 ? "Send A" : "Send B", value: strip.sends[n],
                                color: Bus.auxiliary(n).color, size: 32
                            ) { value in w.mix { $0[strip: t].sends[n] = value } }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    Divider()
                    StudioKnob(label: "Pan", value: (strip.pan + 1) / 2, color: color, centered: true, size: 35) {
                        value in
                        w.mix { $0[strip: t].pan = value * 2 - 1 }
                    }
                } else {
                    RoutingArt(bus: bus)
                }
            }.frame(height: 127)
            Divider()
            HStack(spacing: 7) {
                if bus != .master {
                    monitor("M", on: muted, tint: .orange) {
                        w.mix { p in
                            if let track {
                                p[strip: track].mute.toggle()
                            } else if case .auxiliary(let i) = bus {
                                p.returns[i].mute.toggle()
                            }
                        }
                    }
                    if let t = track {
                        monitor("S", on: w.project[strip: t].solo, tint: .yellow) {
                            w.mix { $0[strip: t].solo.toggle() }
                        }
                    }
                } else {
                    Micro(w.clock.masterOver ? "Over" : "Output", w.clock.masterOver ? .red : .sea)
                        .help("A red Over means a sample exceeded 0 dBFS. Lower the master fader.")
                }
            }.frame(height: 24)
            MixerFader(clock: w.clock, bus: bus, gain: gain, change: changeLevel).frame(
                minHeight: 90, maxHeight: .infinity)
            Text(gain > 0.0001 ? String(format: "%.1f dB", 20 * log10(gain)) : "−∞ dB")
                .mono(11.5, .semibold).foregroundStyle(muted ? Color.orange : color)
        }.padding(.horizontal, 11).padding(.bottom, 14).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                LinearGradient(
                    colors: [
                        color.opacity(active ? 0.13 : 0.06), .white.opacity(0.018),
                        color.opacity(active ? 0.06 : 0.024),
                    ], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 14)
            )
            .plate(14, .black.opacity(0.06), active ? color.opacity(0.58) : Color.line).hoverAccent(color, radius: 14)
            .contentShape(Rectangle()).onTapGesture { choose() }
    }
    func monitor(_ label: String, on: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 11, weight: .bold))
                .foregroundStyle(on ? Color.ink : Color.mist)
                .frame(width: 33, height: 24).plate(7, on ? tint : Color.tile, on ? tint : .line)
        }.help((label == "M" ? "Mute " : "Solo ") + w.project.name(bus))
    }
}

private struct RoutingArt: View {
    let bus: Bus
    var body: some View {
        VStack(spacing: 12) {
            Canvas { c, s in
                for j in 0..<7 {
                    var p = Path()
                    for i in 0...72 {
                        let t = Double(i) / 72
                        let amp = sin(t * Double.pi)
                        let phase = (bus == .master ? 2 : (bus == .returnB ? 8 : 4)) * Double.pi
                        let y = s.height / 2 + amp * sin(t * phase + Double(j) * 0.38) * s.height * 0.44
                        if i == 0 {
                            p.move(to: CGPoint(x: t * s.width, y: y))
                        } else {
                            p.addLine(to: CGPoint(x: t * s.width, y: y))
                        }
                    }
                    c.stroke(p, with: .color(bus.color.opacity(0.19 + Double(j) * 0.07)), lineWidth: 1)
                }
            }.frame(height: 53)
            Text(bus == .master ? "All channels" : "Post-fader")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.mist)
        }
    }
}
struct MixerFader: View {
    var clock: DisplayClock
    let bus: Bus
    let gain: Double
    var change: (Double) -> Void
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let span = h - 26
            let y = (1 - gain) * span + 13
            let peak = min(1, pow(clock.meters[bus.slot, default: 0], 0.48))
            ZStack {
                Canvas { c, s in
                    let x = s.width * 0.45
                    for i in 0...20 {
                        let pos = 13 + Double(i) * span / 20
                        let size: Double = i % 5 == 0 ? 9 : 4
                        for start in [x - 13 - size, x + 13] {
                            c.fill(
                                Path(CGRect(x: start, y: pos, width: size, height: 1)),
                                with: .color(.white.opacity(i % 5 == 0 ? 0.32 : 0.11)))
                        }
                    }
                    c.fill(
                        Path(roundedRect: CGRect(x: x - 3, y: 11, width: 6, height: span + 4), cornerRadius: 3),
                        with: .color(.black.opacity(0.50)))
                    c.fill(
                        Path(
                            roundedRect: CGRect(x: x - 1.5, y: y, width: 3, height: max(0, h - 12 - y)),
                            cornerRadius: 1.5), with: .color(bus.color.opacity(0.63)))
                    for n in 0..<36 {
                        let color: Color = n > 32 ? .orange : n > 27 ? Color(rgb: 0xF9D676) : bus.color
                        let segment = span / 36
                        let rect = CGRect(
                            x: s.width - 9, y: h - 13 - Double(n + 1) * segment, width: 5, height: max(1, segment - 1)
                        )
                        c.fill(
                            Path(roundedRect: rect, cornerRadius: 1),
                            with: .color(color.opacity(Double(n) < peak * 36 ? 0.95 : 0.108)))
                    }
                }
                RoundedRectangle(cornerRadius: 5)
                    .fill(
                        LinearGradient(
                            colors: [Color(rgb: 0x6B7085), Color(rgb: 0x41465B), Color(rgb: 0x343749)],
                            startPoint: .top, endPoint: .bottom)
                    )
                    .frame(width: 33, height: 24)
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.18)) }
                    .overlay { Capsule().fill(bus.color).frame(width: 24, height: 2) }
                    .shadow(color: .black.opacity(0.40), radius: 3, y: 3)
                    .position(x: geo.size.width * 0.45, y: y)
            }.contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { v in
                        change(min(1, max(0, 1 - (v.location.y - 13) / max(1, span))))
                    })
        }.accessibilityElement().accessibilityLabel("Volume").accessibilityValue("\(Int(gain*100)) percent")
            .accessibilityAdjustableAction { change(min(1, max(0, gain + ($0 == .increment ? 0.01 : -0.01)))) }
    }
}
