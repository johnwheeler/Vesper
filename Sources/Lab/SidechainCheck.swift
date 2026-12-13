import AppKit
import AVFoundation
import Foundation
import Composition
import StudioHost

extension Lab {
    @MainActor static func sidechain(vst: Bool) async throws {
        _ = NSApplication.shared
        guard
            let info = UnitInfo.catalog().effects.first(where: {
                $0.isVST == vst && $0.shortName.contains("Trackspacer")
            })
        else {
            throw Check.failed("Install Trackspacer to run this optional sidechain check.")
        }
        var p = Project(length: 1, tempo: 120, seed: 42)
        p.rack = []
        let target = p.addTrack(.notes, name: "Sustain")
        let source = p.addTrack(.drums, name: "Pulse")
        p[strip: target].sound = testSampler
        p[strip: source].sound = testSampler
        p[strip: source].mute = true
        p[strip: source].gain = 0
        p[strip: source].mapping[0] = 60
        p.phrases["A"]![target.lane, 0].pattern = 1
        p.phrases["A"]![target.lane, 0].sequence = [.absolute([60])]
        p.phrases["A"]![target.lane, 0].controls["gate"] = 100
        p.phrases["A"]![source.lane, 0].pattern = mask([1, 5, 9, 13])
        p.phrases["A"]![source.lane, 0].controls["velocity"] = 125
        let effect = Insert(plugin: info.sound)
        let audio = Audio(), rack = Rack(audio)
        defer { rack.clear() }
        func load(_ q: Project, reload: Bool = false) async throws {
            let issues = try await rack.apply(q, reload: reload)
            guard issues.isEmpty else { throw Check.failed("Loading \(issues)") }
            guard let bus = q.buses.first(where: { q[effects: $0].contains(where: { $0.id == effect.id }) }),
                let index = q[effects: bus].firstIndex(where: { $0.id == effect.id }),
                audio.supportsSidechain(bus, index: index)
            else {
                throw Check.failed("No auxiliary input was detected")
            }
        }
        print("Checking", info.name, info.sound.format)
        func output(_ q: Project) async throws -> Double {
            try await load(q, reload: true)
            for _ in 0..<32 { _ = audio.render(256) }
            audio.submit(Prepared(.phrase(q.resolve()), tempo: q.tempo, loop: false), request: 1, at: 0)
            var energy = 0.0
            for _ in 0..<375 {
                let pair = audio.render(256)
                for x in pair.0 { energy += Double(x * x) }
            }
            audio.stop(panic: true)
            guard audio.status.renderErrors == 0 else { throw Check.failed("Render failed") }
            return sqrt(energy / 96000)
        }
        let base = p
        for bus in [Bus.track(target), .returnA, .returnB, .master] {
            p = base
            if case .auxiliary(let n) = bus { p[strip: target].sends[n] = 1 }
            p[effects: bus] = [effect]
            try await load(p, reload: true)
            p[effects: bus][0].sidechain = source.id
            try await load(p)
            try rack.store(in: &p)
            p = try ProjectFile.decode(ProjectFile.encode(p))
            try await load(p, reload: true)
            var noKey = p
            noKey.phrases["A"]![source.lane].muted = true
            let plain = try await output(noKey)
            let keyed = try await output(p)
            var noSignal = p
            noSignal.phrases["A"]![target.lane].muted = true
            let leakage = try await output(noSignal)
            print(p.name(bus), "RMS • silent key", plain, "• muted trigger", keyed, "• detector leakage", leakage)
            guard plain > 0.001, keyed < 0.97 * plain, leakage < 1e-6 else {
                throw Check.failed("The key did not independently control gain")
            }
            p.moveTrack(source, to: 0)
            let reordered = try await output(p)
            guard abs(keyed - reordered) < 1e-6 else {
                throw Check.failed("Changing track order changed the sidechain")
            }
            p[effects: bus][0].sidechain = nil
            try await load(p)
        }

        func rendered(_ p: Project) async throws -> [Float] {
            let url = FileManager.default.temporaryDirectory.appending(path: "key-\(UUID()).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            let result = try await Bounce.write(p, to: url)
            let file = try AVAudioFile(forReading: url)
            guard result.frames == 96000,
                let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 96000),
                let data = buffer.floatChannelData
            else { throw Check.failed("No sidechain export") }
            try file.read(into: buffer)
            return Array(UnsafeBufferPointer(start: data[0], count: 96000))
        }
        guard let limiter = UnitInfo.scan(effects: true).first(where: { $0.shortName == "AUPeakLimiter" }) else {
            throw Check.failed("This check requires AUPeakLimiter")
        }
        var detector = effect
        detector.sidechain = source.id
        func delay() -> Insert {
            var fx = Insert(plugin: limiter.sound)
            fx.bypass = true
            return fx
        }
        for bus in [Bus.track(target), .returnA, .master] {
            var graph = base
            if bus == .returnA { graph[strip: target].sends[0] = 1 }
            graph[effects: bus] = [detector]
            let dryDelay = try await rendered(graph)
            graph[effects: .track(target)].insert(delay(), at: 0)
            if bus == .master {
                graph[effects: .returnB] = [delay()]
                graph.masterEffects.insert(delay(), at: 0)
            }
            let compensated = try await rendered(graph)
            let power = dryDelay.reduce(0.0) { $0 + Double($1 * $1) }
            let difference = zip(dryDelay, compensated).reduce(0.0) { $0 + pow(Double($1.0 - $1.1), 2) }
            let error = sqrt(difference / power)
            print(graph.name(bus), "• latency compensated WAV relative RMS error", error)
            guard power > 0.001, error < 0.001 else { throw Check.failed("Detector timing differs in WAV") }
        }
        print("Sidechain passed")
    }
}
