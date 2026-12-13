import SwiftUI
import Composition
import StudioHost

struct Transport: View {
    @Bindable var w: Workbench
    let compact: Bool
    var body: some View {
        HStack(spacing: compact ? 8 : 15) {
            HStack(spacing: 10) {
                Mark().frame(width: 33, height: 34).shadow(color: .accent.opacity(0.4), radius: 9)
                Menu {
                    ProjectMenu(w: w).disabled(w.blocked)
                    Divider()
                    Button("Audio Settings…") { w.showDevice = true }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("VESPER").font(.system(size: 9, weight: .bold)).tracking(2.35).foregroundStyle(
                            Color.accent)
                        HStack(spacing: 6) {
                            Text(w.project.name).font(.system(size: 16, weight: .semibold)).lineLimit(1).frame(
                                maxWidth: compact ? 115 : 160, alignment: .leading)
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(
                                Color.mist)
                            if w.dirty { Circle().fill(Color.accent).frame(width: 5, height: 5) }
                        }
                    }
                }.menuFace()
            }
            HStack(spacing: 0) {
                IconButton("arrow.uturn.backward", "Undo  ⌘Z", size: 26) { w.undo() }.disabled(
                    w.browsing || w.history.count == 0)
                IconButton("arrow.uturn.forward", "Redo  ⇧⌘Z", size: 26) { w.undo(true) }.disabled(
                    w.browsing || !w.history.canRedo)
            }
            Spacer(minLength: 1)
            HStack(spacing: 8) {
                IconButton("backward.end.fill", "Return to start", tint: .white, size: 29) {
                    if w.playing { w.play(at: 0) } else { w.stop() }
                }
                Button {
                    w.toggle()
                } label: {
                    Image(systemName: w.playing ? "stop.fill" : "play.fill").font(.system(size: 17, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(Color.ink).offset(x: w.playing ? 0 : 1).frame(width: 43, height: 43)
                        .background(
                            LinearGradient(
                                colors: [Color(rgb: 0xA0FFE1), .sea, Color(rgb: 0x51D8B9)], startPoint: .topLeading,
                                endPoint: .bottomTrailing), in: Circle()
                        )
                        .overlay { Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1) }
                        .shadow(color: .sea.opacity(0.26), radius: 11)
                        .glassEffect(.clear.interactive(), in: .circle)
                }.help("Play / Stop  Space").accessibilityLabel(w.playing ? "Stop" : "Play")
                IconButton("speaker.slash", "Panic · All notes off", size: 27) { w.stop(true) }
            }.padding(.horizontal, 9).padding(.vertical, 5)
                .glassEffect(.regular, in: .capsule)
            HStack(spacing: compact ? 11 : 16) {
                Position(clock: w.clock, song: w.song && !w.browsing)
                DividerLine()
                NumberField(title: "BPM", value: w.project.tempo, range: 60...200) { tempo in
                    w.edit("Change tempo") { $0.tempo = tempo }
                }.disabled(w.browsing)
                DividerLine()
                Menu {
                    ForEach(0..<12, id: \.self) { key in
                        Menu(key.tone) {
                            ForEach(Mode.allCases, id: \.self) { mode in
                                Button(key.tone + " " + mode.rawValue) { w.changeKey(key, mode) }
                            }
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Micro("Key")
                        HStack(spacing: 6) {
                            Text(w.project.tonic.tone + " " + w.project.mode.rawValue.lowercased()).font(
                                .system(size: 14, weight: .semibold))
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(
                                Color.mist)
                        }
                    }
                }.menuFace().disabled(w.browsing)
                DividerLine()
                NumberField(title: "Swing", value: Int(w.project.swing.rounded()), range: 50...70, suffix: "%") { v in
                    w.edit("Change swing") { $0.swing = v == 67 ? 200 / 3 : Double(v) }
                }.disabled(w.browsing)
            }.padding(.horizontal, compact ? 13 : 19).padding(.vertical, 9)
                .plate(15, .black.opacity(0.235), .white.opacity(0.10))
            Segments(items: [false, true], value: w.song, color: .white, name: { $0 ? "Song" : "Phrase" }) {
                w.changeScope($0)
            }
            .disabled(w.browsing)
            if !compact || w.song {
                IconButton(
                    "repeat", "Repeat song · Phrase always loops", tint: !w.song || w.repeatSong ? .sea : .mist,
                    size: 28
                ) {
                    if w.song {
                        w.repeatSong.toggle(); if w.playing { w.play() }
                    } else {
                        w.status("Phrase mode always loops")
                    }
                }.disabled(w.browsing)
            }
            Spacer(minLength: 1)
            HStack(spacing: 9) {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 13)).foregroundStyle(Color.mist)
                LevelSlider(value: w.project.master, color: .white, width: compact ? 56 : 84, label: "Master volume")
                { v in w.mix { $0.master = v } }
                Meter(clock: w.clock, index: Bus.master.slot, color: .sea).frame(height: 25)
            }
            IconButton("slider.horizontal.3", "Audio settings", tint: .white, size: 30) { w.showDevice = true }
                .popover(isPresented: $w.showDevice, arrowEdge: .bottom) { DevicePanel(w: w) }
        }.padding(.leading, 89).padding(.trailing, 24)
            .frame(maxHeight: .infinity)
            .background { TitleBarSurface(w: w) }
    }
}

