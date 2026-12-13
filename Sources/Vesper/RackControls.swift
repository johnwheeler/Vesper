import SwiftUI
import Composition
import StudioHost

extension Workbench {
    func scan() {
        guard !scanning else { return }
        scanning = true
        Task {
            let found = await Task.detached(priority: .utility) {
                UnitInfo.catalog()
            }.value
            instruments = found.0; processors = found.1; scanning = false
        }
    }
    func changeInstrument(_ sound: Sound?, track: Track) {
        changeRack("Change instrument", requiring: sound == nil ? nil : .instrument(track.id)) { p in
            p[strip: track].sound = sound
        }
    }
    private func reportMissing(_ issues: [Slot: String]) {
        missing = Set(project.tracks.filter { issues[.instrument($0.id)] != nil })
        missingEffects = Set(
            issues.keys.compactMap {
                if case .effect(let id) = $0 { return id }; return nil
            })
        if let message = issues.values.first {
            status(message + (issues.count > 1 ? " (+\(issues.count - 1) more)" : ""))
        }
    }
    /// Keep the working graph and the project intact while a plug-in is loading.
    func changeRack(
        _ caption: String, requiring slot: Slot? = nil,
        selectAfter: ((Project) -> Track?)? = nil, _ update: (inout Project) -> Void
    ) {
        guard !blocked else { return }
        do { try rack.store(in: &project) } catch { self.error = error.localizedDescription; return }
        var next = project
        update(&next)
        let focus = selectAfter?(next)
        let unitsChanged = project.plugins.mapValues(\.id) != next.plugins.mapValues(\.id)
        guard unitsChanged || slot != nil else {
            commit(caption, to: next)
            normalizeSelection(focus)
            return
        }
        loading = true
        Task {
            defer { loading = false }
            let generation = audio.generation
            do {
                let issues = try await rack.apply(next, requiring: slot, rollback: project)
                var output = next
                do { try rack.store(in: &output) } catch { status(error.localizedDescription) }
                commit(caption, to: output, reschedule: false)
                normalizeSelection(focus)
                reportMissing(issues)
            } catch { self.error = error.localizedDescription }
            if playing && audio.generation != generation { play(at: clock.songTick) }
        }
    }
    func syncRack(reload: Bool = false, resume: Double? = nil) {
        if reload && project.plugins.isEmpty { if let resume { play(at: resume) }; return }
        loading = true
        Task {
            defer { loading = false }
            do {
                let problems = try await rack.apply(project, reload: reload)
                reportMissing(problems)
            } catch { self.error = error.localizedDescription }
            if let resume { play(at: resume) }
        }
    }
    func changeOutput(device: UInt32, frames: Int) {
        let wasPlaying = playing, position = clock.songTick, old = audio.device
        stop(true)
        do {
            try audio.open(device: device, frames: frames)
            try rack.reconfigure(project)
        } catch {
            self.error = error.localizedDescription
            do { try audio.open(device: old); try rack.reconfigure(project) } catch {
                self.error = error.localizedDescription
            }
        }
        audio.mix(project)
        if wasPlaying && audio.online { play(at: position) }
    }
}
struct Instrument: View {
    let w: Workbench
    let track: Track
    @Environment(\.dismiss) private var dismiss
    @State var search = ""
    @State private var vst = false
    var current: Sound? { w.project[strip: track].sound }
    var missing: Bool { w.missing.contains(track) }
    var filtered: [UnitInfo] {
        w.instruments.filter {
            $0.isVST == vst && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                TrackSymbol(track: track).foregroundStyle(track.color)
                Text(w.name(track) + " instrument").font(.headline)
                Spacer()
                if w.loading { ProgressView().controlSize(.small) }
                IconButton("xmark", "Close", size: 22) { dismiss() }
            }
            if let current {
                Text(current.format + " · " + current.name).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                if missing {
                    Label(
                        "Instrument unavailable. This track is silent.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    Button("Try loading again") { w.changeInstrument(current, track: track) }.buttonStyle(.bordered)
                } else {
                    HStack {
                        Button {
                            dismiss(); Task { await w.rack.openEditor(track, title: w.name(track)) }
                        } label: {
                            Chip("Open Editor", "slider.horizontal.3", color: track.color, active: true)
                        }.disabled(w.browsing || w.loading)
                        Button("Close Editor") { w.rack.closeEditor(track) }.buttonStyle(.bordered)
                    }
                }
            }
            if current != nil {
                Button("Remove instrument", systemImage: "minus.circle") {
                    dismiss(); w.changeInstrument(nil, track: track)
                }.disabled(w.blocked).foregroundStyle(Color.mist)
            }
            Divider()
            HStack {
                Segments(items: [false, true], value: vst, color: track.color, name: { $0 ? "VST3" : "Audio Units" })
                { vst = $0 }
                Spacer()
                if w.scanning { ProgressView().controlSize(.small) }
                Button {
                    w.scan()
                } label: {
                    Chip(w.instruments.isEmpty ? "Scan instruments" : "Rescan", "arrow.clockwise", compact: true)
                }
                .disabled(w.scanning)
            }
            if w.instruments.isEmpty {
                Text("Scan installed Audio Units and VST3 instruments to use one here.").font(.system(size: 12))
                    .foregroundStyle(Color.mist).fixedSize(horizontal: false, vertical: true)
            } else {
                TextField(vst ? "Search VST3 instruments" : "Search Audio Unit instruments", text: $search)
                    .textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if filtered.isEmpty { Text("No matching instruments").foregroundStyle(Color.mist).padding(8) }
                        ForEach(filtered) { item in
                            Button {
                                dismiss(); w.changeInstrument(item.sound, track: track)
                            } label: {
                                HStack {
                                    Text(item.name).lineLimit(1).font(.system(size: 12))
                                    Spacer(minLength: 6)
                                    if item.unclassified {
                                        Text("Check type").font(.system(size: 10)).foregroundStyle(Color.mist)
                                            .help(
                                                "This bundle has no category. Vesper checks for an instrument when you select it."
                                            )
                                    }
                                    if item.id == current?.id {
                                        Image(systemName: "checkmark").foregroundStyle(track.color)
                                    }
                                }.padding(.horizontal, 8).frame(height: 29)
                                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                            }.disabled(w.browsing || w.loading)
                        }
                    }
                }.frame(height: 222)
            }
        }.padding(18).frame(width: 372).onAppear {
            vst = current?.isVST == true; if w.instruments.isEmpty { w.scan() }
        }
    }
}
