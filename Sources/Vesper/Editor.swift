import SwiftUI
import Composition

struct Editor: View {
    var w: Workbench
    var color: Color { w.track?.color ?? .accent }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if w.selected {
                EditorTools(w: w, color: color, dimensions: dimensions)
                Rectangle().fill(Color.line).frame(height: 1)
                if let lane = w.lane {
                    PatternBoard(w: w, lane: lane)
                } else {
                    HarmonyEditor(w: w)
                }
            } else {
                Text("Choose a chord or part to edit").foregroundStyle(Color.mist).frame(
                    maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(.horizontal, 19).padding(.vertical, 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(GlassPanel(color: color))
    }
    var dimensions: [EditDimension] {
        if w.lane == nil { return [.harmony, .voicing] }
        return w.lane?.isDrum == true ? [.rhythm, .expression] : [.rhythm, .pitch, .expression]
    }
}
struct HarmonyEditor: View {
    var w: Workbench
    var chord: Chord { w.display.chords[w.bar] }
    var body: some View {
        HStack(spacing: 25) {
            if w.dim == .voicing {
                VoicingMap(chord: w.display.chords[w.bar])
            } else {
                VStack(alignment: .leading, spacing: 13) {
                    Micro("Root")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 6), spacing: 6) {
                        ForEach(0..<12, id: \.self) { pc in
                            Button {
                                change {
                                    $0.root = 12 * (chord.root / 12) + pc; $0.rootOctave = nil
                                }
                            } label: {
                                choice(pc.tone, chord.root.pc == pc)
                            }
                        }
                    }
                }.frame(maxWidth: 355)
                DividerLine(height: 114)
                VStack(alignment: .leading, spacing: 13) {
                    Micro("Quality")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 5), spacing: 6) {
                        ForEach(Quality.allCases, id: \.self) { q in
                            Button {
                                change { $0.quality = q }
                            } label: {
                                choice(q.rawValue, chord.quality == q)
                            }
                        }
                    }
                }.frame(maxWidth: 545)
            }
            DividerLine(height: 114)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Micro("Voicing")
                    Spacer()
                    Text(w.display.chords[w.bar].voicing.map(\.noteName).joined(separator: "  ")).mono(12)
                        .foregroundStyle(Color.accent)
                }
                HStack {
                    Menu {
                        ForEach(chord.quality.intervals.indices, id: \.self) { i in
                            Button(i == 0 ? "Root position" : "Inversion \(i)") {
                                change {
                                    $0.inversion = i; $0.auto = false
                                }
                            }
                        }
                    } label: {
                        Chip(chord.inversion == 0 ? "Root position" : "Inversion \(chord.inversion)", "chevron.down")
                    }.menuFace()
                    Menu {
                        ForEach(0...6, id: \.self) { i in Button("Octave \(i)") { setOctave(i) } }
                    } label: {
                        Chip("Octave \(chord.root/12-1)", "chevron.down")
                    }.menuFace()
                }
                HStack {
                    Button {
                        change { $0.spread = !chord.spread }
                    } label: {
                        Chip("Spread", "arrow.left.and.right", color: .accent, active: chord.spread)
                    }
                    Button {
                        change { $0.auto = !chord.auto }
                    } label: {
                        Chip("Auto voice", "wand.and.rays", color: .accent, active: chord.auto)
                    }
                }
                if w.dim == .voicing {
                    Segments(
                        items: Array(chord.quality.intervals.indices), value: w.display.chords[w.bar].inversion,
                        color: .accent, name: { ["Root", "1st", "2nd", "3rd", "4th"][$0] }
                    ) { index in
                        change {
                            $0.inversion = index; $0.auto = false
                        }
                    }.help("Move the lowest notes up an octave")
                }
            }.frame(minWidth: 245, maxWidth: 360)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    func choice(_ title: String, _ active: Bool) -> some View {
        Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.76)
            .frame(maxWidth: .infinity).frame(height: 35)
            .foregroundStyle(active ? Color.ink : Color.white.opacity(0.87)).plate(
                8, active ? Color.accent : .tile, .line)
    }
    func setOctave(_ octave: Int) {
        w.modify("Change octave") { local in
            for b in w.bars {
                local.harmony[b, default: Harmony()].setOctave(octave)
                local.harmony[b, default: Harmony()].auto = false
            }
        }
    }
    func change(_ body: (inout Harmony) -> Void) {
        w.modify("Edit chord") { local in
            for b in w.bars { body(&local.harmony[b, default: Harmony()]) }
        }
    }
}
struct EditorTools: View {
    var w: Workbench
    let color: Color
    let dimensions: [EditDimension]
    var body: some View {
        GeometryReader { proxy in toolbar(compact: proxy.size.width < 1050) }.frame(height: 33)
    }
    func toolbar(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 9) {
            Group {
                if let t = w.track { TrackSymbol(track: t) } else { Image(systemName: "square.stack.3d.up.fill") }
            }
            .font(.system(size: 16, weight: .medium)).foregroundStyle(color)
            Menu {
                Button("All bars") {
                    w.bars = Positions(w.project.bars); w.steps = nil
                }
                ForEach(Array(w.project.bars), id: \.self) { b in
                    Button("Bar \(b+1)") {
                        w.bars = Positions(b); w.barAnchor = b; w.steps = nil
                    }
                }
                if w.steps != nil {
                    Divider()
                    Button("Fill selected steps") { w.paintSelection(true) }
                    Button("Erase selected steps") { w.paintSelection(false) }
                    Button("Clear step selection") { w.steps = nil }
                }
                Divider()
                Button(w.phrase.parent == nil ? "Reset selection" : "Reset selection to parent") {
                    w.resetSelection()
                }
            } label: {
                HStack(spacing: 4) {
                    Text(w.scope.title(in: w.project)).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                        .truncationMode(.middle).frame(maxWidth: compact ? 145 : 235, alignment: .leading).help(
                            w.scope.title(in: w.project))
                    Image(systemName: "chevron.down").font(.system(size: 9))
                }
            }.menuFace()
            if w.inheritedSelection {
                Image(systemName: "arrow.triangle.branch").foregroundStyle(color).help("Inherited from A")
            }
            if let t = w.track {
                Menu {
                    ForEach(StartPattern.choices(t), id: \.self) { pattern in
                        Button(pattern.rawValue) { w.pattern(pattern) }
                    }
                } label: {
                    Chip("Pattern", "chevron.down", compact: true).fixedSize()
                }.menuFace()
                Button {
                    w.inspecting.toggle()
                } label: {
                    Chip(
                        compact ? "" : "Select", "selection.pin.in.out", color: color, active: w.inspecting,
                        compact: true
                    ).fixedSize()
                }.help("Select events without changing steps · ⌘-click to toggle · ⇧-click to extend")
                if t.role != .drums { TieControl(w: w, color: color) }
                Button {
                    w.grooveTrack = t
                } label: {
                    Chip(
                        compact ? "" : "Groove", "metronome", color: color, active: w.project[strip: t].feel.active,
                        compact: true
                    ).fixedSize()
                }.help("Groove, swing and humanize  G")
                Menu {
                    let target = w.lane ?? t.lane
                    let muted = w.phrase.mutedTracks[t.id] == true
                    Button(muted ? "Unmute \(w.name(t)) in \(w.id)" : "Mute \(w.name(t)) in \(w.id)") {
                        w.modify("Section mute") { $0.mutedTracks[t.id] = !muted }
                    }
                    if t.role == .drums {
                        Button(
                            (w.phrase[target].muted == true ? "Unmute " : "Mute ") + target.kind.rawValue + " in "
                                + w.id
                        ) { w.transform(target, half: false) }
                    }
                    Button(w.thinningLabel(target)) {
                        w.transform(target, half: true)
                    }
                    if let local = w.project.phrases[w.id], local.parent != nil {
                        Button("Reset part to parent") {
                            w.modify("Reset part") { part in
                                for l in t.lanes { part.parts[l.key] = nil }
                                part.mutedTracks[t.id] = nil
                            }
                        }
                    }
                } label: {
                    let half = w.lane.map { w.phrase[$0].half == true } ?? false
                    Chip(
                        compact ? "" : (half ? "½ density" : "Section"), "square.stack", color: color, active: half,
                        compact: true
                    ).fixedSize()
                }.menuFace().help("Section mute and density")
            }
            Spacer(minLength: 1)
            Segments(items: dimensions, value: w.dim, color: color, name: { $0.rawValue }, locked: { w.isLocked($0) })
            { w.dim = $0 }.fixedSize()
            DividerLine(height: 23)
            HStack(spacing: 1) {
                IconButton(
                    w.isLocked(w.dim) ? "lock.fill" : "lock.open", "Toggle \(w.dim.rawValue.lowercased()) lock  L",
                    tint: w.isLocked(w.dim) ? color : .mist, size: 25
                ) { w.toggleLock() }
                Menu {
                    ForEach(dimensions, id: \.self) { d in
                        Button((w.isLocked(d) ? "Unlock " : "Lock ") + d.rawValue) { w.toggleLock(d) }
                    }
                    if w.lane != nil {
                        Divider()
                        Button(w.locks.count == 3 ? "Unlock whole bar" : "Lock whole bar") {
                            w.toggleLock(whole: true)
                        }
                        if w.steps != nil { Button("Unpin events") { w.unpin() } }
                    }
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(
                        Color.mist
                    ).frame(width: 15, height: 25)
                }.menuFace()
            }
            IconButton(
                "arrow.counterclockwise", w.phrase.parent == nil ? "Reset selection" : "Reset selection to parent",
                size: 24
            ) { w.resetSelection() }
            Button {
                w.explore()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "square.stack.3d.up.fill").font(.system(size: 13, weight: .semibold))
                    Text("Explore").font(.system(size: 13, weight: .bold))
                    if !compact {
                        Text("E").mono(10, .bold).frame(width: 16, height: 16).plate(
                            4, .black.opacity(0.08), .black.opacity(0.13))
                    }
                }.fixedSize().padding(.horizontal, compact ? 10 : 14).frame(height: 33).foregroundStyle(Color.ink)
                    .background(color.gradient, in: Capsule()).shadow(color: color.opacity(0.2), radius: 9)
                    .glassEffect(.clear.interactive(), in: .capsule)
            }.help("Explore \(w.dim.rawValue)  E" + (w.lockSummary.isEmpty ? "" : " · Locked " + w.lockSummary))
        }
    }
}
