import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Composition
import StudioHost

extension UTType {
    static var vesperProject: UTType { UTType(exportedAs: "studio.vesper.project", conformingTo: .json) }
}
@MainActor final class VesperDelegate: NSObject, NSApplicationDelegate {
    weak var workbench: Workbench?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if workbench?.closed != true && workbench?.confirmClose() == false { return .terminateCancel }
        workbench?.stop(true)
        return .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) {
        workbench?.audio.close()
        workbench?.rack.clear()
    }
}
@MainActor final class CloseProxy: NSObject, NSWindowDelegate {
    weak var w: Workbench?
    nonisolated(unsafe) weak var original: NSWindowDelegate?
    init(_ workbench: Workbench, _ delegate: NSWindowDelegate?) { self.w = workbench; self.original = delegate }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard w?.confirmClose() != false else { return false }
        return original?.windowShouldClose?(sender) ?? true
    }
    func windowWillClose(_ notification: Notification) {
        w?.closed = true
        w?.stop(true)
        w?.rack.closeEditors()
        original?.windowWillClose?(notification)
    }
    nonisolated override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        return MainActor.assumeIsolated { original?.responds(to: aSelector) ?? false }
    }
    nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
        original as? NSObject
    }
}

extension Workbench {
    var blocked: Bool { browsing || loading }
    func confirmClose() -> Bool {
        guard !loading else {
            status(
                bounceProgress != nil
                    ? "Finish or cancel WAV export first." : "Wait for the plug-in to finish loading.");
            return false
        }
        if browsing {
            let prompt = NSAlert()
            prompt.messageText = "Cancel this audition and close?"
            prompt.informativeText = "The uncommitted preview will be discarded."
            prompt.addButton(withTitle: "Cancel Audition")
            prompt.addButton(withTitle: "Keep Exploring")
            guard prompt.runModal() == .alertFirstButtonReturn else { return false }
            finish(false)
        }
        return confirmDiscard()
    }
    func confirmDiscard() -> Bool {
        guard !blocked else { status("Commit or cancel this audition first."); return false }
        if !dirty { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(project.name)”?"
        alert.informativeText = "Your latest changes will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Don’t Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func installProject(_ next: Project, url: URL?) {
        closeKeys(); stop(true); notice = nil
        rack.clear()
        worker?.cancel(); comparison = nil; project = next; saved = next; self.url = url
        card = 0; history = History(); unitDirty = false; missing.removeAll(); missingEffects.removeAll();
        mixer = nil; grooveTrack = nil; trackDialog = nil; openLinks = nil
        song = false; repeatSong = false; followSong = true; selected = true; inspecting = false; dim = .rhythm
        resolver = Resolver()
        select(next.tracks.first?.lane, 0, extend: false, toggle: false)
        refresh()
        window?.representedURL = url
        window?.title = next.name + " — Vesper"
        syncRack(reload: true)
    }
    func newProject() {
        guard !blocked else { return }
        pendingNew = nil
        showNew = true
    }
    func finishNew() {
        guard let next = pendingNew else { return }
        pendingNew = nil
        if confirmDiscard() { installProject(next, url: nil) }
    }
    func open() {
        guard !blocked else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.vesperProject, .json]
        panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        panel.title = "Open Vesper project"
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }
    func load(_ url: URL) {
        guard !blocked else { status("Finish the current audition or instrument change first."); return }
        do {
            var next = try ProjectFile.open(url)
            let edited = dirty
            guard confirmDiscard() else { return }
            // Saving the open document may have just replaced the very file being opened.
            if edited && !dirty && self.url?.standardizedFileURL == url.standardizedFileURL {
                next = try ProjectFile.open(url)
            }
            installProject(next, url: url)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        } catch { self.error = error.localizedDescription }
    }
    @discardableResult func save(as copy: Bool = false) -> Bool {
        guard !blocked else { return false }
        var target = url
        if copy || target == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.vesperProject]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = (url?.deletingPathExtension().lastPathComponent ?? project.name) + ".vesper"
            if let url { panel.directoryURL = url.deletingLastPathComponent() }
            panel.title = "Save Vesper project"
            guard panel.runModal() == .OK, let out = panel.url else { return false }
            target = out
        }
        guard let target else { return false }
        do {
            var output = project
            try rack.store(in: &output)
            try ProjectFile.save(output, to: target)
            saved = output; project = output; unitDirty = false; url = target
            window?.representedURL = target
            NSDocumentController.shared.noteNewRecentDocumentURL(target)
            status("Saved " + target.lastPathComponent)
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    func export(song: Bool) {
        guard !blocked else { return }
        let panel = NSSavePanel()
        panel.title = "Export MIDI"
        panel.nameFieldStringValue = project.name + (song ? " - Song" : " - " + id) + ".mid"
        panel.allowedContentTypes = [UTType(filenameExtension: "mid") ?? .data]
        panel.canCreateDirectories = true
        if let url { panel.directoryURL = url.deletingLastPathComponent() }
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            try MIDIFile.write(project, to: target, phrase: song ? nil : id)
            status("Exported " + target.lastPathComponent)
        } catch { self.error = error.localizedDescription }
    }
}
struct ProjectMenu: View {
    let w: Workbench
    var body: some View {
        Button("New…") { w.newProject() }
        Button("Open…") { w.open() }
        let recent = NSDocumentController.shared.recentDocumentURLs
        if !recent.isEmpty {
            Menu("Open Recent") {
                ForEach(recent, id: \.self) { url in Button(url.lastPathComponent) { w.load(url) } }
            }
        }
        Divider()
        Button("Save") { w.save() }
        Button("Save As…") { w.save(as: true) }
        Divider()
        Button("Export Phrase \(w.id) as MIDI…") { w.export(song: false) }
        Button("Export Song as MIDI…") { w.export(song: true) }
        Button("Export Phrase \(w.id) as WAV…") { w.exportAudio(song: false) }
        Button("Export Song as WAV…") { w.exportAudio(song: true) }
    }
}

