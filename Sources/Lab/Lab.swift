import AppKit
import Foundation
import Composition
import StudioAudio
import StudioHost
import AVFoundation

enum Check: Error {
    case failed(String)
}
@main struct Lab {
    @MainActor static func main() async {
        do { try await run() } catch Check.failed(let message) {
            print("Check failed • " + message)
            exit(EXIT_FAILURE)
        } catch {
            print("Could not complete check • " + error.localizedDescription)
            exit(EXIT_FAILURE)
        }
    }
    @MainActor static func run() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        switch args.first {
        case "midi-check":
            try midiCheck(URL(fileURLWithPath: args.dropFirst().first ?? ".build/MIDI"))
        case "soak":
            try await performance(
                Int(args.dropFirst().first ?? "600") ?? 600, deviceName: args.dropFirst(2).first,
                quantum: Int(args.dropFirst(3).first ?? "256") ?? 256)
        case "scan":
            let all = UnitInfo.catalog()
            for item in (args.contains("--effects") ? all.effects : all.instruments)
            where args.contains("--vst3") == item.isVST {
                print(item.id, item.name, item.unclassified ? "(unclassified)" : "")
            }
        case "vst3": try await vst3(editor: args.contains("--editor"), live: args.contains("--live"))
        case "audition":
            try await audition(search: args.dropFirst().first ?? "AUSampler", vst: args.contains("--vst3"))
        case "sidechain": try await sidechain(vst: args.contains("--vst3"))
        case "effects":
            try await effects(thirdParty: args.contains("--third-party"), editor: args.contains("--editor"))
        case "unit":
            try await instrument(
                name: args.dropFirst().first(where: { !$0.hasPrefix("--") }) ?? "TAL U-No-LX",
                editor: args.contains("--editor"), live: args.contains("--live"))
        case "devices":
            for d in Device.outputs() { print(d.id, d.name) }
        default:
            print(
                "Lab scan [--effects] [--vst3] | vst3 [--editor] [--live] | audition [name] [--vst3] | sidechain [--vst3] | effects [--third-party] [--editor] | unit [name] [--editor] [--live] | devices | midi-check [directory] | soak [seconds] [device] [128 or 256]"
            )
        }
    }
    @MainActor static func instrument(name: String, editor: Bool, live: Bool) async throws {
        _ = NSApplication.shared
        guard let selected = UnitInfo.scan().first(where: { $0.name.localizedCaseInsensitiveContains(name) })
        else {
            throw Check.failed("No instrument matched \(name)")
        }
        print("Checking", selected.name, selected.id, ProcessInfo.processInfo.operatingSystemVersionString)
        let audio = Audio()
        let rack = Rack(audio)
        var project = testGrid()
        project.rack[Track.bass.index].sound = selected.sound
        project.rack[Track.bass.index].solo = true
        audio.mix(project)
        try await rack.apply(project, requiring: .instrument(Track.bass.id))
        var noInstrument = project
        noInstrument[strip: .bass].sound = nil
        guard let unit = rack.unit(.bass) else { throw Check.failed("No AU instance") }
        let component = unit.auAudioUnit
        print("Loaded", unit.name, "version", unit.version, "presets", component.factoryPresets?.count ?? 0)
        if let preset = component.factoryPresets?.dropFirst().first { component.currentPreset = preset }
        let presets = component.currentPreset?.name ?? "default"
        let parameter = component.parameterTree?.allParameters.first {
            $0.flags.contains(.flag_IsWritable) && $0.maxValue > $0.minValue
                && !$0.flags.contains(.flag_IsHighResolution)
                && $0.displayName.localizedCaseInsensitiveContains("cutoff")
        }
        if let parameter {
            parameter.value = parameter.minValue + (parameter.maxValue - parameter.minValue) * 0.41
            print("Set", parameter.displayName, parameter.value)
        }
        try await Task.sleep(for: .milliseconds(100))
        let expected = parameter?.value
        try rack.store(in: &project)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".vesper")
        defer { try? FileManager.default.removeItem(at: url) }
        try ProjectFile.save(project, to: url)
        let restored = try ProjectFile.open(url)
        let saved = restored.rack[Track.bass.index].sound!
        guard let state = saved.state, !state.isEmpty else { throw Check.failed("Unit returned no state") }
        print("Preset", presets, "state", state.count, "bytes")
        func play() throws -> Double {
            audio.submit(Prepared(.phrase(project.resolve()), tempo: project.tempo), request: 1, at: 0)
            var peak: Float = 0
            var energy = 0.0
            for i in 0..<750 {
                let (left, right) = audio.render(256)
                if i > 3 {
                    peak = max(peak, audio.meter(Track.bass.index).floatValue)
                    for j in 0..<256 { energy += Double(left[j] * left[j] + right[j] * right[j]) }
                }
            }
            audio.stop(panic: true)
            _ = audio.render(256)
            let rms = sqrt(energy / (746 * 512))
            print(
                "Rendered \(audio.rate) Hz, 256 frames, peak \(peak), RMS \(rms), errors \(audio.status.renderErrors)"
            )
            guard peak > 0.0001, rms > 0.00001, audio.status.renderErrors == 0 else {
                throw Check.failed("No clean AU output")
            }
            return rms
        }
        _ = try play()
        try await rack.apply(noInstrument)
        try await rack.apply(restored, requiring: .instrument(Track.bass.id))
        guard let recalled = rack.unit(.bass)?.auAudioUnit else { throw Check.failed("Recall failed") }
        if let parameter, let expected {
            let actual = recalled.parameterTree?.parameter(withAddress: parameter.address)?.value ?? -100
            print("Recalled", parameter.displayName, actual, "expected", expected)
            guard abs(actual - expected) < 0.0005 else { throw Check.failed("Preset value changed") }
        }
        _ = try play()
        if live {
            VSMeasure(audio.raw, 256)
            try audio.open()
            try rack.reconfigure(restored)
            audio.mix(project)
            print(
                "System output clock, \(Int(audio.rate)) Hz, HAL \(audio.frames) frames, engine slices up to 256, test bus silenced"
            )
            audio.submit(Prepared(.phrase(project.resolve()), tempo: project.tempo), request: 2, at: 0)
            try await Task.sleep(for: .seconds(1))
            guard audio.status.playing, audio.status.sounding == 2 else {
                throw Check.failed("Live clock did not start")
            }
        }
        if editor {
            await rack.openEditor(.bass)
            try await Task.sleep(for: .seconds(1))
            guard rack.editorVisible(.bass) else { throw Check.failed("Missing editor") }
            print("Editor", rack.editorStyle(.bass))
            rack.closeEditor(.bass)
            guard !rack.editorVisible(.bass) else { throw Check.failed("Still open") }
            print("Editor open / close passed")
        }
        if live {
            let start = audio.status
            let diagnostics = VSDiagnosticsRead(audio.raw)
            guard start.renderErrors == 0, diagnostics.peak > 0.00001 else {
                throw Check.failed("Silent live instrument or render error")
            }
            try await rack.apply(noInstrument)
            let stopped = audio.status
            guard stopped.active == 0 && stopped.noteOns == stopped.noteOffs else {
                throw Check.failed("Notes held at replacement")
            }
            try await rack.apply(restored, requiring: .instrument(Track.bass.id))
            audio.submit(Prepared(.phrase(restored.resolve()), tempo: restored.tempo), request: 3, at: start.tick)
            try await Task.sleep(for: .milliseconds(800))
            let recalledLevel = audio.meter(Track.bass.index)
            audio.stop(panic: true)
            try await Task.sleep(for: .milliseconds(100))
            let s = audio.status
            let last = VSDiagnosticsRead(audio.raw)
            print(
                String(
                    format:
                        "Live peak %.4f, recalled bass meter %.4f, %llu starts / %llu stops, %llu errors, %llu gaps, %llu late callbacks",
                    last.peak, recalledLevel, s.noteOns, s.noteOffs, s.renderErrors, s.discontinuities, last.overruns)
            )
            guard s.sounding == 3, s.noteOns == s.noteOffs, s.active == 0, s.renderErrors == 0,
                recalledLevel > 0.00001
            else { throw Check.failed("Live swap failed") }
            audio.close()
        }
        rack.clear()
        print("AU passed")
    }
}
extension Double { var floatValue: Float { Float(self) } }
