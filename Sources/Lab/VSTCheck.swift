import Foundation
import AppKit
import Composition
import StudioAudio
import StudioHost

extension Lab {
    @MainActor static func vst3(editor: Bool, live: Bool) async throws {
        _ = NSApplication.shared
        let list = UnitInfo.catalog()
        let vsts = list.instruments.filter(\.isVST), fx = list.effects.filter(\.isVST)
        let unique = Set((fx + vsts).map(\.id))
        print(unique.count, "VST3 entries •", fx.filter(\.unclassified).count, "bundles without category")
        guard let tal = vsts.first(where: { $0.name.contains("TAL U-No-LX") }),
            let chorus = fx.first(where: { $0.name.contains("TAL-Chorus-LX") }),
            let reverb = fx.first(where: { $0.name.contains("ValhallaSupermassive") }),
            let high = list.effects.first(where: { !$0.isVST && $0.shortName == "AUHipass" }),
            let au = list.instruments.first(where: { !$0.isVST && $0.name.contains("TAL U-No-LX") })
        else { throw Check.failed("Expected TAL, Apple and Valhalla plug-ins") }
        var project = testGrid()
        let t = project.duplicateTrack(.lead)
        project[strip: t].sound = tal.sound
        project[strip: t].solo = true
        project[strip: t].sends = [0.25, 0.1]
        let c = Insert(plugin: chorus.sound)
        project[strip: t].effects = [c, Insert(plugin: high.sound)]
        project.returns[0].effects = [Insert(plugin: reverb.sound)]
        let audio = Audio()
        let rack = Rack(audio)
        defer { rack.clear(); audio.close() }
        let issues = try await rack.apply(project)
        let key = Slot.instrument(t.id)
        guard issues.isEmpty, let synth = rack.vst(key), rack.vst(.effect(c.id)) != nil else {
            throw Check.failed("VST3 graph unavailable \(issues)")
        }
        print(tal.name, "VST3 →", chorus.name, "VST3 →", high.name, "AU +", reverb.name, "VST3 return")
        let params = synth.parameters
        guard let cutoff = params.first(where: { $0.name.localizedCaseInsensitiveContains("cutoff") }) else {
            throw Check.failed("Missing cutoff amongst \(params.prefix(10))")
        }
        print("Editable parameters", params.count, "•", cutoff.name, "=", cutoff.value)
        var request: UInt64 = 0
        @MainActor func performance() throws -> Double {
            request += 1
            audio.mix(project)
            audio.submit(Prepared(.phrase(project.resolve()), tempo: project.tempo), request: request, at: 0)
            var sum = 0.0
            for _ in 0..<240 {
                let (l, r) = audio.render(256)
                sum += zip(l, r).reduce(0.0) { $0 + Double($1.0 * $1.0 + $1.1 * $1.1) }
            }
            audio.stop(panic: true)
            _ = audio.render(128)
            guard audio.status.active == 0, audio.status.renderErrors == 0, sum.isFinite else {
                throw Check.failed("VST3 render errors \(audio.status.renderErrors)")
            }
            return sum
        }
        let initial = try performance()
        let value = cutoff.value < 0.5 ? 0.85 : 0.41
        var edited = false
        rack.parameterChanged = { edited = true }
        guard synth.setParameter(cutoff.id, value: value) else { throw Check.failed("Cutoff rejected") }
        rack.pollControllers()
        guard edited else { throw Check.failed("VST3 edit didn't mark document") }
        let changed = try performance()
        print("Energy before", initial, "after", changed)
        guard initial > 0.001, changed > 0.001, abs(initial - changed) > 0.001 else {
            throw Check.failed("Parameter not rendered")
        }
        guard let vstEffect = rack.vst(.effect(c.id)),
            let volume = vstEffect.parameters.first(where: { $0.name == "Volume" }),
            vstEffect.setParameter(volume.id, value: 0.2)
        else { throw Check.failed("Chorus parameter not available") }
        let quieter = try performance()
        print("TAL chorus effect energy at volume 0.2", quieter)
        guard quieter > 0, quieter < changed * 0.6 else { throw Check.failed("Chorus parameter was not rendered") }
        try rack.store(in: &project)
        let saved = try ProjectFile.decode(ProjectFile.encode(project))
        let settings = saved.plugins.values.compactMap(\.state)
        guard settings.count == 4 && settings.allSatisfy({ !$0.isEmpty }) else {
            throw Check.failed("Settings were not saved")
        }
        rack.clear()
        let missing = try await rack.apply(saved)
        guard missing.isEmpty, let loaded = rack.vst(key),
            let recalled = loaded.parameter(cutoff.id), abs(recalled.value - value) < 0.001,
            let recalledVolume = rack.vst(.effect(c.id))?.parameter(volume.id),
            abs(recalledVolume.value - 0.2) < 0.001
        else {
            throw Check.failed(
                "VST3 state recall \(missing), \(String(describing:rack.vst(key)?.parameter(cutoff.id)))")
        }
        print(
            "Recall", recalled.name, "=", recalled.value, "• chorus volume", recalledVolume.value, "•",
            settings.count, "states")
        if editor {
            for slot in [key, Slot.effect(c.id)] {
                await rack.openEditor(slot: slot, title: "Vesper VST3 test")
                try await Task.sleep(for: .milliseconds(400))
                guard rack.editorVisible(slot: slot), rack.vst(slot)?.hasNativeEditor == true else {
                    throw Check.failed("VST3 editor didn't appear")
                }
                rack.closeEditor(slot: slot)
            }
            print("Native VST3 instrument and effect editor open / close passed")
        }
        let copy = project.duplicateTrack(t)
        let problems = try await rack.apply(project)
        guard problems.isEmpty, let other = rack.vst(.instrument(copy.id)), other !== loaded,
            let target = other.parameter(cutoff.id), abs(target.value - value) < 0.001
        else { throw Check.failed("VST3 copy") }
        project.removeTrack(copy)
        project[strip: t].effects.reverse()
        let again = try await rack.apply(project)
        let reordered = try performance()
        guard again.isEmpty, rack.vst(key) === loaded, reordered > 0.001 else { throw Check.failed("VST3 reorder") }
        print("Independent duplicate, removal and reorder passed")
        let path = FileManager.default.temporaryDirectory.appending(path: "VST3-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: path) }
        let report = try await Bounce.write(saved, to: path, phrase: "A", tail: 2)
        print("Mixed plug-in WAV", report.frames, "frames • peak", report.peak)
        guard report.peak > 0.001 else { throw Check.failed("Silent VST3 export") }
        project[strip: t].sound = au.sound
        let reverse = try await rack.apply(project)
        let second = try performance()
        guard reverse.isEmpty, rack.unit(t) != nil, second > 0.001 else { throw Check.failed("AU into VST3") }
        print("AU instrument → AU filter → VST3 chorus energy", second)
        if live {
            VSMeasure(audio.raw, 256)
            try audio.open()
            try rack.reconfigure(project)
            audio.submit(Prepared(.phrase(project.resolve()), tempo: project.tempo), request: 100, at: 0)
            try await Task.sleep(for: .seconds(2))
            audio.stop(panic: true)
            let problems = try await rack.apply(saved)
            guard problems.isEmpty else { throw Check.failed("Live synth reload") }
            audio.submit(Prepared(.phrase(saved.resolve()), tempo: project.tempo), request: 101, at: 0)
            try await Task.sleep(for: .seconds(5))
            audio.stop(panic: true)
            try await Task.sleep(for: .milliseconds(150))
            let s = audio.status, d = VSDiagnosticsRead(audio.raw)
            print(
                "Silent test bus", s.rate, "Hz HAL", s.frames, "• peak", d.peak, "•", s.noteOns, "on", s.noteOffs,
                "off •", s.renderErrors, "errors", s.discontinuities, "gaps", d.overruns, "late")
            guard s.renderErrors == 0, s.active == 0, s.noteOns == s.noteOffs, d.peak > 0.001, s.discontinuities == 0,
                d.overruns == 0
            else {
                throw Check.failed("Mixed live render failed")
            }
        }
        print("Mixed VST3 and Audio Unit check passed")
    }
}
