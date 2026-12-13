import AppKit
import SwiftUI
import Observation
import Composition
import StudioHost

@MainActor @Observable final class DisplayClock {
    var tick: Double = 0
    var songTick: Double = 0
    var card = 0
    var meters = [Int: Double]()
    var masterOver = false
    @ObservationIgnored var overUntil = 0.0
    var sounding: UInt64 = 0
    var delay: Double = 0
}

struct Comparison {
    var explorer: Explorer
    var bank = Bank()
    var number = 0
    var selections: [Int: Int] = [:]
    var fingerprints: [Int: [Int: Set<UInt64>]] = [:]
    var selected: Int {
        // A temporary limit (such as zero variation) must not lose a choice.
        get {
            guard let slot = selections[number], bank[slot] != nil else { return 0 }
            return slot
        }
        set { selections[number] = newValue }
    }
    var holding = false
    var amount = 100
    var focused: Bool
    var wasPlaying: Bool
    var wasSong: Bool
    var occurrence = 0
    var preparing = false
    var resumeTick: Double = 0
    var queuedSlot: Int?
    var current: Candidate? { holding || preparing ? nil : bank[selected] }
}

@MainActor @Observable final class Workbench {
    private static let openingProject = Project()
    var project = Workbench.openingProject
    var history = History()
    var revision: UInt64 = 1
    var saved = Workbench.openingProject
    var url: URL?
    var unitDirty = false
    var dirty: Bool { unitDirty || project != saved }
    var loading = false
    var bounceProgress: Double?
    @ObservationIgnored var bounceTask: Task<Void, Never>?
    var scanning = false
    var instruments: [UnitInfo] = []
    var processors: [UnitInfo] = []
    var missingEffects = Set<UUID>()
    var mixer: Bus?
    var trackDialog: TrackDialog?
    var grooveTrack: Track?
    var keyboard: KeyboardSession?
    @ObservationIgnored var restoreFrame: NSRect?
    var proposedDonor: Track?
    var showMixer: Bool { mixer != nil }
    func name(_ track: Track) -> String { project[strip: track].name }
    var missing = Set<Track>()
    var showNew = false
    var pendingNew: Project?
    var closed = false
    var shortcutsActive = true
    var acceptsKeys: Bool {
        guard let window, window.isKeyWindow, window.attachedSheet == nil, !(window.firstResponder is NSTextView)
        else { return false }
        return true
    }
    var closeProxy: CloseProxy?
    let rack: Rack
    var card = 0
    var id: String { project.arrangement[card].phrase }
    var lane: Lane? = .kick
    var track: Track? { lane?.track }
    var bars = Positions(0)
    var barAnchor = 0
    var stepAnchor: Int?
    var bar: Int { bars.lowerBound }
    var steps: Positions? { didSet { if steps == nil { stepAnchor = nil } } }
    var step: Int? { steps?.lowerBound }
    var dim: EditDimension = .rhythm
    var inspecting = false
    var selected = true
    var drumGroup = false
    var scope: Scope {
        Scope(id, bars, lanes: drumGroup ? (track?.lanes ?? []) : (lane.map { [$0] } ?? []), steps: steps)
    }
    var resolved: Resolution = Workbench.openingProject.resolve()
    var display: Resolution { comparison?.current?.resolved ?? resolved }
    var phrase: Phrase { display.phrase }
    var comparison: Comparison?
    var browsing: Bool { comparison != nil }
    var playing = false
    var song = false
    var repeatSong = false
    var followSong = true
    #if DEBUG
        var diagnosticRoot: URL {
            let path =
                ProcessInfo.processInfo.environment["VESPER_DIAGNOSTIC_ROOT"]
                ?? FileManager.default.currentDirectoryPath
            return URL(fileURLWithPath: path)
        }
    #endif
    var notice: String?
    var error: String?
    var showDevice = false
    var openLinks: Lane?
    var proposedLink: RhythmLink?
    var highlight: Lane?
    var highlightHarmony = false
    var latest: UInt64 = 0
    var audibleSlot = 0
    var pendingSlot: Int?
    var preparedMs: Double = 0
    let audio: Audio
    init() {
        let audio = Audio()
        self.audio = audio
        self.rack = Rack(audio)
    }
    let clock = DisplayClock()
    @ObservationIgnored var timeline: Timeline?
    @ObservationIgnored var stagedTimeline: Timeline?
    @ObservationIgnored var resolver = Resolver()
    @ObservationIgnored var worker: Task<Void, Never>?
    @ObservationIgnored var clearNotice: Task<Void, Never>?
    @ObservationIgnored var timer: Timer?
    @ObservationIgnored var monitor: Any?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var savedScopes: [UInt64: Int] = [:]
    @ObservationIgnored var started = false
    @ObservationIgnored var gestureStart: (Project, Int, String)?
    func live(_ label: String, music: Bool = false, _ adjust: (inout Project) -> Void) {
        guard !blocked else { return }
        if gestureStart == nil { gestureStart = (project, card, label) }
        var p = project
        if music { p.expireHolds() }
        adjust(&p)
        if p != project {
            project = p
            if music { refresh() } else { audio.mix(p) }
        }
    }
    func endGesture() {
        if let (before, index, label) = gestureStart, before != project {
            history.record(label, before, index)
        }
        gestureStart = nil
    }

