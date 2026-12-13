import Foundation
@preconcurrency import AVFoundation
import AudioToolbox
import CoreAudio
import Composition
import StudioAudio

package struct AudioError: LocalizedError {
    package var operation: String
    package var status: OSStatus
    package var errorDescription: String? { "\(operation) (Core Audio \(status))." }
}
package struct Device: Identifiable, Hashable, Sendable {
    package let id: UInt32
    package let name: String
    package static func outputs() -> [Device] {
        var query = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        var devices = [Device(id: 0, name: "System output")]
        guard AudioObjectGetPropertyDataSize(sys, &query, 0, nil, &size) == 0 else { return devices }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
        guard AudioObjectGetPropertyData(sys, &query, 0, nil, &size, &ids) == 0 else { return devices }
        for id in ids {
            query = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
            guard AudioObjectGetPropertyDataSize(id, &query, 0, nil, &size) == 0, size > 0 else { continue }
            query = AudioObjectPropertyAddress(
                mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
            var name: Unmanaged<CFString>?
            size = UInt32(MemoryLayout.size(ofValue: name))
            if AudioObjectGetPropertyData(id, &query, 0, nil, &size, &name) == 0, let name {
                devices.append(Device(id: id, name: name.takeRetainedValue() as String))
            }
        }
        return devices
    }
}
package final class Prepared: @unchecked Sendable {
    // Single ownership moves from the preparing worker to the main actor, then to the audio mailbox.
    fileprivate var raw: OpaquePointer?
    package init(_ timeline: Timeline, tempo: Int, loop: Bool = true) {
        let events = timeline.events.map { event in
            VSNote(
                tick: Int64(event.tick), duration: Int64(event.duration), lane: Int32(event.address.lane.index),
                track: Int32(event.track.index), note: Int32(event.note), velocity: Int32(event.velocity))
        }
        raw = events.withUnsafeBufferPointer {
            VSPrepare(
                $0.baseAddress, Int32($0.count), Int64(timeline.length), Double(tempo), loop,
                Int64(timeline.origin), Int64(timeline.phraseTicks), Int64(timeline.sectionOffset))
        }
    }
    deinit { if let raw { VSFreePlan(raw) } }
}

package enum Slot: Hashable, Sendable {
    case instrument(Int)
    case effect(UUID)
    var isEffect: Bool { if case .effect = self { return true }; return false }
}
final class Hosted {
    let id: String
    let unit: AVAudioUnit?
    let vst: VSTInstance?
    var name: String { unit?.name ?? vst?.name ?? "Plug-in" }
    init(id: String, unit: AVAudioUnit) { self.id = id; self.unit = unit; self.vst = nil }
    init(id: String, vst: VSTInstance) { self.id = id; self.unit = nil; self.vst = vst }
}

extension Project {
    package var plugins: [Slot: Sound] {
        var requests: [Slot: Sound] = [:]
        for strip in rack { requests[.instrument(strip.id)] = strip.sound }
        for bus in buses {
            for fx in self[effects: bus] { requests[.effect(fx.id)] = fx.plugin }
        }
        return requests
    }
}
private struct Routing: Equatable {
    struct Channel: Equatable {
        let slot: Int
        let device: ObjectIdentifier?
    }
    struct Effect: Equatable {
        let id: UUID
        let source: Int?
        let device: ObjectIdentifier?
    }
    var channels: [Channel] = []
    var effects: [Int: [Effect]] = [:]
    init(_ p: Project, _ units: [Slot: Hosted]) {
        for item in p.rack {
            let device = units[.instrument(item.id)].map { ObjectIdentifier($0) }
            channels.append(Channel(slot: item.id, device: device))
        }
        channels.sort { $0.slot < $1.slot }
        for bus in p.buses {
            effects[bus.slot] = p[effects: bus].map { effect in
                let device = units[.effect(effect.id)].map { ObjectIdentifier($0) }
                return Effect(id: effect.id, source: effect.sidechain, device: device)
            }
        }
    }
}

package final class Audio {
    package let raw: OpaquePointer
    private var retainedUnits: [Slot: Hosted] = [:]
    private var routing: Routing?
    package private(set) var generation = 0
    package private(set) var latencyFrames = 0
    package private(set) var configurationError: AudioError?
    package private(set) var device: UInt32 = 0
    package private(set) var online = false
    package var status: VSStatus { VSReadStatus(raw) }
    package var rate: Double { VSRate(raw) }
    package var frames: Int { Int(VSFrames(raw)) }
    package init(rate: Double = 48000) { raw = VSCreate(rate)!; mix(Project()) }
    deinit { VSDestroy(raw) }
    package func open(device: UInt32 = 0, frames: Int = 0) throws {
        online = false
        let result = VSOpen(raw, device, Int32(frames))
        guard result == noErr else {
            VSClose(raw); throw AudioError(operation: "Couldn’t open this output", status: result)
        }
        self.device = device
        routing = nil
        try start()
        online = true
    }
    package func close() { VSClose(raw); online = false }
    package func suspend() { VSStopOutput(raw) }
    package func start() throws {
        let code = VSStartOutput(raw)
        guard code == noErr else { throw AudioError(operation: "Couldn’t start playback", status: code) }
    }
    package func preview(_ note: Int, on track: Track, velocity: Int = 96, hold: Bool = false) {
        guard (0...127).contains(note), (1...127).contains(velocity) else { return }
        VSPreviewNote(raw, Int32(track.id), Int32(note), Int32(velocity), hold)
    }
    package func releasePreview(immediately: Bool = false) {
        VSReleasePreview(raw, immediately)
    }
    package func stop(panic: Bool = false) {
        guard panic && !retainedUnits.isEmpty else { VSStop(raw, panic); return }
        // All Notes Off doesn't clear a third-party delay line. Reset hosted units
        // outside the render callback for Panic. A normal stop lets tails ring out.
        suspend()
        if online {
            do { try start() } catch {
                online = false
                configurationError = error as? AudioError
            }
        }
    }
    package func collect() { VSCollect(raw) }
    /// A topology change owns a brief suspension. Faders, sends, bypass, pan and wet/dry
    /// changes use atomics, without rebuilding the render graph or retriggering notes.
    @discardableResult
    func configure(_ p: Project, using units: [Slot: Hosted], force: Bool = false) -> [Slot: OSStatus] {
        let requested = p.plugins
        var live = units.filter { requested[$0.key]?.id == $0.value.id }
        let next = Routing(p, live)
        var failures: [Slot: OSStatus] = [:]
        if force || routing != next {
            suspend()
            generation += 1
            configurationError = nil
            let channels = next.channels.map { Int32($0.slot) }
            channels.withUnsafeBufferPointer { VSSetTracks(raw, $0.baseAddress, Int32($0.count)) }
            let refreshAll = force || routing == nil
            // A disconnected plug-in stays strongly retained until its last callback has ended.
            for channel in next.channels {
                let key = Slot.instrument(channel.slot)
                let item = live[key]
                if refreshAll || item !== retainedUnits[key] {
                    let error = VSConnectUnit(raw, Int32(channel.slot), item?.unit?.audioUnit, item?.vst?.raw)
                    if error != 0 { failures[key] = error; live[key] = nil }
                }
            }
            let changed = next.effects.keys.filter { refreshAll || next.effects[$0] != routing?.effects[$0] }
            for bus in changed { VSClearEffects(raw, Int32(bus)) }
            for bus in changed {
                for effect in next.effects[bus] ?? [] {
                    let key = Slot.effect(effect.id)
                    let error = VSAppendEffect(
                        raw, Int32(bus), live[key]?.unit?.audioUnit, live[key]?.vst?.raw, Int32(effect.source ?? -1))
                    if error != 0 { failures[key] = error; live[key] = nil }
                }
            }
            latencyFrames = Int(VSPrepareAlignment(raw))
            retainedUnits = live
            routing = failures.isEmpty ? next : Routing(p, live)
            setLevels(p)
            if online {
                do { try start() } catch {
                    online = false
                    configurationError = error as? AudioError
                }
            }
        } else {
            setLevels(p)
        }
        return failures
    }
    package func mix(_ p: Project) { configure(p, using: retainedUnits) }
    private func setLevels(_ p: Project) {
        let solo = p.rack.contains { $0.solo }
        for s in p.rack {
            let level = s.mute || (solo && !s.solo) ? 0 : s.gain
            VSSetMix(raw, Int32(s.id), Float(level), Float(s.pan), Float(s.sends[0]), Float(s.sends[1]))
        }
        for (index, aux) in p.returns.enumerated() {
            VSSetMix(raw, Int32(Bus.auxiliary(index).slot), aux.mute ? 0 : Float(aux.gain), 0, 0, 0)
        }
        VSSetMix(raw, -1, Float(p.master), 0, 0, 0)
        for bus in p.buses {
            for (index, effect) in p[effects: bus].enumerated() {
                VSSetEffect(raw, Int32(bus.slot), Int32(index), effect.bypass, Float(effect.mix))
            }
        }
    }
    package func takeMasterOver() -> Bool { VSTakeMasterOver(raw) }
    package func supportsSidechain(_ bus: Bus, index: Int) -> Bool {
        VSCanSidechain(raw, Int32(bus.slot), Int32(index))
    }
    package func meter(_ track: Int) -> Double { Double(VSReadMeter(raw, Int32(track))) }
    package func submit(
        _ prepared: Prepared, request: UInt64, at tick: Double = -1, play: Bool = true, quantize: Bool = true
    ) {
        guard let ptr = prepared.raw else { return }
        // Some plug-ins change lookahead after a preset or oversampling change.
        // Only reallocate while stopped. Never interrupt an in-flight preview.
        if !retainedUnits.isEmpty, !status.playing, VSLatencyChanged(raw) {
            suspend()
            latencyFrames = Int(VSPrepareAlignment(raw))
            if online {
                do { try start() } catch {
                    online = false
                    configurationError = error as? AudioError
                    return
                }
            }
        }
        prepared.raw = nil
        VSSubmit(raw, ptr, request, tick, play, quantize)
    }
    package func render(_ count: Int) -> ([Float], [Float]) {
        precondition(!online && (1...4096).contains(count))
        var l = [Float](repeating: 0, count: count), r = l
        VSProcess(raw, &l, &r, UInt32(count))
        return (l, r)
    }
}
#if DEBUG
    extension Audio {
        package func useDiagnosticSink() { precondition(!online); VSMeasure(raw, 256) }
    }
#endif
