import Testing
import Foundation
import StudioHost
import StudioAudio
@testable import Composition

private func trace(_ audio: Audio) -> [VSTrace] {
    var log = [VSTrace](repeating: VSTrace(), count: 32768)
    let count = VSReadTrace(audio.raw, &log, 32768)
    return Array(log.prefix(Int(count)))
}
private func run(_ audio: Audio, samples: Int, block: Int = 256) {
    for start in stride(from: 0, to: samples, by: block) { _ = audio.render(min(samples - start, block)) }
}
@Test func contextualLoop() {
    let p = Project.fourBarFixture
    let focus = Timeline.phrase(p.resolve(), context: 3...3)
    #expect(focus.origin == 10560)
    #expect(focus.length == 5760)
    #expect(focus.localTick(4800) == 0)
    #expect(focus.events.first?.bar == 2)
    #expect(focus.events.last?.bar == 0)
    #expect(focus.events.allSatisfy { $0.tick >= 0 && $0.end <= 5760 })
    let start = Timeline.phrase(p.resolve(), context: 0...1)
    #expect(start.origin == 14400)
    #expect(start.length == 9600)
    #expect(start.events.first?.bar == 3)
}
@Test func boundariesAndNoDrift() {
    var p = Project(length: 1)
    p.phrases["A"]![.bass, 0].pattern = 65535
    p.phrases["A"]![.bass, 0].controls["gate"] = 100
    let timeline = Timeline.phrase(p.resolve())
    for bpm in [125, 124] {
        let a = Audio()
        VSEnableTrace(a.raw, true)
        a.submit(Prepared(timeline, tempo: bpm), request: 1, at: 0)
        let samples = 48000.0 * 60 / Double(bpm) / 4
        run(a, samples: Int((samples * 65).rounded()))
        let log = trace(a)
        #expect(log.count == 129)
        for (index, msg) in log.enumerated() {
            #expect(msg.sample == Int64((Double((index + 1) / 2) * samples).rounded()))
            #expect((msg.velocity != 0) == (index % 2 == 0))
        }
        a.stop()
        run(a, samples: 128)
        #expect(a.status.active == 0)
        #expect(a.status.noteOns == a.status.noteOffs)
    }
}
@Test func swapSpanningAndLatest() {
    var p = Project(length: 1)
    p.phrases["A"]![.bass, 0].pattern = 1
    p.phrases["A"]![.chords, 0].pattern = 1
    let a = Audio()
    func submit(_ id: UInt64) {
        a.submit(Prepared(.phrase(p.resolve()), tempo: 125), request: id, at: id == 1 ? 0 : -1)
    }
    VSEnableTrace(a.raw, true)
    submit(1)
    _ = a.render(256)
    #expect(trace(a).count == 4)
    p.phrases["A"]!.harmony[0] = Harmony(Chord(45, .seventh))
    submit(2)
    _ = a.render(256)
    p.phrases["A"]!.harmony[0] = Harmony(Chord(50, .major))
    submit(3)
    run(a, samples: 5760 - 512)
    #expect(a.status.sounding == 1)
    _ = a.render(128)
    #expect(a.status.sounding == 3)
    let log = trace(a)
    #expect(log.map(\.note) == [53, 54])
    #expect(log.allSatisfy { $0.sample == 5760 })
    #expect(log.first?.velocity == 0)
    a.stop(panic: true)
    let block = a.render(128)
    #expect(a.status.active == 0)
    #expect(block.0.allSatisfy { $0 == 0 })
}

@Test func longRunningFractionalSampleGrid() {
    var p = Project(length: 1)
    p.phrases["A"]![.bass, 0].pattern = 65535
    p.phrases["A"]![.bass, 0].controls["gate"] = 100
    let plan = Timeline.phrase(p.resolve())
    for (rate, bpm, block) in [(44100, 137, 127), (48000, 123, 128), (96000, 199, 256)] {
        let a = Audio(rate: Double(rate))
        VSEnableTrace(a.raw, true)
        a.submit(Prepared(plan, tempo: bpm), request: 1, at: 0)
        let stepSamples = Double(rate) * 15 / Double(bpm)
        let count = 16 * 37
        run(a, samples: Int((Double(count) * stepSamples).rounded()), block: block)
        let log = trace(a)
        #expect(log.count == count * 2 - 1)
        let bad = log.enumerated().first { index, item in
            let expected = Int64((Double((index + 1) / 2) * stepSamples).rounded())
            return expected != item.sample || (item.velocity > 0) != (index % 2 == 0)
        }
        #expect(bad == nil)
        a.stop(panic: true); _ = a.render(127)
        #expect(a.status.active == 0 && a.status.noteOns == a.status.noteOffs)
    }
}

