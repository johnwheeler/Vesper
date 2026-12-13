import AppKit
import Foundation
import Composition
import StudioHost

extension Lab {
    @MainActor static func audition(search: String, vst: Bool) async throws {
        _ = NSApplication.shared
        guard
            let info = UnitInfo.catalog().instruments.first(where: {
                $0.isVST == vst && $0.name.localizedCaseInsensitiveContains(search)
            })
        else { throw Check.failed("Could not find \(search)") }
        print("Checking audition through", info.name, info.sound.format)
        let audio = Audio(), rack = Rack(audio)
        defer { rack.clear() }
        var p = testGrid()
        p[strip: .bass].sound = info.sound
        let before = p
        let problems = try await rack.apply(p)
        guard problems.isEmpty else { throw Check.failed("Could not load \(problems)") }
        // Permit disk-streaming samplers to finish the initial load.
        for _ in 0..<30 {
            for _ in 0..<8 { _ = audio.render(256) }
            try await Task.sleep(for: .milliseconds(45))
        }
        var sounded = 0
        for note in [36, 38, 42, 44, 46, 49, 60] {
            audio.preview(note, on: .bass, velocity: 100, hold: true)
            var peak: Float = 0
            for i in 0..<48 {
                if i == 16 { audio.releasePreview() }
                let block = audio.render(256)
                for sample in block.0 { peak = max(peak, abs(sample)) }
            }
            print("MIDI", note, "peak", peak)
            if peak > 0.0001 { sounded += 1 }
            guard audio.status.active == 0 && !audio.status.playing else { throw Check.failed("Stuck note") }
        }
        guard sounded >= 2, p == before, audio.status.renderErrors == 0 else {
            throw Check.failed("Silent or invalid audition")
        }
        let old = p.resolve()[.bass, 0].mask
        let mapped = try p.assignNote(42, in: Scope("A", p.bars, lanes: [.bass]), to: .drum(.closed))
        try await rack.apply(p)
        guard p.resolve()[mapped, 0].mask == old, p.resolve()[mapped, 0].hits.allSatisfy({ $0.notes == [42] }) else {
            throw Check.failed("Conversion changed the pattern")
        }
        audio.submit(Prepared(.phrase(p.resolve()), tempo: p.tempo), request: 1, at: 0)
        for _ in 0..<180 { _ = audio.render(256) }
        guard audio.meter(mapped.track.id) > 0.0001 else { throw Check.failed("Silence after applying") }
        audio.stop(panic: true)
        guard audio.status.active == 0, audio.status.renderErrors == 0 else { throw Check.failed("Panic") }
        print("Keyboard preview and Closed hat conversion passed")
    }
}