    func start() {
        guard !started else { return }
        started = true
        rack.parameterChanged = { [weak self] in
            guard let self, !loading else { return }
            unitDirty = true
        }
        #if DEBUG
            if CommandLine.arguments.contains("--gallery") { audio.useDiagnosticSink(); Task { await gallery() } }
            if CommandLine.arguments.contains("--integration") {
                audio.useDiagnosticSink(); Task { await integration() }
            }
            if CommandLine.arguments.contains("--document-check") { Task { await documentCheck() } }
        #endif
        do { try audio.open(); audio.mix(project) } catch { self.error = error.localizedDescription }
        timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer!, forMode: .common)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.key(event) == true }
            return handled ? nil : event
        }
    }
    func poll() {
        rack.pollControllers()
        if shortcutsActive != acceptsKeys {
            shortcutsActive = acceptsKeys
            if !shortcutsActive && comparison?.holding == true { hold(false) }
            if !shortcutsActive && keyboard?.pressed != nil { releaseKey(true) }
        }
        guard audio.online else { return }
        let s = audio.status
        if clock.sounding != s.sounding {
            clock.sounding = s.sounding
            clock.delay = s.readyDelayMs
            audibleSlot = savedScopes[s.sounding] ?? 0
            if s.sounding == latest {
                pendingSlot = nil
                if let stagedTimeline { timeline = stagedTimeline; self.stagedTimeline = nil }
            }
            savedScopes = savedScopes.filter { $0.key > s.sounding }
            audio.collect()
            if browsing {
                print(String(format: "[Preview] ready %.2f ms • scheduled %.2f ms", preparedMs, clock.delay))
            }
        }
        if playing, let timeline {
            clock.tick = timeline.localTick(s.tick)
            clock.songTick = s.tick
            let currentCard = song && !browsing ? timeline.card(s.tick) : card
            if clock.card != currentCard { clock.card = currentCard }
            if followSong && song && !browsing && card != currentCard && s.playing && s.sounding == latest {
                followOccurrence()
            }
            if !s.playing && s.sounding == latest { playing = false; clock.tick = 0; clock.songTick = 0 }
        }
        if audio.takeMasterOver() {
            clock.overUntil = s.sampleTime + s.rate
            if !clock.masterOver { clock.masterOver = true }
        } else if clock.masterOver && s.sampleTime >= clock.overUntil {
            clock.masterOver = false
        }
        let levels = Dictionary(
            uniqueKeysWithValues: project.buses.map { ($0.slot, min(1, max(0, audio.meter($0.slot)))) })
        if levels.count != clock.meters.count
            || levels.contains(where: { abs($0.value - (clock.meters[$0.key] ?? 0)) > 0.002 })
        {
            clock.meters = levels
        }
    }
    func status(_ text: String) {
        notice = text; clearNotice?.cancel()
        clearNotice = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            if !Task.isCancelled { self?.notice = nil }
        }
    }
    func play(at tick: Double = -1, quantize: Bool = true, restoring occurrence: Int? = nil) {
        guard audio.online else { error = "Choose an available stereo output in Audio Settings."; return }
        let start = ProcessInfo.processInfo.systemUptime
        var next: Timeline
        if let c = comparison {
            next = .phrase(display, context: c.focused ? bars.hull : nil)
        } else if song {
            next = .song(project, selected: card, using: &resolver)
            if let occurrence, occurrence < next.length { next.sectionOffset = occurrence }
        } else {
            next = .phrase(display)
        }
        let plan = Prepared(next, tempo: project.tempo, loop: browsing || !song || repeatSong)
        latest &+= 1
        let slot = comparison?.current?.id ?? 0
        savedScopes[latest] = slot
        pendingSlot = slot
        preparedMs = (ProcessInfo.processInfo.systemUptime - start) * 1000
        audio.submit(plan, request: latest, at: tick, quantize: quantize)
        if playing && tick < 0 { stagedTimeline = next } else { timeline = next; stagedTimeline = nil }
        playing = true
    }
    func stop(_ panic: Bool = false) {
        if playing && browsing { comparison?.resumeTick = clock.tick }
        audio.stop(panic: panic)
        playing = false; pendingSlot = nil; stagedTimeline = nil
        savedScopes.removeAll(keepingCapacity: true)
        clock.tick = 0; clock.songTick = 0
        if panic { status("All notes off") }
    }
    func toggle() {
        if playing { stop(); return }
        play(at: 0)
        if !browsing, keyboard == nil, playing, !project.tracks.contains(where: rack.available) {
            status("MIDI only · Choose Add instrument in the channel strip to hear this project.")
        }
    }
    func changeScope(_ song: Bool) {
        guard !browsing else { return }
        self.song = song
        followSong = true
        if playing { play(at: 0) }
    }
    func followOccurrence() {
        guard song, !browsing, playing, project.arrangement.indices.contains(clock.card) else { return }
        card = clock.card
        resolved = resolver.resolve(project, id)
    }
    func anchorSelection() {
        if song && playing && !browsing { followSong = false }
    }
    func commit(_ label: String, to p: Project, newCard: Int? = nil, reschedule: Bool = true) {
        guard !browsing, p != project else { return }
        history.record(label, project, card)
        let occurrence = project.arrangement[card].id
        project = p
        card = min(p.arrangement.count - 1, newCard ?? p.arrangement.firstIndex { $0.id == occurrence } ?? card)
        refresh(reschedule: reschedule)
    }
    func edit(_ label: String, _ block: (inout Project) throws -> Void) {
        guard !loading else { status("Loading plug-ins…"); return }
        guard !browsing else { status("Commit or cancel this audition first."); return }
        var p = project
        p.expireHolds()
        do { try block(&p); commit(label, to: p) } catch { status(error.localizedDescription) }
    }
    func modify(_ label: String, _ block: (inout Phrase) -> Void) {
        edit(label) { p in block(&p.phrases[id]!) }
    }
    func refresh(reschedule: Bool = true) {
        revision &+= 1
        resolved = resolver.resolve(project, id)
        let generation = audio.generation
        audio.mix(project)
        if let issue = audio.configurationError { error = issue.localizedDescription }
        if playing && reschedule { play(at: audio.generation == generation ? -1 : clock.songTick) }
    }
    func mix(_ block: (inout Project) -> Void) {
        block(&project); audio.mix(project)
    }
    func undo(_ redo: Bool = false) {
        guard !browsing, !loading else { return }
        if keyboard != nil { closeKeys() }
        endGesture()
        do { try rack.store(in: &project) } catch { self.error = error.localizedDescription; return }
        guard let value = history.move(redo: redo, from: project, card: card) else { return }
        let old = project, position = playing ? clock.songTick : nil
        project = value.project; project.master = old.master; card = value.card
        let oldPlugins = old.plugins
        for index in project.rack.indices {
            guard let prior = old.rack.first(where: { $0.id == project.rack[index].id }) else { continue }
            if prior.sound?.id == project.rack[index].sound?.id { project.rack[index].sound = prior.sound }
            project.rack[index].mute = prior.mute
            project.rack[index].solo = prior.solo
            project.rack[index].gain = prior.gain
            project.rack[index].pan = prior.pan
            project.rack[index].sends = prior.sends
        }
        for bus in project.buses {
            for index in project[effects: bus].indices {
                let fx = project[effects: bus][index]
                if let prior = oldPlugins[.effect(fx.id)], prior.id == fx.plugin.id {
                    project[effects: bus][index].plugin = prior
                }
            }
        }
        for i in project.returns.indices {
            project.returns[i].gain = old.returns[i].gain
            project.returns[i].mute = old.returns[i].mute
        }
        normalizeSelection()
        let changed = oldPlugins.mapValues(\.id) != project.plugins.mapValues(\.id)
        refresh(reschedule: !changed)
        if changed { syncRack(resume: position) }
        status((redo ? "Redid " : "Undid ") + value.caption)
    }
    func select(_ target: Lane?, _ bar: Int? = nil, all: Bool = false, extend: Bool? = nil, toggle: Bool? = nil) {
        guard !browsing else { return }
        anchorSelection()
        if let bar {
            let same = target?.track == track && selected
            if same && (toggle ?? NSEvent.modifierFlags.contains(.command)) {
                bars = bars.toggling(bar)
                barAnchor = bars.contains(bar) ? bar : bars.lowerBound
            } else if same && (extend ?? NSEvent.modifierFlags.contains(.shift)) {
                bars = Positions(min(barAnchor, bar)...max(barAnchor, bar))
            } else {
                bars = Positions(bar)
                barAnchor = bar
            }
        } else {
            bars = Positions(project.bars)
            barAnchor = 0
        }
        steps = nil; selected = true; inspecting = false
        if lane?.track != target?.track { dim = target == nil ? .harmony : target?.kind == .lead ? .pitch : .rhythm }
        lane = target; drumGroup = all && target?.isDrum == true
    }
    func chooseCard(_ index: Int) {
        guard !browsing, project.arrangement.indices.contains(index) else { return }
        anchorSelection()
        card = index
        refresh(reschedule: !song)
    }
    func moveCard(from: Int, to: Int) {
        guard project.arrangement.indices.contains(from), project.arrangement.indices.contains(to), from != to else {
            return
        }
        edit("Move section") { p in
            let moved = p.arrangement.remove(at: from)
            p.arrangement.insert(moved, at: to)
        }
    }
    func vary() {
        guard !blocked else { return }
        anchorSelection()
        var p = project
        _ = p.vary(id)
        commit("Create variation", to: p, newCard: p.arrangement.count - 1)
    }
    func explore() {
        guard !browsing, selected, !loading, !showMixer, grooveTrack == nil, keyboard == nil else { return }
        let x = Explorer(project, scope, dim, revision: revision, cache: resolver)
        let occurrence = song ? Int(clock.songTick) / project.ticks * project.ticks : 0
        comparison = Comparison(
            explorer: x, focused: bars.count < project.length, wasPlaying: playing, wasSong: song,
            occurrence: occurrence, resumeTick: clock.tick)
        audibleSlot = 0
        prepareBank()
    }
    func prepareBank() {
        worker?.cancel()
        guard let c = comparison else { return }
        comparison?.preparing = true
        let x = c.explorer, bank = c.number, amount = c.amount
        let prior = (c.fingerprints[amount] ?? [:]).filter { $0.key < bank }.values.reduce(into: Set<UInt64>()) {
            $0.formUnion($1)
        }
        worker = Task { [weak self] in
            let task = Task.detached(priority: .userInitiated) {
                x.generate(bank: bank, amount: amount, excluding: prior)
            }
            let result = await withTaskCancellationHandler(
                operation: { await task.value }, onCancel: { task.cancel() })
            guard !Task.isCancelled, let self, revision == x.revision, comparison?.number == bank,
                comparison?.amount == amount
            else { return }
            let queued = comparison?.queuedSlot
            comparison?.fingerprints[amount, default: [:]][bank] = Set(result.candidates.map(\.fingerprint))
            comparison?.bank = result; comparison?.preparing = false; comparison?.queuedSlot = nil
            if let queued, result[queued] != nil || queued == 0 {
                comparison?.selected = queued
                play(at: playing ? -1 : 0)
            } else if playing {
                play()
            }
        }
    }
    func switchBank(_ delta: Int) {
        guard let c = comparison, c.number + delta >= 0 else { return }
        comparison?.number = c.number + delta
        comparison?.holding = false
        comparison?.queuedSlot = nil
        prepareBank()
    }
    func context(_ enabled: Bool) {
        guard browsing else { return }
        comparison?.focused = enabled
        if enabled { play(at: 0) } else if playing { play() }
    }
    func preview(_ slot: Int) {
        guard let c = comparison else { return }
        if c.preparing { comparison?.queuedSlot = slot; return }
        guard slot == 0 || c.bank[slot] != nil else { return }
        comparison?.selected = slot; comparison?.holding = false
        play(at: playing ? -1 : 0)
    }
    func hold(_ value: Bool) {
        guard let c = comparison, c.holding != value else { return }
        comparison?.holding = value
        if value || playing { play(at: playing ? -1 : 0) }
    }
    func finish(_ accept: Bool, variation: Bool = false) {
        guard let c = comparison else { return }
        let option = c.bank[c.selected]
        if accept && (c.preparing || option == nil) { return }
        worker?.cancel(); comparison = nil; song = c.wasSong
        if accept, let option, option.revision == revision {
            var p = project; p.phrases[id] = option.patch
            if variation { _ = p.vary(id) }
            commit(
                "Choose " + option.title, to: p, newCard: variation ? p.arrangement.count - 1 : nil, reschedule: false
            )
            status("Kept " + option.title)
        }
        if c.wasPlaying {
            play(at: playing ? -1 : Double(c.occurrence) + c.resumeTick, restoring: c.occurrence)
        } else {
            stop()
        }
    }
    func key(_ event: NSEvent) -> Bool {
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if let keyboard { return keyboardEvent(event, key: key, session: keyboard) }
        if event.type == .keyUp {
            if key == "0" && comparison?.holding == true { hold(false); return true }
            return false
        }
        guard acceptsKeys, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        if bounceProgress != nil {
            if key == "\u{1b}" { bounceTask?.cancel() }
            return true
        }
        if event.isARepeat { return [" ", "0", "r", "e", "v", "l", "n", "t"].contains(key) }
        if key == " " { toggle(); return true }
        if key == "n" && !browsing { openKeys(); return true }
        if grooveTrack != nil {
            if key == "\u{1b}" || key == "g" { grooveTrack = nil; return true }
            return false
        }
        if showMixer {
            if key == "g", case .track(let t) = mixer { grooveTrack = t; return true }
            if key == "\u{1b}" || key == "m" { mixer = nil; return true }
            return false
        }
        if browsing {
            switch key {
            case "0": hold(true)
            case "1", "2", "3", "4", "5", "6", "7", "8": preview(Int(key)!)
            case "r", "\u{f703}": switchBank(1)
            case "\u{f702}": switchBank(-1)
            case "\r", "\u{3}": finish(true)
            case "\u{1b}": finish(false)
            default: return false
            }
        } else {
            switch key {
            case "\u{7f}", "\u{f728}":
                guard steps != nil else { return false }
                paintSelection(false)
            case "m": openMixer()
            case "t": toggleTie()
            case "g": grooveTrack = track
            case "e": explore()
            case "v": vary()
            case "l": toggleLock()
            default: return false
            }
        }
        return true
    }
}
extension Workbench {
    func chooseGenerator(_ generator: Generator) {
        guard comparison?.explorer.generator != generator else { return }
        comparison?.explorer.generator = generator
        comparison?.number = 0
        comparison?.selections.removeAll()
        comparison?.fingerprints.removeAll()
        comparison?.holding = false
        comparison?.queuedSlot = nil
        prepareBank()
    }
    func exploreDimension(_ d: EditDimension) {
        guard let c = comparison, d != dim else { return }
        dim = d
        comparison = Comparison(
            explorer: Explorer(project, scope, d, revision: revision, cache: resolver), amount: c.amount,
            focused: c.focused, wasPlaying: c.wasPlaying, wasSong: c.wasSong, occurrence: c.occurrence,
            resumeTick: c.resumeTick)
        prepareBank()
    }
}
