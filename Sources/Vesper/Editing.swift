import SwiftUI
import Composition
import StudioHost

extension Workbench {
    var locks: [EditDimension] {
        if scope.isHarmony { return isLocked(.harmony) ? [.harmony, .voicing] : [] }
        return [.rhythm, .pitch, .expression].filter { d in isLocked(d) }
    }
    var lockSummary: String {
        var descriptions = locks.map(\.rawValue)
        if lane != nil {
            let pins = scope.lanes.reduce(0) { count, l in
                count + bars.reduce(0) { $0 + phrase[l, $1].cells.values.filter(\.pinned).count }
            }
            if pins > 0 { descriptions.append("\(pins) pinned") }
        }
        return descriptions.joined(separator: " · ")
    }
    var inheritedSelection: Bool {
        guard let local = project.phrases[id], local.parent != nil else { return false }
        if lane == nil { return bars.allSatisfy { local.harmony[$0] == nil } }
        return scope.lanes.allSatisfy { lane in
            bars.allSatisfy { b in
                if let steps { return steps.allSatisfy { local[lane, b].cells[$0] == nil } }
                return local[lane].bars[b] == nil
            }
        }
    }
    func isLocked(_ d: EditDimension) -> Bool {
        if scope.isHarmony { return bars.allSatisfy { resolved.chords[$0].locked } }
        return scope.lanes.allSatisfy { l in
            bars.allSatisfy { b in
                let clip = resolved.phrase[l, b]
                if clip.locked(d) { return true }
                guard let steps else { return false }
                let relevant = steps.filter { d == .rhythm || resolved[l, b][$0] != nil }
                return !relevant.isEmpty
                    && relevant.allSatisfy { i in
                        let cell = clip.cells[i] ?? Cell()
                        switch d {
                        case .rhythm: return cell.fixed == true
                        case .pitch: return cell.pitchPin == true
                        case .expression:
                            return cell.gatePin == true && cell.velocityPin == true && cell.offsetPin == true
                        default: return false
                        }
                    }
            }
        }
    }
    func toggleLock(_ property: EditDimension? = nil, whole: Bool = false) {
        guard selected else { return }
        let d = property ?? dim
        if !whole && steps != nil && scope.lanes.contains(where: { l in bars.contains { phrase[l, $0].locked(d) } }) {
            status("Clear the step selection to unlock \(d.rawValue.lowercased()) for this bar.")
            return
        }
        let target = whole ? Scope(id, bars, lanes: scope.lanes) : scope
        let enabled =
            whole ? !scope.lanes.allSatisfy { l in bars.allSatisfy { phrase[l, $0].wholeLocked } } : !isLocked(d)
        edit(enabled ? "Lock selection" : "Unlock selection") { p in p.lock(target, d, enabled, whole: whole) }
    }
    func resetSelection() {
        let reference = saved.phrases[id]?.parent == nil ? saved.phrases[id] : nil
        let localChild = project.phrases[id]?.parent != nil
        modify(localChild ? "Reset to parent" : "Reset selection") { local in
            for b in bars {
                if scope.isHarmony {
                    local.harmony[b] =
                        localChild
                        ? nil
                        : (reference?.harmony[b]
                            ?? Harmony(Chord(48 + project.tonic, project.mode == .minor ? .minor : .major)))
                }
                for l in scope.lanes {
                    if let steps {
                        for i in steps { local[l, b].cells[i] = localChild ? nil : reference?[l, b].cells[i] }
                    } else {
                        local[l].bars[b] = localChild ? nil : reference?[l].bars[b]
                    }
                }
            }
        }
    }
    func pattern(_ p: StartPattern) {
        guard let track else { return }
        edit(p.rawValue) { try $0.apply(p, Scope(id, bars, lanes: track.lanes)) }
    }
    func setOn(_ lane: Lane, _ step: Int, _ on: Bool) { paint(lane, steps: step...step, on: on) }
    func paintSelection(_ on: Bool) {
        guard !blocked, steps != nil, !scope.lanes.isEmpty else { return }
        edit(on ? "Fill selected steps" : "Erase selected steps") { try $0.paint(scope, on: on) }
    }
    func paint(_ lane: Lane, steps range: ClosedRange<Int>, on: Bool) {
        edit(on ? "Add steps" : "Erase steps") { p in
            try p.paint(Scope(id, bars, lanes: [lane], steps: Positions(range)), on: on)
        }
        self.lane = lane; steps = Positions(range); stepAnchor = range.lowerBound; drumGroup = false
    }
    func inspect(_ lane: Lane, _ i: Int, extend: Bool = false, toggle: Bool? = nil) {
        let same = self.lane == lane && steps != nil
        if same && (toggle ?? NSEvent.modifierFlags.contains(.command)), let steps {
            let next = steps.toggling(i)
            self.steps = next
            stepAnchor = next.contains(i) ? i : next.lowerBound
        } else if same && extend, let anchor = stepAnchor ?? steps?.lowerBound {
            steps = Positions(min(anchor, i)...max(anchor, i))
        } else {
            steps = Positions(i); stepAnchor = i
        }
        self.lane = lane; drumGroup = false
    }
    func adjust(_ c: Control, _ value: Int, for lane: Lane) {
        let property: EditDimension
        switch c {
        case .velocity, .timing, .gate, .accent: property = .expression
        case .rate, .density: property = .rhythm
        default: property = .pitch
        }
        if bars.contains(where: { resolved.phrase[lane, $0].locked(property) }) {
            status("Unlock \(property.rawValue.lowercased()) to change \(c.rawValue)."); return
        }
        edit("Change " + c.rawValue) { p in
            if c == .rate { try p.apply(value == 2 ? .eighths : .sixteenths, Scope(id, bars, lanes: [lane])) }
            for b in bars {
                let source = resolved.phrase[lane, b]
                var clip = p.phrases[id]![lane, b]
                clip.controls[c.rawValue] = value.clamped(c.range)
                if property == .pitch {
                    clip.sequence = []
                    if source.unlinkedPitches?.isEmpty == false { clip.unlinkedPitches = [:] }
                    for (i, cell) in source.cells where cell.pitchPin != true && cell.pitch != nil {
                        clip.cells[i, default: Cell()].pitch = .automatic
                    }
                }
                if c == .low && source.value(.high, lane) < value { clip.controls["high"] = value }
                if c == .high && source.value(.low, lane) > value { clip.controls["low"] = value }
                if property == .expression {
                    for (i, cell) in source.cells {
                        if c == .velocity && cell.velocityPin != true && cell.velocity != nil {
                            clip.cells[i, default: Cell()].velocity = value
                        }
                        if c == .gate && cell.gatePin != true && cell.gate != nil {
                            clip.cells[i, default: Cell()].gate = value
                        }
                        if c == .timing && cell.offsetPin != true && cell.offset != nil {
                            clip.cells[i, default: Cell()].offset = value
                        }
                    }
                }
                p.phrases[id]![lane, b] = clip
            }
        }
    }
    func setCurve(_ points: [Int]) {
        guard let lane, lane.kind == .lead else { return }
        if bars.contains(where: { phrase[lane, $0].pitchLocked }) {
            status("Unlock pitch to reshape this contour."); return
        }
        modify("Shape lead contour") { local in applyCurve(points, to: &local) }
    }
    private func applyCurve(_ points: [Int], to local: inout Phrase) {
        guard let lane, lane.kind == .lead else { return }
        for b in bars {
            var clip = local[lane, b]
            clip.curve = Curve(points, bars.lowerBound, bars.upperBound); clip.sequence = []
            if phrase[lane, b].unlinkedPitches?.isEmpty == false { clip.unlinkedPitches = [:] }
            for (i, cell) in phrase[lane, b].cells where cell.pitchPin != true && cell.pitch != nil {
                clip.cells[i, default: Cell()].pitch = .automatic
            }
            local[lane, b] = clip
        }
    }
    func adjustEvent(_ control: Control? = nil, value: Int = 0, pitch: Pitch? = nil) {
        guard let lane, let steps else { return }
        edit("Edit event") { p in
            for b in bars {
                for i in steps where resolved[lane, b][i] != nil {
                    try p.editEvent(
                        Address(lane, b, i), in: id, pitch: pitch, velocity: control == .velocity ? value : nil,
                        gate: control == .gate ? value : nil, offset: control == .timing ? value : nil)
                }
            }
        }
    }
    func unpin() {
        guard lane != nil, steps != nil else { return }
        edit("Unpin") { $0.unpin(scope) }
    }
    func fill(_ lane: Lane, _ steps: [Int]) {
        guard bars.allSatisfy({ !phrase[lane, $0].rhythmLocked }) else {
            status("Unlock rhythm to edit the fill."); return
        }
        modify("Last beat fill") { local in
            for b in bars {
                for step in 12...15 where phrase[lane, b].cells[step]?.pinned != true {
                    local[lane, b].cells[step, default: Cell()].on = steps.contains(step + 1)
                }
            }
        }
    }
    func changeKey(_ tonic: Int, _ mode: Mode) { edit("Change key") { $0.setKey(tonic, mode) } }
    func thinningLabel(_ lane: Lane) -> String {
        if phrase[lane].half == true { return "Restore full density" }
        if project.bars.contains(where: { phrase[lane, $0].rhythmLocked }) {
            return "Unlock rhythm in " + id + " and halve " + lane.kind.rawValue.lowercased() + " density"
        }
        return "Halve " + lane.kind.rawValue.lowercased() + " density"
    }
    func transform(_ lane: Lane, half: Bool) {
        modify(half ? "Half density" : "Section mute") { p in
            if half {
                if phrase[lane].half != true {
                    for b in project.bars where phrase[lane, b].rhythmLocked {
                        p[lane, b].rhythmFreeze = -1
                        p[lane, b].releaseHolds()
                    }
                }
                p[lane].half = phrase[lane].half != true
            } else {
                p[lane].muted = phrase[lane].muted != true
            }
        }
    }
}
extension Workbench {
    func liveCurve(_ points: [Int]) {
        guard let lane, lane.kind == .lead else { return }
        guard bars.allSatisfy({ !phrase[lane, $0].pitchLocked }) else { return }
        var p = project
        applyCurve(points, to: &p.phrases[id]!)
        resolved = resolver.resolve(p, id)
        if playing && !song { play() }
    }
    func endCurve(_ points: [Int]) {
        resolved = resolver.resolve(project, id)
        setCurve(points)
    }
}