struct Position: View {
    let clock: DisplayClock
    let song: Bool
    var body: some View {
        let tick = Int(song ? clock.songTick : clock.tick)
        VStack(alignment: .leading, spacing: 3) {
            Micro("Position")
            Text(String(format: "%02d.%d.%02d", tick / barTicks + 1, tick / ppq % 4 + 1, tick / stepTicks % 4 + 1))
                .mono(15, .semibold).foregroundStyle(Color.sea)
        }.fixedSize()
    }
}
struct NumberField: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    var suffix = ""
    let update: (Int) -> Void
    @State private var show = false
    @State private var draft = 0
    var body: some View {
        Button {
            draft = value; show = true
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Micro(title)
                HStack(spacing: 4) {
                    Text("\(value)" + suffix).mono(15, .semibold)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.quiet)
                }
            }
        }.fixedSize().popover(isPresented: $show) {
            VStack(alignment: .leading, spacing: 13) {
                Text(title).font(.headline)
                HStack {
                    TextField(title, value: $draft, format: .number).frame(width: 62).onSubmit { show = false }
                    Stepper(title, value: $draft, in: range).labelsHidden()
                    Spacer()
                    Button("Done") { show = false }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
                Slider(
                    value: Binding(get: { Double(draft) }, set: { draft = Int($0) }),
                    in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
            }.padding(18).frame(width: 226).onDisappear { update(draft.clamped(range)) }
        }
    }
}
struct DevicePanel: View {
    @Bindable var w: Workbench
    @State var outputs: [Device] = []
    @State var device: UInt32 = 0
    @State var frames: Int = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Audio settings", systemImage: "hifispeaker.2").font(.headline)
            Picker("Output", selection: $device) { ForEach(outputs) { output in Text(output.name).tag(output.id) } }
            Picker("Buffer", selection: $frames) {
                Text("Device default").tag(0)
                ForEach([64, 128, 256, 512, 1024, 2048], id: \.self) { Text("\($0) samples").tag($0) }
            }
            Text("\(Int(w.audio.rate)) Hz  ·  \(w.audio.frames) samples  ·  Stereo").foregroundStyle(Color.mist)
            Text("Changing the buffer also changes it for other apps using this device.").font(.caption)
                .foregroundStyle(Color.mist)
            Button("Apply") {
                w.changeOutput(device: device, frames: frames)
                w.showDevice = false
            }.buttonStyle(.borderedProminent)
        }.padding(22).frame(width: 340).onAppear {
            outputs = Device.outputs(); device = w.audio.device
        }
    }
}
struct Arrangement: View {
    var w: Workbench
    let compact: Bool
    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.split.3x1").font(.system(size: 15)).foregroundStyle(Color.mist)
                Micro("Arrangement")
            }.padding(.trailing, 5)
            ScrollView(.horizontal) {
                HStack(spacing: 7) {
                    ForEach(Array(w.project.arrangement.enumerated()), id: \.element.id) { i, card in
                        let sounding = w.playing && w.song && !w.browsing && w.clock.card == i
                        let active = w.card == i
                        let palette = [Color.accent, Color.sea, Color(rgb: 0xFFBA88), Color(rgb: 0x79C1FF)]
                        let color = palette[(Int(card.phrase.utf8.first ?? 65) + 3) % 4]
                        HStack(spacing: 4) {
                            Button {
                                w.chooseCard(i)
                            } label: {
                                HStack(spacing: 11) {
                                    Image(systemName: sounding ? "play.fill" : "circle.grid.2x2.fill")
                                        .font(.system(size: 9)).foregroundStyle(
                                            sounding ? Color.sea : Color.mist.opacity(0.58))
                                    Text(card.phrase).font(.system(size: 15, weight: .bold))
                                    if w.project.phrases[card.phrase]?.parent != nil {
                                        Image(systemName: "link").font(.system(size: 11))
                                    }
                                }.padding(.leading, 10).frame(height: 31).contentShape(Rectangle())
                            }
                            Menu {
                                ForEach(1...8, id: \.self) { count in
                                    Button("Repeat ×\(count)") {
                                        w.edit("Set repeats") { $0.arrangement[i].repeats = count }
                                    }
                                }
                                Divider()
                                Button("Move Left") { w.moveCard(from: i, to: i - 1) }.disabled(i == 0)
                                Button("Move Right") { w.moveCard(from: i, to: i + 1) }.disabled(
                                    i == w.project.arrangement.count - 1)
                                Button("Duplicate occurrence") {
                                    w.edit("Duplicate") {
                                        $0.arrangement.insert(Section(card.phrase, repeats: card.repeats), at: i + 1)
                                    }
                                }
                                Button("Create variation") {
                                    w.chooseCard(i); w.vary()
                                }
                                if w.project.phrases[card.phrase]?.parent != nil {
                                    Button("Make Independent") { w.edit("Detach phrase") { $0.detach(card.phrase) } }
                                }
                                Divider()
                                Button("Remove", role: .destructive) {
                                    w.edit("Remove section") { $0.arrangement.remove(at: i) }
                                }.disabled(w.project.arrangement.count == 1)
                            } label: {
                                HStack(spacing: 3) {
                                    Text("×\(card.repeats)").mono(11)
                                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                                }.padding(.horizontal, 8).frame(height: 30)
                            }.menuFace()
                        }.foregroundStyle(active ? color : .mist)
                            .plate(
                                9, color.opacity(active ? 0.18 : 0.06),
                                sounding ? Color.sea : color.opacity(active ? 0.6 : 0.14)
                            )
                            .hoverAccent(color, radius: 9)
                            .draggable(card.id.uuidString)
                            .dropDestination(for: String.self) { list, _ in
                                guard
                                    let from = w.project.arrangement.firstIndex(where: {
                                        $0.id.uuidString == list.first
                                    })
                                else { return false }
                                w.moveCard(from: from, to: i)
                                return true
                            }
                    }

                }
            }.scrollIndicators(.never)
            Menu {
                ForEach(w.project.phrases.keys.sorted(), id: \.self) { key in
                    Button("Add \(key) again") {
                        w.edit("Add \(key)") { $0.arrangement.append(Section(key)) }
                    }
                }
            } label: {
                Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).frame(
                    width: 32, height: 31
                ).plate(9)
            }.menuFace().help("Add a phrase")
            Button {
                w.vary()
            } label: {
                Chip("Variation", "point.3.connected.trianglepath.dotted")
            }.help("Create linked variation  V")

            if w.song {
                Button {
                    w.followSong.toggle()
                    if w.followSong { w.followOccurrence() }
                } label: {
                    Chip("Follow", "location.fill", color: .sea, active: w.followSong, compact: true)
                }
                .help("Follow the playing section. Select a card or bar to stay in the current editor.")
            }
            let count = w.project.arrangement.filter { $0.phrase == w.id }.reduce(0) { $0 + $1.repeats }
            if count > 1 && !compact {
                Text("\(w.id) appears \(count) times").font(.system(size: 12)).foregroundStyle(Color.accent)
            }
            Text("\(w.project.length) \(w.project.length == 1 ? "bar" : "bars")  ·  4/4").font(
                .system(size: 12, weight: .medium)
            ).foregroundStyle(Color.mist)
            DividerLine(height: 18)
            Text("\(w.project.songBars) \(w.project.songBars == 1 ? "bar" : "bars") in song").font(
                .system(size: 12, weight: .medium)
            ).foregroundStyle(Color.mist)
            DividerLine(height: 24)
            Button {
                w.trackDialog = .add
            } label: {
                Chip("Track", "plus")
            }.help("Add track  ⌘T").disabled(w.blocked)
            Button {
                if w.showMixer { w.mixer = nil } else { w.openMixer() }
            } label: {
                Chip(
                    w.showMixer ? "Score" : "Mixer", w.showMixer ? "music.note.list" : "slider.vertical.3",
                    color: .sea, active: w.showMixer)
            }.help("Switch score and mixer  M")
        }.padding(.horizontal, 17).frame(maxHeight: .infinity)
            .plate(15, .white.opacity(0.035), .white.opacity(0.10))
            .glassEffect(.clear, in: .rect(cornerRadius: 15))
            .disabled(w.browsing)
    }
}
