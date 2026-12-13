import Foundation
import Composition
import StudioAudio
import StudioHost

extension Lab {
    @MainActor static func performance(_ seconds: Int, deviceName: String?, quantum: Int) async throws {
        guard [128, 256].contains(quantum) else {
            throw Check.failed("Choose an engine quantum of 128 or 256 frames.")
        }
        let outputs = Device.outputs()
        guard let device = outputs.first(where: { $0.name == (deviceName ?? "System output") }) else {
            throw Check.failed("Output unavailable. Use Lab devices to list output names.")
        }
        let audio = Audio()
        // Exercise the actual HAL callback with the final mix sent to a diagnostic sink.
        // Leave the user's audio device, system volume and mute state alone.
        VSMeasure(audio.raw, Int32(quantum))
        try audio.open(device: device.id)
        defer { audio.close() }
        var p = testGrid()
        // Intentional rests in the five changing rhythms must not be counted
        // as audio dropouts. Add a continuous, unmuted note to the same graph.
        let changingTracks = p.rack.count
        let reference = p.addTrack(.notes, name: "Continuity check")
        p[strip: reference].gain = 0.12
        p.phrases["A"]![reference.lane, 0].pattern = 1
        p.phrases["A"]![reference.lane, 0].sequence = [.absolute([79])]
        try p.setTie(in: "A", lane: reference.lane, bar: 0, step: 0, through: p.length - 1)
        for i in p.rack.indices { p.rack[i].sound = testSampler }
        let rack = Rack(audio)
        defer { rack.clear() }
        let issues = try await rack.apply(p)
        guard issues.isEmpty else { throw Check.failed("Test instrument unavailable \(issues)") }
        var mix = p
        let explorer = Explorer(p, Scope("A", 3...3), .harmony)
        var bank = explorer.generate()
        audio.mix(mix)
        print(
            "Vesper 0.3 • \(p.name) • \(p.rack.count) tracks • \(p.buses.reduce(0) { $0 + p[effects:$1].count }) plug-in inserts • \(ProcessInfo.processInfo.operatingSystemVersionString)"
        )
        print(
            "Output clock \(device.name) • \(Int(audio.rate)) Hz • HAL buffer \(audio.frames) • engine quantum ≤\(quantum) frames"
        )
        print("Five changing tracks and one continuous four-bar note through independent AU samplers.")
        print("Measuring post-master samples, silencing the test bus before the speakers.")
        let start = ProcessInfo.processInfo.systemUptime
        var ready: [Double] = [], delayed: [Double] = [], bankTimes: [Double] = []
        var iteration = 0, stops = 0, failed = 0, lastMinute = 0, tempo = 124
        var previous: UInt64 = 0
        func now() -> Double { ProcessInfo.processInfo.systemUptime }
        while now() - start < Double(seconds) {
            let cycle = now()
            if previous != 0 {
                let s = audio.status
                if s.sounding == previous { delayed.append(s.readyDelayMs) } else { failed += 1 }
            }
            if iteration % 60 == 0 {
                let at = now()
                bank = explorer.generate(bank: (iteration / 60) % 4)
                bankTimes.append((now() - at) * 1000)
            }
            if iteration % 19 == 0 { tempo = [124, 92, 154, 121, 174, 136, 110][iteration / 19 % 7] }
            if iteration % 11 == 0 {
                let t = iteration / 11 % changingTracks
                for i in mix.rack.indices { mix.rack[i].mute = i == t }
                audio.mix(mix)
            }
            let stop = iteration > 0 && iteration % 113 == 0
            if stop {
                audio.stop(panic: stops % 2 == 0)
                try await Task.sleep(for: .seconds(0.09))
                let stopped = audio.status
                guard stopped.active == 0, !stopped.playing, stopped.noteOns == stopped.noteOffs else {
                    throw Check.failed("Stuck note")
                }
                stops += 1
            }
            let burst = iteration % 7 == 0 ? [1, 8, 2] : [(iteration * 7) % 9]
            for value in burst {
                previous += 1
                let before = now()
                let r = bank[value]?.resolved ?? explorer.original
                let context = iteration % 140 < 65 ? 3...3 : nil
                let timeline = Timeline.phrase(r, context: context)
                let prepared = Prepared(timeline, tempo: tempo)
                ready.append((now() - before) * 1000)
                audio.submit(prepared, request: previous, at: stop || iteration == 0 ? 0 : -1)
            }
            iteration += 1
            let elapsed = now() - start
            if Int(elapsed / 60) > lastMinute {
                lastMinute += 1
                let s = audio.status
                print(
                    "Minute \(lastMinute) • \(s.blocks) blocks • \(s.renderErrors) errors • \(s.discontinuities) clock gaps"
                )
                fflush(nil)
            }
            let duration = 0.335 + Double(iteration % 5) * 0.017
            try await Task.sleep(for: .seconds(max(0, cycle + duration - now())))
        }
        let finalRequest = audio.status
        if finalRequest.sounding == previous { delayed.append(finalRequest.readyDelayMs) } else { failed += 1 }
        audio.stop(panic: true)
        try await Task.sleep(for: .seconds(0.12))
        let s = audio.status, d = VSDiagnosticsRead(audio.raw)
        func quantile(_ list: [Double], _ p: Double) -> Double {
            let sorted = list.sorted(); if sorted.isEmpty { return 0 }
            return sorted[Int((Double(sorted.count - 1) * p).rounded())]
        }
        print(
            String(
                format: "Elapsed %.2f s • %llu render blocks • %llu starts / %llu stops • %d active", now() - start,
                s.blocks, s.noteOns, s.noteOffs, s.active))
        print(
            "\(ready.count) submissions • \(iteration) rounds • \(stops) stop or panic checks • \(failed) unresolved final requests"
        )
        for (name, list) in [
            ("Prepare selection", ready), ("Scheduled after ready", delayed), ("Prepare eight choices", bankTimes),
        ] {
            print(
                String(
                    format: "%@   p50 %.3f ms   p95 %.3f ms   max %.3f ms   n=%d", name, quantile(list, 0.5),
                    quantile(list, 0.95), quantile(list, 1), list.count))
        }
        print(
            "Clock discontinuities \(s.discontinuities) • render errors \(s.renderErrors) • late callbacks \(d.overruns)"
        )
        print(
            String(
                format: "Max callback %.3f ms • longest silent interval while playing %.2f ms • peak %.3f",
                d.maximumMs, 1000 * Double(d.longestSilent) / audio.rate, d.peak))
        guard s.noteOns == s.noteOffs, s.active == 0, s.renderErrors == 0, s.discontinuities == 0, d.overruns == 0,
            failed == 0, d.peak > 0.01, Double(d.longestSilent) < audio.rate * 0.01,
            quantile(ready, 0.95) < 50
        else { throw Check.failed("Performance check failed") }
        print("Performance checks passed")
    }
}