@Test func interruptedSongAndPickupKeepMusicalPosition() {
    var p = Project.fourBarFixture
    _ = p.vary("A")
    p.arrangement.append(Section("A"))
    let a = Audio()
    let tempo = 125  // 24 samples per tick
    let origin = 3 * barTicks - ppq
    let focused = Timeline.phrase(p.resolve("B"), context: 3...3)
    let song = Timeline.song(p, selected: 1)
    a.submit(Prepared(song, tempo: tempo, loop: false), request: 1, at: Double(p.ticks + origin + 3 * stepTicks))
    run(a, samples: 50)
    a.submit(Prepared(focused, tempo: tempo), request: 2)
    run(a, samples: 5760)
    #expect(a.status.sounding == 2 && abs(a.status.tick - Double(4 * stepTicks) - 50.0 / 24) < 0.001)
    a.submit(Prepared(song, tempo: tempo, loop: false), request: 3)
    run(a, samples: 5760)
    #expect(
        a.status.sounding == 3 && abs(a.status.tick - Double(p.ticks + origin + 5 * stepTicks) - 50.0 / 24) < 0.001)
    a.submit(Prepared(song, tempo: tempo, loop: false), request: 4, at: Double(song.length - 1))
    run(a, samples: 64)
    #expect(!a.status.playing && a.status.active == 0)
    #expect(a.status.noteOns == a.status.noteOffs)
}

@Test func heldNoteSpansThreeWholeBarsWithOneOnAndOneOff() throws {
    var p = Project(length: 4, tempo: 120, seed: 42)
    for bar in p.bars {
        p.phrases["A"]![.lead, bar].pattern = 65535
        p.phrases["A"]![.lead, bar].controls["gate"] = 5
    }
    try p.setTie(in: "A", lane: .lead, bar: 0, step: 0, through: 2)
    let a = Audio()
    VSEnableTrace(a.raw, true)
    a.submit(Prepared(.phrase(p.resolve()), tempo: 120, loop: false), request: 1, at: 0)
    run(a, samples: 288000, block: 127)
    let start = trace(a)
    #expect(start.count == 1 && start.first?.sample == 0 && (start.first?.velocity ?? 0) > 0)
    #expect(a.status.active == 1)
    run(a, samples: 128)
    let boundary = trace(a)
    try #require(boundary.count == 2)
    #expect(boundary[0].sample == 288000 && boundary[0].velocity == 0 && boundary[0].note == start.first?.note)
    #expect(boundary[1].sample == 288000 && boundary[1].velocity > 0)
    run(a, samples: 96000)
    #expect(!a.status.playing && a.status.active == 0 && a.status.noteOns == a.status.noteOffs)
}

@MainActor @Test func auditionDoesNotRunTransportOrStealASustainedKey() async throws {
    var p = Project(length: 2, tempo: 120, seed: 30)
    p[strip: .bass].sound = testSampler
    p.phrases["A"]![.bass, 0].pattern = 1
    try p.setTie(in: "A", lane: .bass, bar: 0, step: 0, through: 1)
    let a = Audio(), rack = Rack(a)
    defer { rack.clear() }
    let problems = try await rack.apply(p)
    try #require(problems.isEmpty)
    VSEnableTrace(a.raw, true)
    a.preview(42, on: .bass, velocity: 107, hold: true)
    run(a, samples: 16000)
    #expect(!a.status.playing && a.status.active == 1 && a.meter(Track.bass.id) > 0)
    a.preview(46, on: .bass, velocity: 67, hold: true)
    run(a, samples: 512)
    a.releasePreview()
    run(a, samples: 5200)
    let clicks = trace(a)
    #expect(clicks.map(\.note) == [42, 42, 46, 46])
    #expect(clicks.map(\.velocity) == [107, 0, 67, 0])
    #expect(a.status.active == 0 && !a.status.playing)
    a.preview(60, on: .bass)
    run(a, samples: 15000)
    #expect(a.status.active == 0)
    a.preview(50, on: .lead, hold: true)
    run(a, samples: 256)
    #expect(a.status.active == 0)
    let resolution = p.resolve()
    let pitch = try #require(resolution.events.first?.note)
    a.submit(Prepared(.phrase(resolution), tempo: p.tempo, loop: false), request: 1, at: 0)
    run(a, samples: 128)
    let tick = a.status.tick
    a.preview(pitch, on: .bass, hold: true)
    run(a, samples: 128)
    a.releasePreview(immediately: true)
    run(a, samples: 8000)
    #expect(a.status.active == 1 && a.status.playing && a.status.tick > tick)
    a.preview(pitch + 1, on: .bass, hold: true)
    run(a, samples: 128)
    #expect(a.status.active == 2)
    a.releasePreview(immediately: true)
    run(a, samples: 192000)
    #expect(a.status.active == 0 && !a.status.playing && a.status.noteOns == a.status.noteOffs)
    a.preview(48, on: .bass, hold: true)
    run(a, samples: 128)
    a.stop(panic: true)
    #expect(a.status.active == 0 && a.status.noteOns == a.status.noteOffs && a.status.renderErrors == 0)
}

@MainActor @Test func lostKeyUpAndRapidRetriggersLeaveNoStuckNotes() async throws {
    var p = Project(length: 1)
    p[strip: .drums].sound = testSampler
    let a = Audio(), rack = Rack(a)
    defer { rack.clear() }
    let issues = try await rack.apply(p)
    try #require(issues.isEmpty)
    for i in 0..<128 {
        a.preview(i, on: .drums, hold: true)
        _ = a.render(64)
        #expect(a.status.active == 1)
    }
    run(a, samples: 48000 * 16, block: 1024)
    #expect(a.status.noteOns == 128 && a.status.noteOffs == 128 && a.status.active == 0)
    #expect(!a.status.playing && a.status.renderErrors == 0)
}
