import SwiftUI
import Composition

struct Score: View {
    var w: Workbench
    var headers: CGFloat
    var body: some View {
        GeometryReader { proxy in
            let r = w.display
            let matrix = proxy.size.width - headers - 11
            let col = matrix / CGFloat(w.project.length)
            let row = max(52, min(100, (proxy.size.height - 41) / CGFloat(min(6, max(4, w.project.rack.count + 1)))))
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Circle().fill(Color.accent).frame(width: 6, height: 6)
                        Micro("Phrase  " + r.phrase.id, .white.opacity(0.85))
                        if r.phrase.parent != nil {
                            Image(systemName: "link").font(.caption).foregroundStyle(Color.accent)
                        }
                        Spacer()
                        Menu {
                            ForEach(w.project.tracks) { t in
                                Button(w.name(t) + " · " + t.role.rawValue) { w.select(t.lane, all: true) }
                            }
                            Divider()
                            Button("Add Track…") { w.trackDialog = .add }
                        } label: {
                            HStack(spacing: 5) {
                                Micro("\(w.project.rack.count) tracks")
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9))
                            }.foregroundStyle(Color.mist)
                        }.menuFace().padding(.trailing, 17).disabled(w.browsing).help("Jump to a track")
                    }.padding(.leading, 18).frame(width: headers)
                    Ruler(bars: w.project.length).frame(width: matrix)
                }.frame(height: 32)
                HStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.stack.3d.up.fill").font(.system(size: 17, weight: .medium))
                            .frame(width: 35, height: 35).foregroundStyle(Color.accent).plate(
                                10, .accent.opacity(0.12), .accent.opacity(0.11))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Harmony").font(.system(size: 14, weight: .semibold))
                            Text("Chord progression").font(.system(size: 11.5)).foregroundStyle(Color.mist)
                        }
                        Spacer()
                        Image(systemName: "arrow.triangle.branch").font(.system(size: 13)).foregroundStyle(
                            Color.accent.opacity(0.7)
                        ).padding(.trailing, 18)
                    }.padding(.leading, 14).frame(width: headers, height: row).contentShape(Rectangle())
                        .background(w.highlightHarmony ? Color.accent.opacity(0.15) : .clear)
                        .onTapGesture { w.select(nil) }.draggable("vesper:harmony")
                    ForEach(0..<w.project.length, id: \.self) { b in
                        let c = r.chords[b]
                        let selected = w.selected && w.lane == nil && w.bars.contains(b)
                        HarmonyTile(
                            index: b, chord: c, borrowed: !Set(c.pitchClasses).isSubset(of: w.project.scale),
                            selected: selected, small: col < 157
                        )
                        .hoverAccent(w.browsing ? .clear : .accent, radius: 11)
                        .padding(.horizontal, 3).padding(.vertical, 3)
                        .frame(width: col, height: row)
                        .contentShape(Rectangle())
                        .onTapGesture { w.select(nil, b) }
                        .simultaneousGesture(
                            TapGesture(count: 2).onEnded {
                                guard !w.browsing else { return }
                                w.select(nil, b, extend: false); w.dim = .voicing
                            }
                        )
                        .accessibilityElement(children: .ignore).accessibilityLabel("Bar \(b+1), \(c.name)")
                    }
                }
                ScrollViewReader { scroll in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            if w.project.rack.isEmpty {
                                Button {
                                    w.trackDialog = .add
                                } label: {
                                    Chip("Add your first track", "plus", color: .sea, active: true)
                                }.frame(height: row * 2)
                            }
                            trackRows(r, matrix: matrix, col: col, row: row)
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                        .onChange(of: w.track?.id) { _, id in
                            if let id { scroll.scrollTo(id) }
                        }
                        .onChange(of: w.project.tracks) { _, _ in
                            if let id = w.track?.id { scroll.scrollTo(id) }
                        }
                        .onAppear { if let id = w.track?.id { scroll.scrollTo(id) } }
                }.padding(.bottom, 8)
            }
            .overlay(alignment: .topLeading) {
                if w.playing {
                    Playhead(clock: w.clock, width: matrix, length: w.project.ticks).padding(.leading, headers)
                        .padding(.top, 6).padding(.bottom, 9)
                }
            }
        }.plate(19, .black.opacity(0.16), .white.opacity(0.082))
    }
    @ViewBuilder private func trackRows(_ r: Resolution, matrix: CGFloat, col: CGFloat, row: CGFloat) -> some View {
        ForEach(w.project.tracks, id: \.self) { t in
            let active = w.selected && t == w.track
            let dim =
                w.project[strip: t].mute
                || (w.project.rack.contains { $0.solo } && !w.project[strip: t].solo)
            HStack(spacing: 0) {
                TrackHeader(w: w, t: t, active: active).frame(width: headers, height: row)
                ForEach(0..<w.project.length, id: \.self) { b in
                    let selected = active && w.bars.contains(b)
                    let muted = r.phrase.mutedTracks[t.id] == true
                    NoteTile(t: t, resolution: r, b: b, selected: selected, muted: muted)
                        .hoverAccent(w.browsing ? .clear : t.color, radius: 9)
                        .opacity(dim || muted ? 0.41 : 1)
                        .padding(.horizontal, 3).padding(.vertical, 3)
                        .frame(width: col, height: row).contentShape(Rectangle())
                        .onTapGesture { w.select(t == w.track ? w.lane : t.lane, b) }
                        .simultaneousGesture(
                            TapGesture(count: 2).onEnded {
                                guard !w.browsing else { return }
                                w.select(t.lane, b, extend: false)
                                w.steps = r[t.lane, b].hits.first.map { Positions($0.step) }
                            }
                        )
                        .accessibilityElement(children: .ignore).accessibilityLabel(
                            "\(w.name(t)) bar \(b+1)")
                }
            }
            .id(t.id)
            .overlay(alignment: .trailing) {
                if !w.browsing && !r.events.contains(where: { $0.track == t }) {
                    SeedTrack(w: w, track: t).frame(width: matrix)
                }
            }
        }
    }
}
struct Playhead: View {
    var clock: DisplayClock
    var width: CGFloat
    var length: Int
    var body: some View {
        VStack(spacing: -1) {
            Image(systemName: "arrowtriangle.down.fill").font(.system(size: 11)).foregroundStyle(Color.sea)
            Rectangle().fill(
                LinearGradient(colors: [.sea, .white.opacity(0.9)], startPoint: .top, endPoint: .bottom)
            ).frame(width: 1.6)
        }.shadow(color: .sea.opacity(0.9), radius: 4)
            .offset(x: width * clock.tick / Double(length) - 5.5)
            .allowsHitTesting(false)
    }
}
struct Ruler: View {
    var bars: Int
    var body: some View {
        Canvas { draw, size in
            let step = size.width / Double(bars * 16)
            for i in 0..<(bars * 16) {
                let x = step * Double(i)
                if i % 16 == 0 {
                    draw.draw(
                        Text(String(format: "%02d", i / 16 + 1)).font(
                            .system(size: 11, weight: .semibold, design: .monospaced)
                        ).foregroundStyle(Color.mist), at: CGPoint(x: x + 6, y: size.height / 2 + 1), anchor: .leading
                    )
                } else if i % 4 == 0 && step > 6.4 {
                    draw.draw(
                        Text("\(i/4%4+1)").font(.system(size: 10, design: .monospaced)).foregroundStyle(
                            Color.quiet.opacity(0.8)), at: CGPoint(x: x + 2, y: size.height / 2 + 1), anchor: .center)
                } else if step > 11 && i % 16 > 1 {
                    draw.fill(
                        Path(ellipseIn: CGRect(x: x + 1, y: 17, width: 1.8, height: 1.8)),
                        with: .color(.white.opacity(0.17)))
                }
            }
        }
    }
}
struct HarmonyTile: View {
    let index: Int
    let chord: Chord
    let borrowed: Bool
    let selected: Bool
    let small: Bool
    var body: some View {
        let tint = [Color(rgb: 0xAEA0FF), Color(rgb: 0xC3A3FF), Color(rgb: 0xDCA0EB), Color(rgb: 0x92AAFF)][index % 4]
        ZStack(alignment: .leading) {
            LinearGradient(
                colors: [tint.opacity(selected ? 0.30 : 0.17), tint.opacity(0.075)], startPoint: .topLeading,
                endPoint: .bottomTrailing)
            Canvas { ctx, size in
                for i in 0..<16 {
                    var path = Path()
                    let k = Double(i) / 15
                    for j in 0...90 {
                        let x = Double(j) / 90
                        let shape = sin(x * 6.3 + Double(index) * 1.7 + k * 1.6) * 0.20
                        let y = 0.63 + shape + 0.42 * (k - 0.42) + sin(x * 9 + Double(index)) * 0.11
                        let point = CGPoint(x: x * size.width, y: y * size.height)
                        if j == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    ctx.stroke(
                        path,
                        with: .linearGradient(
                            Gradient(colors: [.clear, .clear, tint.opacity(0.12), tint.opacity(0.40)]),
                            startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)), lineWidth: 0.82)
                }
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(chord.name).font(.system(size: small ? 16 : 19, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.97)).lineLimit(1).minimumScaleFactor(0.7)
                    HStack(spacing: 4) {
                        if chord.locked { Image(systemName: "lock.fill").font(.system(size: 9)) }
                        Text(chord.inversion == 0 ? "Root" : "Inv \(chord.inversion)")
                        if borrowed {
                            if small {
                                Image(systemName: "arrow.triangle.branch").help("Borrowed chord")
                            } else {
                                Text("· Borrowed")
                            }
                        }
                    }.foregroundStyle(tint).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, small ? 9 : 15)
        }.clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11).strokeBorder(
                    tint.opacity(selected ? 0.9 : 0.18), lineWidth: selected ? 1.6 : 1)
            }
    }
}
struct NoteTile: View {
    let t: Track
    let resolution: Resolution
    let b: Int
    let selected: Bool
    let muted: Bool
    var body: some View {
        let color = t.color
        let tie = resolution[t.lane, b].tie
        let events = resolution.events.filter {
            $0.track == t && ($0.bar == b || ($0.bar < b && $0.end > b * barTicks))
        }
        let pitches = resolution.events.lazy.filter { $0.track == t }.map(\.note)
        let bottom = pitches.min() ?? 0, top = pitches.max() ?? 1
        Canvas { ctx, size in
            let unit = size.width / 16, h = size.height
            for i in 1..<16 {
                let strong = i % 4 == 0
                ctx.fill(
                    Path(CGRect(x: unit * Double(i), y: strong ? 0 : 5, width: 0.8, height: h - (strong ? 0 : 10))),
                    with: .color(.white.opacity(strong ? 0.105 : 0.032)))
            }
            if events.isEmpty {
                ctx.draw(
                    Text("+").font(.system(size: 16, weight: .medium)).foregroundStyle(color.opacity(0.46)),
                    at: CGPoint(x: size.width / 2, y: h / 2))
            }
            for e in events {
                let lane = e.address.lane
                let x = e.bar < b ? 0 : max(2, Double(e.tick - b * barTicks) / Double(stepTicks) * unit + 1.5)
                let laneHeight = (h - 12) / 5
                let y: Double
                let noteHeight: Double
                let width: Double
                if t.role == .drums {
                    y = h - 6 - (Double(lane.index) + 0.5) * laneHeight
                    noteHeight = min(5.6, laneHeight * 0.76)
                    width = max(3, unit * 0.68)
                } else {
                    let range = max(1, top - bottom)
                    let frac = top == bottom ? 0.5 : Double(e.note - bottom) / Double(range)
                    y = h - 10 - (h - 20) * frac
                    noteHeight = t.role == .chords ? 3.2 : (t.role == .arp ? 4.2 : 5.1)
                    width = max(
                        3, Double(e.end - max(e.tick, b * barTicks)) / Double(stepTicks) * unit - (e.bar < b ? 0 : 1))
                }
                let rect = CGRect(
                    x: x, y: y - noteHeight / 2, width: min(size.width - x - 1, width), height: noteHeight)
                let path = Path(roundedRect: rect, cornerRadius: 1.7)
                let lit = min(1, Double(e.velocity) / 110 + 0.09)
                let alpha = (resolution.phrase[lane].muted == true ? 0.17 : lit)
                ctx.fill(
                    path,
                    with: .linearGradient(
                        Gradient(colors: [color.opacity(alpha), color.opacity(alpha * 0.74)]),
                        startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
                if e.bar == b,
                    resolution[lane, b][e.step]?.conflict == true || resolution[lane, b][e.step]?.clash == true
                {
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: x, y: max(0, y - 8), width: 4, height: 4)), with: .color(.orange))
                }
            }
        }.plate(9, color.opacity(selected ? 0.134 : 0.049), color.opacity(selected ? 0.78 : 0.10))
            .overlay(alignment: .topTrailing) {
                if muted {
                    Image(systemName: "speaker.slash.fill").font(.caption).padding(6)
                } else if let tie {
                    Image(systemName: "link").font(.system(size: 10, weight: .bold)).foregroundStyle(color).padding(5)
                        .help("Held from bar \(tie.bar+1), step \(tie.step+1), through bar \(tie.lastBar+1)")
                } else if t.lanes.contains(where: { resolution.phrase[$0, b].wholeLocked }) {
                    Image(systemName: "lock.fill").font(.system(size: 9)).padding(5)
                }
            }
    }
}
struct TrackHeader: View {
    var w: Workbench
    let t: Track
    let active: Bool
    @State private var menu = false
    @State private var showInserts = false
    var body: some View {
        let strip = w.project[strip: t]
        let source = w.phrase[t.lane]
        let highlighted = w.highlight?.track == t
        HStack(spacing: 7) {
            TrackSymbol(track: t).foregroundStyle(t.color)
                .frame(width: 35, height: 35).plate(10, t.color.opacity(0.12), t.color.opacity(0.11))
                .draggable("vesper:" + String(t.id))
                .help(t.role.rawValue + " · Drag to make a link")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(strip.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                        .help(strip.name + " · " + t.role.rawValue)
                    if t.role != .drums { LinkControl(w: w, lane: t.lane) }
                    if source.half == true { Text("½").mono(11, .bold).foregroundStyle(t.color) }
                }
                Button {
                    if !active { w.select(t.lane, all: true) }
                    menu = true
                } label: {
                    HStack(spacing: 3) {
                        Text(
                            w.missing.contains(t)
                                ? "Missing · " + (strip.sound?.name ?? "Instrument")
                                : (strip.sound == nil
                                    ? "MIDI only"
                                    : (strip.instrument.components(separatedBy: ": ").last ?? strip.instrument))
                        ).font(.system(size: 11.5)).lineLimit(1).truncationMode(.tail)
                        Image(systemName: "chevron.down").font(.system(size: 8))
                    }.foregroundStyle(w.missing.contains(t) ? .orange : Color.mist)
                }.popover(isPresented: $menu, arrowEdge: .trailing) { Instrument(w: w, track: t) }
            }
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                Menu {
                    TrackMenu(w: w, t: t)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).frame(
                        width: 21, height: 16
                    )
                    .foregroundStyle(Color.mist).contentShape(Rectangle())
                }.menuFace().help("Track options").disabled(w.blocked)
                Button {
                    if w.track != t || !w.selected { w.select(t.lane, all: true) }
                    showInserts = true
                } label: {
                    Text("FX").font(.system(size: 9.5, weight: .bold)).frame(width: 22, height: 16)
                        .foregroundStyle(strip.effects.isEmpty ? Color.quiet : t.color)
                        .plate(5, strip.effects.isEmpty ? Color.clear : t.color.opacity(0.15), Color.line)
                }.disabled(w.browsing).help("Audio FX · \(strip.effects.count) inserts")
                    .popover(isPresented: $showInserts) {
                        EffectRack(w: w, bus: .track(t), showNavigation: false).frame(width: 387, height: 479)
                            .buttonStyle(.plain)
                    }
            }
            VStack(spacing: 3) {
                HStack(spacing: 5) {
                    monitor("M", strip.mute, .orange) { w.mix { $0[strip: t].mute.toggle() } }
                    monitor("S", strip.solo, .yellow) { w.mix { $0[strip: t].solo.toggle() } }
                }
                LevelSlider(value: strip.gain, color: t.color, width: 56, label: w.name(t) + " gain") { value in
                    w.mix { $0[strip: t].gain = value }
                }
            }
            Meter(clock: w.clock, index: t.index, color: t.color).frame(height: 34)
        }.padding(.leading, 14).padding(.trailing, 16).frame(maxHeight: .infinity)
            .background {
                if active || highlighted {
                    LinearGradient(
                        colors: [t.color.opacity(highlighted ? 0.19 : 0.095), .clear], startPoint: .leading,
                        endPoint: .trailing
                    ).clipShape(RoundedRectangle(cornerRadius: 12)).padding(.leading, 5).padding(.vertical, 2)
                }
            }
            .contentShape(Rectangle()).onTapGesture { w.select(t.lane, all: true) }
            .dropDestination(for: String.self) { payload, _ in _ = w.acceptLink(payload.first, to: t.lane) }
            .contextMenu {
                Button("Select \(w.name(t))") { w.select(t.lane, all: true) }
                Button("Mute in phrase \(w.id)") {
                    w.modify("Section mute") { $0.mutedTracks[t.id] = w.phrase.mutedTracks[t.id] != true }
                }
                if t.role != .drums { Button("Add Link…") { w.openLinks = t.lane } }
                Button("Instrument…") { menu = true }
                Divider()
                TrackMenu(w: w, t: t)
            }
    }
    func monitor(_ label: String, _ lit: Bool, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 10.5, weight: .bold)).foregroundStyle(lit ? Color.ink : Color.mist)
                .frame(width: 25, height: 19).plate(5, lit ? color : .tile, lit ? color : .line)
        }.help((label == "S" ? "Solo " : "Mute ") + w.name(t))
    }
}