struct NewSheet: View {
    let w: Workbench
    @State private var title = ""
    @State private var bars = 8
    @State private var tonic = 2
    @State private var mode = Mode.minor
    @State private var tempo = 124
    @State private var starter = true
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 21) {
            HStack(spacing: 12) {
                Mark().frame(width: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text("New project").font(.title2.weight(.semibold))
                    Text("An empty phrase in 4/4").font(.callout).foregroundStyle(Color.mist)
                }
            }
            TextField("Untitled", text: $title).textFieldStyle(.roundedBorder).controlSize(.large)
            HStack {
                Text("Tracks")
                Spacer()
                Segments(
                    items: [true, false], value: starter, color: .accent, name: { $0 ? "Starter five" : "Empty" }
                ) { starter = $0 }
            }
            HStack {
                Text("Bars")
                Spacer()
                Segments(items: [1, 2, 4, 8], value: bars, color: .accent, name: { String($0) }) { bars = $0 }
            }
            HStack {
                Text("Key")
                Spacer()
                Picker("Tonic", selection: $tonic) { ForEach(0..<12, id: \.self) { Text($0.tone).tag($0) } }
                    .labelsHidden().frame(width: 86)
                Picker("Mode", selection: $mode) {
                    Text("Major").tag(Mode.major)
                    Text("Natural minor").tag(Mode.minor)
                }.labelsHidden().frame(width: 148)
            }
            HStack {
                Text("Tempo")
                Spacer()
                Slider(value: Binding(get: { Double(tempo) }, set: { tempo = Int($0) }), in: 60...200, step: 1).frame(
                    width: 124)
                TextField("BPM", value: $tempo, format: .number).textFieldStyle(.roundedBorder).frame(width: 52)
                Stepper("BPM", value: $tempo, in: 60...200).labelsHidden()
                Text("BPM").foregroundStyle(Color.mist)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.bordered)
                Button("Create") {
                    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    var next = Project(
                        name: name.isEmpty ? "Untitled" : name, length: bars, tonic: tonic, mode: mode,
                        tempo: tempo.clamped(60...200))
                    if !starter { next.rack = [] }
                    w.pendingNew = next
                    dismiss()
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(25).frame(width: 408)
    }
}
extension Workbench {
    func exportAudio(song: Bool) {
        guard !blocked else { return }
        guard project.rack.contains(where: { $0.sound != nil }) else {
            status(BounceIssue.noInstrument.localizedDescription); return
        }
        let panel = NSSavePanel()
        panel.title = "Export stereo WAV"
        panel.nameFieldStringValue = project.name + (song ? " - Song" : " - " + id) + ".wav"
        panel.allowedContentTypes = [.wav]
        panel.canCreateDirectories = true
        if let url { panel.directoryURL = url.deletingLastPathComponent() }
        let times = [0, 2, 4, 8, 16]
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: times.map { $0 == 0 ? "Exact length" : "Add \($0) seconds" })
        popup.selectItem(at: song ? 2 : 0)
        let tail = NSStackView(views: [NSTextField(labelWithString: "Effect tails"), popup])
        tail.spacing = 12; tail.orientation = .horizontal
        let header = NSTextField(labelWithString: "48 kHz  ·  24-bit  ·  Includes effects, levels, mute and solo")
        header.textColor = .secondaryLabelColor
        let accessory = NSStackView(views: [tail, header])
        accessory.orientation = .vertical
        accessory.spacing = 7
        accessory.edgeInsets = NSEdgeInsets(top: 9, left: 10, bottom: 11, right: 10)
        accessory.frame.size = accessory.fittingSize
        panel.accessoryView = accessory
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        var snapshot = project
        do { try rack.store(in: &snapshot) } catch { self.error = error.localizedDescription; return }
        let phrase = song ? nil : id, extra = times[popup.indexOfSelectedItem]
        loading = true
        bounceProgress = 0
        bounceTask = Task { [weak self] in
            guard let self else { return }
            defer { loading = false; bounceTask = nil; bounceProgress = nil }
            do {
                let report = try await Bounce.write(snapshot, to: destination, phrase: phrase, tail: extra) {
                    self.bounceProgress = $0
                }
                if report.peak > 1 {
                    status("WAV exceeded 0 dBFS. Lower Master and export again to avoid clipping.")
                } else {
                    status("Exported " + destination.lastPathComponent)
                }
            } catch is CancellationError { status("Export cancelled") } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
