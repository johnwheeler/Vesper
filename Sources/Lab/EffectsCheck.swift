import Foundation
import AppKit
import Composition
import StudioHost
import StudioAudio
import AVFoundation

extension Lab {
    @MainActor static func effects(thirdParty: Bool, editor: Bool) async throws {
        _ = NSApplication.shared
        let units = UnitInfo.scan(effects: true)
        func effect(_ name: String) throws -> Insert {
            guard let item = units.first(where: { $0.shortName == name }) else {
                throw Check.failed("Missing \(name)")
            }
            return Insert(plugin: item.sound)
        }
        let audio = Audio()
        let rack = Rack(audio)
        defer { rack.clear() }
        var p = testGrid()
        let lead = p.duplicateTrack(.lead)
        p[strip: lead].solo = true
        p[strip: lead].sound = testSampler
        if thirdParty {
            guard let tal = UnitInfo.scan().first(where: { $0.name.contains("TAL U-No-LX") })
            else { throw Check.failed("Missing TAL instrument") }
            p[strip: lead].sound = tal.sound
        }
        let hi = try effect("AUHipass")
        let first = try effect(thirdParty ? "TAL-Chorus-LX" : "AULowpass")
        p[strip: lead].effects = [first, hi]
        p.masterEffects = [try effect("AUPeakLimiter")]
        p.returns[0].effects = [try effect(thirdParty ? "ValhallaSupermassive" : "AUReverb2")]
        let issues = try await rack.apply(p)
        guard issues.isEmpty, let hp = rack.effect(hi.id) else { throw Check.failed("Loading failed \(issues)") }
        print(
            "Track", lead.id, p[strip: lead].instrument, "→", first.name, "→", hi.name, "• return",
            p.returns[0].effects[0].name, "• master", p.masterEffects[0].name)
        var cutoff = AudioUnitParameterValue(7000)
        guard AudioUnitSetParameter(hp.audioUnit, 0, kAudioUnitScope_Global, 0, cutoff, 0) == noErr
        else { throw Check.failed("Could not set highpass frequency") }
        var serial: UInt64 = 0
        @MainActor func energy() throws -> Double {
            serial += 1
            audio.mix(p)
            audio.submit(Prepared(.phrase(p.resolve()), tempo: p.tempo), request: serial, at: 0)
            var sum = 0.0
            for block in 0..<400 {
                let (l, r) = audio.render(256)
                guard l.allSatisfy(\.isFinite), r.allSatisfy(\.isFinite) else {
                    throw Check.failed("Nonfinite render")
                }
                if block > 10 { for i in l.indices { sum += Double(l[i] * l[i] + r[i] * r[i]) } }
            }
            audio.stop(panic: true)
            _ = audio.render(256)
            let state = audio.status
            guard state.renderErrors == 0, state.active == 0 else {
                throw Check.failed("Audio Unit chain render error \(audio.status.renderErrors)")
            }
            return sum
        }
        print("Aligned plug-in delay", audio.latencyFrames, "frames")
        let generation = audio.generation
        p[strip: lead].effects[1].bypass = true
        let dry = try energy()
        p[strip: lead].effects[1].bypass = false
        let wet = try energy()
        p[strip: lead].effects[1].mix = 0.45
        let partial = try energy()
        print("Energy bypass", dry, "wet", wet, "45% mix", partial)
        guard dry > 0.001 && wet < partial && partial < dry, generation == audio.generation
        else { throw Check.failed("Bypass or wet/dry control did not affect the signal") }
        p[strip: lead].sends[0] = 0.76
        _ = try energy()
        let sendPeak = audio.meter(Bus.returnA.slot)
        guard sendPeak > 0.000001 else { throw Check.failed("Silent effects return") }
        p[strip: lead].effects.reverse()
        let reorder = try await rack.apply(p)
        guard reorder.isEmpty, hp === rack.effect(hi.id) else { throw Check.failed("Lost plug-in when reordering") }
        _ = try energy()
        try rack.store(in: &p)
        let bytes = try ProjectFile.encode(p)
        let saved = try ProjectFile.decode(bytes)
        guard saved == p, saved.plugins.values.allSatisfy({ $0.state?.isEmpty == false }) else {
            throw Check.failed("Missing settings in saved project")
        }
        rack.clear()
        let missing = try await rack.apply(saved)
        guard missing.isEmpty, let restored = rack.effect(hi.id),
            AudioUnitGetParameter(restored.audioUnit, 0, kAudioUnitScope_Global, 0, &cutoff) == noErr,
            abs(cutoff - 7000) < 0.1
        else { throw Check.failed("State recall changed highpass cutoff \(cutoff), \(missing)") }
        if editor {
            let slot = Slot.effect(thirdParty ? first.id : hi.id)
            await rack.openEditor(slot: slot, title: "FX test")
            try await Task.sleep(for: .milliseconds(600))
            guard rack.editorVisible(slot: slot) else { throw Check.failed("No FX editor") }
            rack.closeEditor(slot: slot)
            print("Editor open / close passed")
        }
        let recalled = try energy()
        guard recalled > 0.0001 else { throw Check.failed("No output after recall") }
        print(
            "Shared return peak", sendPeak, "• recall", cutoff, "Hz •", saved.plugins.count, "AU states •",
            audio.status.renderErrors, "render errors")
        let path = FileManager.default.temporaryDirectory.appending(path: "Vesper-AUs-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: path) }
        let report = try await Bounce.write(saved, to: path, phrase: "A", tail: 2)
        let bounce = try AVAudioFile(forReading: path)
        guard bounce.length == report.frames, report.peak > 0.001 && report.peak <= 1,
            bounce.fileFormat.streamDescription.pointee.mBitsPerChannel == 24
        else {
            throw Check.failed("Effect chain did not export correctly")
        }
        print("Offline WAV", report.frames, "frames •", report.rate, "Hz • peak", report.peak)
        if !thirdParty, let testLimiter = p.masterEffects.first?.plugin { try await checkLatency(testLimiter) }
        print("Effect chain passed")
    }
}
extension Lab {
    /// Keep two tracks, the two sends and the output in phase across different
    /// numbers of lookahead processors. Compare the *written* stereo files.
    @MainActor static func checkLatency(_ limiter: Sound) async throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "Alignment-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: path) }
        @MainActor func samples(_ p: Project) async throws -> [[Float]] {
            let report = try await Bounce.write(p, to: path, phrase: "A")
            let file = try AVAudioFile(forReading: path)
            guard file.length == 96000, report.peak > 0.001,
                let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 96000),
                let channels = buffer.floatChannelData
            else { throw Check.failed("Missing alignment audio") }
            try file.read(into: buffer)
            return (0..<2).map { Array(UnsafeBufferPointer(start: channels[$0], count: Int(buffer.frameLength))) }
        }
        var p = Project(length: 1, tempo: 120, seed: 1)
        p.rack = []
        let left = p.addTrack(.notes)
        p[strip: left].sound = testSampler
        p.phrases["A"]![left.lane, 0].pattern = mask([1, 3, 7, 10, 16])
        p[strip: left].gain = 0.25
        p[strip: left].sends = [0.25, 0.1]
        let right = p.duplicateTrack(left)
        p[strip: left].pan = -1
        p[strip: right].pan = 1
        func testInsert(_ bypass: Bool) -> Insert {
            var fx = Insert(plugin: limiter)
            fx.bypass = bypass
            fx.mix = 0.45
            return fx
        }
        // Keep the send path live in both mixes. An unpopulated return contributes silence.
        p.returns[0].effects = [testInsert(true)]
        let reference = try await samples(p)
        for bypass in [true, false] {
            p[strip: left].effects = [testInsert(bypass)]
            p.returns[0].effects = [testInsert(bypass), testInsert(bypass)]
            p.masterEffects = [testInsert(bypass)]
            let aligned = try await samples(p)
            var error = 0.0
            var power = 0.0
            for ch in 0...1 {
                for frame in 0..<96000 {
                    let sample = Double(reference[ch][frame])
                    let delta = Double(aligned[ch][frame]) - sample
                    error += delta * delta
                    power += sample * sample
                }
            }
            let ratio = sqrt(error / power)
            print(
                "Track + dual return inserts + master", bypass ? "bypassed" : "45% wet", "• relative RMS difference",
                ratio)
            guard ratio < (bypass ? 0.0001 : 0.01) else { throw Check.failed("Unaligned processing paths") }
        }
    }
}
