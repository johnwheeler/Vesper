import SwiftUI
import Composition
import StudioHost

@MainActor @Observable final class KeyboardSession {
    let scope: Scope
    let lane: Lane
    let hasHits: Bool
    var note: Int
    var velocity = 96
    var first: Int
    var pressed: Int?
    var typing: String?
    var destination: NoteDestination
    var lastDrum: LaneKind
    var warning: String?
    static let hotkeys = Array("awsedftgyhujkolp;").map(String.init)
    init(_ w: Workbench, lane: Lane, mapping: Bool) {
        self.lane = lane
        let hits = w.bars.flatMap { w.resolved[lane, $0].hits }
        hasHits = !hits.isEmpty
        let drum: LaneKind = lane.isDrum ? lane.kind : .closed
        lastDrum = drum
        let stepHits = hits.first { w.steps?.contains($0.step) == true }
        let pitch =
            lane.isDrum && (mapping || w.steps == nil)
            ? w.project[strip: lane.track].mapping[lane.index]
            : (stepHits ?? hits.first)?.notes.first ?? (lane.kind == .bass ? 36 : 60)
        note = pitch
        first = Self.base(for: pitch)
        velocity = (stepHits ?? hits.first)?.expression.velocity ?? 96
        let steps = w.steps ?? (hits.isEmpty ? Positions(0) : nil)
        scope = Scope(w.id, w.bars, lanes: [lane], steps: steps)
        if lane.isDrum && (mapping || w.steps == nil) {
            destination = .drum(drum)
        } else {
            destination = steps == nil ? .hits : .steps
        }
    }
    static func base(for note: Int) -> Int { (36...71).contains(note) ? 36 : min(96, note / 12 * 12) }
    func set(_ pitch: Int) {
        note = pitch
        if !(first...first + 35).contains(note) { first = Self.base(for: note) }
        warning = nil
    }
    func octave(_ change: Int) {
        first = (first + change * 12).clamped(0...96)
    }
    func chooseDrum(_ kind: LaneKind, project: Project) {
        lastDrum = kind; destination = .drum(kind)
        // When converting a melodic track the auditioned note belongs to the user.
        // When browsing an existing kit recall the lane's current mapping.
        if lane.isDrum { set(project[strip: lane.track].mapping[kind.index]) }
    }
    var drumMode: Bool { if case .drum = destination { true } else { false } }
}

extension Workbench {
    func openKeys(_ target: Lane? = nil, mapping: Bool = false) {
        guard !blocked, let target = target ?? lane, project.tracks.contains(target.track) else { return }
        if track != target.track { select(target, all: false) }
        selected = true
        anchorSelection()
        grooveTrack = nil
        keyboard = KeyboardSession(self, lane: target, mapping: mapping)
        if instruments.isEmpty { scan() }
    }
    func closeKeys() {
        audio.releasePreview(immediately: true)
        keyboard = nil
    }
    func previewKey(_ pitch: Int, hold: Bool = false, typing: String? = nil) {
        guard let k = keyboard, (0...127).contains(pitch), !loading else { return }
        k.set(pitch)
        k.pressed = hold ? pitch : nil
        k.typing = typing
        let t = k.lane.track
        guard audio.online, rack.available(t) else {
            k.warning =
                !audio.online
                ? "Check Audio Settings to hear this track." : "Choose an instrument above to hear the keys."
            return
        }
        let strip = project[strip: t]
        if strip.mute || (!strip.solo && project.rack.contains(where: \.solo)) || strip.gain == 0
            || project.master == 0
        {
            k.warning = "Check mute, solo and volume for this channel and Master."
        }
        audio.preview(pitch, on: t, velocity: k.velocity, hold: hold)
    }
    func releaseKey(_ immediate: Bool = false) {
        keyboard?.pressed = nil
        keyboard?.typing = nil
        audio.releasePreview(immediately: immediate)
    }
    func applyKeys() {
        guard let k = keyboard, !blocked else { return }
        var next = project
        next.expireHolds()
        do {
            let result = try next.assignNote(k.note, in: k.scope, to: k.destination)
            closeKeys()
            commit(k.drumMode ? "Map " + result.kind.rawValue : "Set note", to: next)
            if result.track != k.lane.track { normalizeSelection(result.track) }
            lane = result; drumGroup = false
            bars = k.scope.bars
            steps = k.destination == .steps ? k.scope.steps : nil
            if result.isDrum { dim = .rhythm }
            status("\(result.kind.rawValue)  ·  \(k.note.noteName)  ·  MIDI \(k.note)")
        } catch { k.warning = error.localizedDescription }
    }
    func keyboardEvent(_ event: NSEvent, key: String, session k: KeyboardSession) -> Bool {
        if event.type == .keyUp {
            if k.typing == key { releaseKey(); return true }
            return false
        }
        guard acceptsKeys, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        if key == "\u{f702}" || key == "\u{f703}" {
            previewKey((k.note + (key == "\u{f702}" ? -1 : 1)).clamped(0...127)); return true
        }
        if event.isARepeat { return true }
        switch key {
        case "\u{1b}", "n": closeKeys()
        case "\r", "\u{3}": applyKeys()
        case " ": toggle()
        case "x", "\u{f700}": k.octave(1)
        case "z", "\u{f701}": k.octave(-1)
        default:
            guard let i = KeyboardSession.hotkeys.firstIndex(of: key) else { return false }
            previewKey(k.first + i, hold: true, typing: key)
        }
        return true
    }
}
