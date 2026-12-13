import AppKit
import SwiftUI
import Composition

@main struct VesperApp: App {
    @NSApplicationDelegateAdaptor(VesperDelegate.self) var delegate
    @State private var w = Workbench()
    var body: some Scene {
        Window("Vesper", id: "studio") {
            VStack(spacing: 0) {
                Workstation(w: w)
            }
            .preferredColorScheme(.dark)
            .background(WindowLink(w: w))
            .onAppear {
                delegate.workbench = w; w.start()
            }
            .onOpenURL { url in w.load(url) }
            .sheet(isPresented: $w.showNew, onDismiss: { w.finishNew() }) { NewSheet(w: w) }
            .sheet(item: $w.trackDialog) { TrackSheet(w: w, dialog: $0) }
            .onChange(of: w.dirty) { _, changed in w.window?.isDocumentEdited = changed }
        }
        .defaultSize(width: 1440, height: 900)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New…") { w.newProject() }.keyboardShortcut("n").disabled(w.blocked || !w.shortcutsActive)
                Button("Open…") { w.open() }.keyboardShortcut("o").disabled(w.blocked || !w.shortcutsActive)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { w.save() }.keyboardShortcut("s").disabled(w.blocked || !w.shortcutsActive)
                Button("Save As…") { w.save(as: true) }.keyboardShortcut("s", modifiers: [.shift, .command]).disabled(
                    w.blocked || !w.shortcutsActive)
                Divider()
                Button("Export Phrase as MIDI…") { w.export(song: false) }.disabled(w.blocked || !w.shortcutsActive)
                Button("Export Song as MIDI…") { w.export(song: true) }.disabled(w.blocked || !w.shortcutsActive)
                Divider()
                Button("Export Phrase as WAV…") { w.exportAudio(song: false) }.disabled(
                    w.blocked || !w.shortcutsActive)
                Button("Export Song as WAV…") { w.exportAudio(song: true) }.keyboardShortcut("b").disabled(
                    w.blocked || !w.shortcutsActive)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo " + w.history.undoLabel) { w.undo() }.keyboardShortcut("z").disabled(
                    w.blocked || !w.shortcutsActive || w.history.count == 0)
                Button("Redo " + w.history.redoLabel) { w.undo(true) }.keyboardShortcut(
                    "z", modifiers: [.command, .shift]
                ).disabled(w.blocked || !w.shortcutsActive || !w.history.canRedo)
            }
            CommandMenu("Tracks") {
                Button("Add Track…") { w.trackDialog = .add }.keyboardShortcut("t").disabled(
                    w.blocked || !w.shortcutsActive)
                Button("Duplicate Track") { if let track = w.track { w.duplicateTrack(track) } }.keyboardShortcut("d")
                    .disabled(w.blocked || !w.shortcutsActive || w.track == nil)
                Button("Track Settings…") { if let track = w.track { w.trackDialog = .settings(track) } }
                    .disabled(w.blocked || w.track == nil)
                Divider()
                Button(w.showMixer ? "Show Score" : "Mixer & Effects") {
                    if w.showMixer { w.mixer = nil } else { w.openMixer() }
                }.disabled(w.browsing)
                Button("Audition Notes…") { w.openKeys() }.disabled(w.blocked || w.track == nil)
                Button(w.currentTie == nil ? "Tie Bars" : "Untie Bars") { w.toggleTie() }
                    .disabled(
                        w.blocked || w.track == nil || w.track?.role == .drums || w.keyboard != nil || w.showMixer)
                Button("Groove & Humanize…") { w.grooveTrack = w.track }.disabled(w.blocked || w.track == nil)
            }
            CommandMenu("Playback") {
                Button(w.playing ? "Stop" : "Play") { w.toggle() }
                Button("All Notes Off") { w.stop(true) }
                Divider()
                Button("Explore Selection") { w.explore() }.disabled(w.blocked || w.keyboard != nil || !w.selected)
                Button("Create Variation") { w.vary() }.disabled(w.blocked || w.keyboard != nil)
            }
            CommandGroup(replacing: .help) {
                Button("Vesper Quick Start") {
                    var guide = Bundle.main.url(forResource: "Vesper Quick Start", withExtension: "pdf")
                    #if DEBUG
                        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                            .deletingLastPathComponent().deletingLastPathComponent()
                            .appending(path: "output/pdf/Vesper Quick Start.pdf")
                        if guide == nil { guide = source }
                    #endif
                    guard let guide, NSWorkspace.shared.open(guide) else {
                        w.error = "The quick start is missing. You can also find the guide in the Vesper package."
                        return
                    }
                }.keyboardShortcut("?", modifiers: [.command, .shift])
            }
        }
    }
}
struct WindowLink: NSViewRepresentable {
    var w: Workbench
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            w.window = window; w.closed = false
            let proxy = CloseProxy(w, window.delegate)
            w.closeProxy = proxy; window.delegate = proxy
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isMovableByWindowBackground = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.tabbingMode = .disallowed
            #if DEBUG
                if let path = ProcessInfo.processInfo.environment["VESPER_WINDOW"] {
                    try? "\(window.windowNumber)".write(toFile: path, atomically: true, encoding: .utf8)
                }
            #endif
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
struct Workstation: View {
    @Bindable var w: Workbench
    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let h = proxy.size.height
            let headers = max(265, min(302, width * 0.206))
            let editor = min(375, max(245, (h - 35) * 0.317))
            VStack(spacing: 0) {
                Transport(w: w, compact: width < 1320).frame(height: 76)
                VStack(spacing: 12) {
                    Arrangement(w: w, compact: width <= 1290).frame(height: 52)
                    if let bus = w.mixer {
                        MixerView(w: w, bus: bus)
                    } else {
                        HStack(spacing: 12) {
                            if let t = w.track, w.selected, !w.browsing {
                                ChannelStrip(w: w, t: t).id(t).frame(width: min(236, max(201, width * 0.154)))
                            }
                            VStack(spacing: 12) {
                                Score(w: w, headers: headers)
                                Group {
                                    if w.browsing { Tray(w: w) } else { Editor(w: w) }
                                }.frame(height: editor)
                            }
                        }
                    }
                }.padding(.horizontal, 18).padding(.bottom, 17)
            }
            .frame(width: width, height: h)
            .background {
                ZStack {
                    WindowMaterial()
                    Backdrop().frame(width: width, height: h).clipped()
                    Color.clear.contentShape(Rectangle()).onTapGesture {
                        if !w.browsing { w.selected = false; w.steps = nil }
                    }
                }
            }
            .overlay {
                if let t = w.grooveTrack {
                    Color.black.opacity(0.34).contentShape(Rectangle()).onTapGesture { w.grooveTrack = nil }
                    GrooveView(w: w, t: t).id(t)
                }
            }
            .overlay {
                if let k = w.keyboard {
                    Color.black.opacity(0.40).contentShape(Rectangle()).onTapGesture { w.closeKeys() }
                    AuditionKeyboard(w: w, k: k).id(ObjectIdentifier(k))
                }
            }
            .overlay {
                if let progress = w.bounceProgress {
                    Color.black.opacity(0.36).contentShape(Rectangle()).onTapGesture {}
                    VStack(alignment: .leading, spacing: 16) {
                        Label("Exporting stereo WAV", systemImage: "waveform").font(.headline)
                        ProgressView(value: progress).tint(Color.sea)
                        HStack {
                            Text("\(Int(progress*100))%").mono(12)
                            Spacer()
                            Button {
                                w.bounceTask?.cancel()
                            } label: {
                                Chip("Cancel")
                            }
                        }
                    }.padding(24).frame(width: 360).background(
                        Color.ink.opacity(0.88), in: RoundedRectangle(cornerRadius: 22)
                    )
                    .modifier(GlassPanel(color: .sea))
                }
            }
            .overlay(alignment: .top) {
                if let notice = w.notice {
                    Text(notice).font(.system(size: 12, weight: .medium)).padding(.horizontal, 16).padding(
                        .vertical, 9
                    )
                    .glassEffect(.regular, in: .capsule).shadow(radius: 7).padding(.top, 82)
                    .transition(.opacity.combined(with: .move(edge: .top))).allowsHitTesting(false)
                }
            }
        }
        .ignoresSafeArea()
        .frame(minWidth: 1150, minHeight: 765)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .tint(.accent)
        .alert("Vesper", isPresented: Binding(get: { w.error != nil }, set: { if !$0 { w.error = nil } })) {
            Button("OK", role: .cancel) { w.error = nil }
        } message: {
            Text(w.error ?? "")
        }
    }
}
