import AppKit
@preconcurrency import AVFoundation
@preconcurrency import CoreAudioKit
import Composition
import StudioAudio

package struct UnitInfo: Identifiable, Hashable, Sendable {
    package var kind: UInt32
    package var code: UInt32
    package var maker: UInt32
    package var name: String
    var vst: VSTModule?
    package var isVST: Bool { vst != nil }
    package var unclassified: Bool = false
    package var id: String { vst?.id ?? String(format: "%08X:%08X:%08X", kind, code, maker) }
    package var sound: Sound { Sound(id: id, name: name) }
    package var shortName: String {
        (name.components(separatedBy: ": ").last ?? name)
    }
    package static func scan(effects: Bool = false) -> [UnitInfo] {
        let kinds = effects ? [kAudioUnitType_Effect, kAudioUnitType_MusicEffect] : [kAudioUnitType_MusicDevice]
        return kinds.flatMap { scan(kind: $0) }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    package static func catalog() -> (instruments: [UnitInfo], effects: [UnitInfo]) {
        let instruments = scan(), effects = scan(effects: true)
        let plugins = VSTModule.installed()
        return catalog(instruments: instruments, effects: effects, plugins: plugins)
    }
    static func catalog(instruments base: [UnitInfo], effects inserts: [UnitInfo], plugins: [VSTModule]) -> (
        instruments: [UnitInfo], effects: [UnitInfo]
    ) {
        var instruments = base, effects = inserts
        // Match an untagged bundle with a uniquely categorized Audio Unit of
        // exactly the same name. Never load a binary to populate the browser.
        func normalized(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }
        let voices = Set(base.map { normalized($0.shortName) })
        let fx = Set(inserts.map { normalized($0.shortName) })
        for module in plugins {
            var item = UnitInfo(kind: 0, code: 0, maker: 0, name: module.name, vst: module)
            let key = normalized(item.shortName)
            let voice = voices.contains(key), effect = fx.contains(key)
            let category: Bool? = module.effect ?? (voice != effect ? effect : nil)
            item.unclassified = category == nil
            if category != true { instruments.append(item) }
            if category != false { effects.append(item) }
        }
        return (instruments, effects)
    }
    private static func scan(kind: UInt32) -> [UnitInfo] {
        var filter = AudioComponentDescription(
            componentType: kind, componentSubType: 0,
            componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0)
        var component: AudioComponent?
        var results: [UnitInfo] = []
        var ids = Set<String>()
        while let candidate = AudioComponentFindNext(component, &filter) {
            component = candidate
            var desc = AudioComponentDescription()
            var cfName: Unmanaged<CFString>?
            guard AudioComponentGetDescription(candidate, &desc) == noErr,
                AudioComponentCopyName(candidate, &cfName) == noErr, let cfName
            else { continue }
            let item = UnitInfo(
                kind: kind, code: desc.componentSubType, maker: desc.componentManufacturer,
                name: cfName.takeRetainedValue() as String)
            if ids.insert(item.id).inserted { results.append(item) }
        }
        return results
    }
    static func descriptor(_ id: String, effect: Bool) -> AudioComponentDescription? {
        let fields = id.split(separator: ":")
        guard fields.count == 3, let kind = UInt32(fields[0], radix: 16),
            effect
                ? [kAudioUnitType_Effect, kAudioUnitType_MusicEffect].contains(kind)
                : kind == kAudioUnitType_MusicDevice,
            let type = UInt32(fields[1], radix: 16),
            let maker = UInt32(fields[2], radix: 16)
        else { return nil }
        return AudioComponentDescription(
            componentType: kind, componentSubType: type,
            componentManufacturer: maker, componentFlags: 0, componentFlagsMask: 0)
    }
}
package enum UnitFailure: LocalizedError {
    case missing(String), state(String)
    package var errorDescription: String? {
        switch self {
        case .missing(let name): "Missing plug-in • \(name)"
        case .state(let name): "Couldn’t read the saved settings for \(name)."
        }
    }
}
@MainActor package final class Rack {
    private let audio: Audio
    private var units: [Slot: Hosted] = [:]
    private var windows: [Slot: NSWindowController] = [:]
    private var observers: [Slot: AUParameterObserverToken] = [:]
    private var request = UUID()
    package var parameterChanged: (@MainActor () -> Void)?
    package init(_ audio: Audio) { self.audio = audio }
    package func available(_ track: Track) -> Bool { units[.instrument(track.id)] != nil }
    package func vst(_ slot: Slot) -> VSTInstance? { units[slot]?.vst }
    package func pollControllers() {
        for unit in units.values {
            if let plugin = unit.vst, VSPluginPoll(plugin.raw) { parameterChanged?() }
        }
    }
    package func unit(_ track: Track) -> AVAudioUnit? { units[.instrument(track.id)]?.unit }
    package func effect(_ id: UUID) -> AVAudioUnit? { units[.effect(id)]?.unit }
    private func state(_ slot: Slot) throws -> Data? {
        if let vst = units[slot]?.vst { return try vst.save() }
        guard let unit = units[slot]?.unit else { return nil }
        guard let state = unit.auAudioUnit.fullStateForDocument ?? unit.auAudioUnit.fullState else {
            throw UnitFailure.state(unit.name)
        }
        return try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
    }
    package func store(in p: inout Project) throws {
        for i in p.rack.indices {
            let key = Slot.instrument(p.rack[i].id)
            if let item = units[key], item.id == p.rack[i].sound?.id {
                p.rack[i].sound?.state = try state(key)
            }
        }
        for bus in p.buses {
            var chain = p[effects: bus]
            for index in chain.indices {
                let key = Slot.effect(chain[index].id)
                if let item = units[key], item.id == chain[index].plugin.id {
                    chain[index].plugin.state = try state(key)
                }
            }
            p[effects: bus] = chain
        }
    }
    private func makeUnit(_ sound: Sound, effect: Bool) async throws -> Hosted {
        guard var desc = UnitInfo.descriptor(sound.id, effect: effect), AudioComponentFindNext(nil, &desc) != nil
        else { throw UnitFailure.missing(sound.name) }
        let unit = try await AVAudioUnit.instantiate(with: desc, options: [.loadInProcess])
        if let data = sound.state {
            guard let state = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { throw UnitFailure.state(sound.name) }
            unit.auAudioUnit.fullStateForDocument = state
        }
        return Hosted(id: sound.id, unit: unit)
    }
    /// Instantiate while the previous graph continues to play. Only the final connection suspends
    /// the output. Loading a project can recover missing plug-ins without discarding their states.
    @discardableResult
    package func apply(_ p: Project, reload: Bool = false, requiring key: Slot? = nil, rollback: Project? = nil)
        async throws -> [Slot: String]
    {
        let token = UUID()
        request = token
        let wanted = p.plugins
        var next: [Slot: Hosted] = [:]
        var failures: [Slot: String] = [:]
        var modules: [VSTModule]?
        for (slot, sound) in wanted {
            if !reload, let current = units[slot], current.id == sound.id {
                next[slot] = current
                continue
            }
            do {
                if sound.isVST {
                    if modules == nil {
                        modules = await Task.detached(priority: .userInitiated) { VSTModule.installed() }.value
                        guard request == token && !Task.isCancelled else { throw CancellationError() }
                    }
                    guard let module = modules?.first(where: { $0.id == sound.id }) else {
                        throw UnitFailure.missing(sound.name)
                    }
                    next[slot] = Hosted(
                        id: sound.id, vst: try VSTInstance(module, sound: sound, effect: slot.isEffect))
                } else {
                    next[slot] = try await makeUnit(sound, effect: slot.isEffect)
                }
            } catch {
                if slot == key { throw error }
                failures[slot] = error.localizedDescription
            }
            guard request == token && !Task.isCancelled else { throw CancellationError() }
        }
        let errors = audio.configure(p, using: next)
        for (slot, code) in errors {
            let reason = AudioError(
                operation: "\(wanted[slot]?.name ?? "Plug-in") couldn’t connect in stereo", status: code)
            if key == slot, let rollback {
                audio.configure(rollback, using: units)
                throw reason
            }
            failures[slot] = reason.localizedDescription
            next[slot] = nil
        }
        for (slot, item) in units where item !== next[slot] { removeObserver(slot) }
        for (slot, item) in next where item !== units[slot] {
            if let tree = item.unit?.auAudioUnit.parameterTree {
                observers[slot] = tree.token(byAddingParameterObserver: { @Sendable [weak self] _, _ in
                    Task { @MainActor in self?.parameterChanged?() }
                })
            }
        }
        units = next
        return failures
    }
    package func reconfigure(_ p: Project) throws {
        let errors = audio.configure(p, using: units, force: true)
        if let (slot, code) = errors.first {
            throw AudioError(operation: "Couldn’t update \(units[slot]?.name ?? "Plug-in")", status: code)
        }
    }
    private func removeObserver(_ slot: Slot) {
        closeEditor(slot: slot)
        if let token = observers.removeValue(forKey: slot) {
            units[slot]?.unit?.auAudioUnit.parameterTree?.removeParameterObserver(token)
        }
    }
    package func openEditor(_ track: Track, title: String? = nil) async {
        await openEditor(slot: .instrument(track.id), title: title ?? track.role.rawValue)
    }
    package func openEditor(slot: Slot, title: String) async {
        guard let item = units[slot] else { return }
        if let controller = windows[slot] {
            controller.showWindow(nil); controller.window?.makeKeyAndOrderFront(nil); return
        }
        let viewController: NSViewController
        if let vst = item.vst {
            viewController = vst.editor()
        } else if let unit = item.unit {
            let native = await unit.auAudioUnit.requestViewController()
            guard item === units[slot], windows[slot] == nil else { return }
            if let native {
                viewController = native
            } else {
                let generic = NSViewController()
                generic.view = AUGenericView(audioUnit: unit.audioUnit)
                viewController = generic
            }
        } else {
            return
        }
        let window = NSWindow(contentViewController: viewController)
        window.title = "\(item.name) • \(item.vst == nil ? "AU" : "VST3") • \(title)"
        if item.vst != nil { window.styleMask.remove(.resizable) }
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.center()
        let holder = NSWindowController(window: window)
        windows[slot] = holder
        holder.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }
    package func editorVisible(_ track: Track) -> Bool { editorVisible(slot: .instrument(track.id)) }
    package func editorVisible(slot: Slot) -> Bool { windows[slot]?.window?.isVisible == true }
    package func editorStyle(_ track: Track) -> String {
        guard let view = windows[.instrument(track.id)]?.window?.contentViewController?.view else { return "Closed" }
        return view is AUGenericView ? "Generic parameter controls" : "Instrument-supplied interface"
    }
    package func closeEditor(_ track: Track) { closeEditor(slot: .instrument(track.id)) }
    package func closeEditor(slot: Slot) {
        if let vst = units[slot]?.vst { VSPluginHide(vst.raw) }
        windows.removeValue(forKey: slot)?.close()
    }
    package func closeEditors() {
        for key in Array(windows.keys) { closeEditor(slot: key) }
    }
    package func clear() {
        request = UUID()
        for slot in units.keys { removeObserver(slot) }
        audio.configure(Project(), using: [:], force: true)
        units.removeAll()
    }
}
