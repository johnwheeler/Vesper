import SwiftUI
import Composition

struct Tray: View {
    var w: Workbench
    @State private var pressedSlot: Int?
    var body: some View {
        if let c = w.comparison {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up").foregroundStyle(Color.accent)
                    Menu {
                        ForEach(
                            c.explorer.scope.isHarmony
                                ? [EditDimension.harmony, .voicing]
                                : (w.lane?.isDrum == true
                                    ? [.rhythm, .expression] : [.rhythm, .pitch, .expression]), id: \.self
                        ) { dimension in
                            Button(dimension.rawValue) { w.exploreDimension(dimension) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(w.dim.rawValue).font(.system(size: 16, weight: .semibold))
                            Image(systemName: "chevron.down").font(.system(size: 10))
                        }
                    }.menuFace()
                    Menu {
                        ForEach(Generator.choices(w.dim, w.lane), id: \.self) { generator in
                            Button(generator.rawValue) { w.chooseGenerator(generator) }.help(generator.detail)
                        }
                    } label: {
                        Chip(
                            c.explorer.generator.rawValue, "wand.and.stars", color: .accent, active: true,
                            compact: true)
                    }.menuFace().help(c.explorer.generator.detail)
                    Text(c.explorer.scope.title(in: c.explorer.snapshot)).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.mist).lineLimit(1).truncationMode(.middle)
                    if !w.lockSummary.isEmpty {
                        Label(w.lockSummary, systemImage: "lock.fill").font(.system(size: 11, weight: .medium))
                            .lineLimit(1).foregroundStyle(Color.accent)
                    }
                    Spacer()
                    Text("Variation").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.mist)
                    LevelSlider(value: Double(c.amount) / 100, color: .accent, width: 106, label: "Variation amount")
                    { amount in
                        w.comparison?.amount = Int((amount * 100).rounded()); w.prepareBank()
                    }
                    Text("\(c.amount)%").mono(12).frame(width: 35)
                    DividerLine(height: 21)
                    Segments(
                        items: [true, false], value: c.focused, color: .sea,
                        name: { $0 ? "Hear in context" : "Full loop" }
                    ) { w.context($0) }
                    IconButton("backward.end.fill", "Restart at pickup", tint: .white) { w.play(at: 0) }
                }
                HStack(spacing: 7) {
                    ForEach(0...8, id: \.self) { i in
                        let option = c.bank[i]
                        let selected = i == c.selected
                        let sounding = w.playing && w.audibleSlot == i
                        let pending = w.pendingSlot == i
                        let available = (i == 0 || option != nil) && !c.preparing
                        let hue = i == 0 ? Color.sea : (w.track?.color ?? .accent)
                        let original = c.explorer.original
                        let title =
                            i == 0
                            ? (w.lane == nil && w.bars.count == 1 ? original.chords[w.bar].name : "Original")
                            : option?.title ?? "—"
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 4) {
                                Text("\(i)").mono(11, .semibold).foregroundStyle(selected ? Color.ink : Color.white)
                                    .frame(width: 21, height: 20).background(
                                        selected ? hue : Color.tile, in: RoundedRectangle(cornerRadius: 5))
                                Spacer(minLength: 0)
                                if pending {
                                    Image(systemName: "clock").help("Pending")
                                } else if sounding {
                                    Image(systemName: "waveform").foregroundStyle(Color.sea).help("Sounding")
                                } else if selected {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(hue)
                                }
                            }
                            if i == 0 || option != nil {
                                PreviewDrawing(
                                    result: option?.resolved ?? original, scope: c.explorer.scope,
                                    dim: c.explorer.dimension, color: hue
                                )
                                .padding(.vertical, 3)
                            } else {
                                Spacer(minLength: 0)
                            }
                            Text(title).font(.system(size: 16, weight: .semibold, design: .rounded)).lineLimit(1)
                                .minimumScaleFactor(0.65)
                            Text(i == 0 ? "Hold to compare" : option?.summary ?? "Unavailable")
                                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.mist)
                                .lineLimit(2, reservesSpace: true).minimumScaleFactor(0.80).multilineTextAlignment(
                                    .leading)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(11)
                        .plate(12, hue.opacity(selected ? 0.18 : 0.054), hue.opacity(selected ? 0.84 : 0.17))
                        .hoverAccent(available ? hue : .clear, radius: 12)
                        .opacity(available ? 1 : 0.4).contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0).onChanged { _ in
                                guard available, pressedSlot == nil else { return }
                                pressedSlot = i
                                if i == 0 { w.hold(true) } else { w.preview(i) }
                            }.onEnded { _ in
                                if pressedSlot == 0 { w.hold(false) }
                                pressedSlot = nil
                            }
                        )
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton).accessibilityAction { if available { w.preview(i) } }
                    }
                }
                HStack(spacing: 10) {
                    Button {
                        w.switchBank(-1)
                    } label: {
                        Chip("Back", "chevron.backward")
                    }.disabled(c.number == 0)
                    Text("Bank \(c.number+1)").font(.system(size: 13, weight: .medium))
                    Button {
                        w.switchBank(1)
                    } label: {
                        Chip("More ideas  R", "chevron.forward", color: .accent, active: true)
                    }
                    if c.preparing {
                        ProgressView().controlSize(.small)
                    } else if !c.bank.explanation.isEmpty {
                        Text(c.bank.explanation).font(.caption).foregroundStyle(Color.mist)
                    } else {
                        Text(
                            w.playing
                                ? "Sounding  \(w.audibleSlot)" + (w.pendingSlot.map { "    Pending  \($0)" } ?? "")
                                : "Select 1–8 to audition"
                        )
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.sea)
                    }
                    Spacer(minLength: 0)
                    Button {
                        w.finish(false)
                    } label: {
                        Chip("Cancel  ⎋")
                    }
                    Button {
                        w.finish(true, variation: true)
                    } label: {
                        Chip("Keep + Variation", "pin")
                    }.disabled(c.selected == 0 || c.preparing)
                    Button {
                        w.finish(true)
                    } label: {
                        Label("Commit  ↵", systemImage: "checkmark").font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 15).frame(height: 32)
                            .foregroundStyle(Color.ink).background(Color.accent, in: Capsule())
                    }.disabled(c.selected == 0 || c.preparing)
                }
            }.padding(.horizontal, 20).padding(.vertical, 17)
                .modifier(GlassPanel(color: w.track?.color ?? .accent))
        }
    }
}
