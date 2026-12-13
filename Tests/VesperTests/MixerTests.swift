import Foundation
import Testing
import StudioHost
import StudioAudio
@testable import Composition

private struct Block {
    var left = [Float]()
    var right = [Float]()
    var audio: Audio
    var sum: Double { energy(left) + energy(right) }
}
private func energy<C: Collection>(_ channel: C) -> Double where C.Element == Float {
    channel.reduce(0.0) { $0 + Double($1 * $1) }
}
@MainActor private func bounce(_ p: Project, frames: Int = 24576, rate: Double = 48000, blockSize: Int = 256)
    async throws -> Block
{
    let a = Audio(rate: rate)
    var out = Block(audio: a)
    let rack = Rack(a)
    _ = try await rack.apply(p)
    for _ in 0..<32 { _ = a.render(256) }
    a.submit(Prepared(.phrase(p.resolve()), tempo: p.tempo), request: 1, at: 0)
    for offset in stride(from: 0, to: frames, by: blockSize) {
        let (left, right) = a.render(min(blockSize, frames - offset))
        out.left += left; out.right += right
    }
    a.stop(panic: true)
    _ = a.render(128)
    #expect(a.status.active == 0 && a.status.renderErrors == 0)
    #expect(out.left.allSatisfy { $0.isFinite })
    #expect(out.right.allSatisfy { $0.isFinite })
    withExtendedLifetime(rack) {}
    return out
}
private func testMix() -> Project {
    var p = Project(length: 1, tempo: 145, seed: 7)
    p.rack.removeAll()
    let t = p.addTrack(.lead)
    p[strip: t].sound = testSampler
    p.phrases["A"]![t.lane, 0].pattern = mask([1, 4, 6, 9, 12, 13, 16])
    return p
}
@MainActor @Test func loadedPluginRendersOnAnAddedPart() async throws {
    let p = testMix()
    let t = p.tracks.first!
    #expect(t.id >= 5)
    let test = try await bounce(p, frames: 8192)
    #expect(test.sum > 0.01)
    #expect(test.audio.meter(t.id) > 0)
    #expect(test.audio.meter(-1) > 0)
    #expect(test.audio.meter(0) == 0)
}
@MainActor @Test func stereoPanAndPostFaderSends() async throws {
    var p = testMix()
    let t = p.tracks[0]
    p[strip: t].pan = -1
    let a = try await bounce(p)
    #expect(energy(a.left) > 0.01)
    #expect(energy(a.right) == 0)
    p[strip: t].pan = 1
    let b = try await bounce(p)
    #expect(energy(b.right) > 0.01)
    #expect(energy(b.left) == 0)
    p[strip: t].sends = [1, 1]
    let c = try await bounce(p)
    #expect(c.left == b.left && c.right == b.right)
    #expect(c.audio.meter(-2) == 0 && c.audio.meter(-3) == 0)
    p.returns[0].mute = true; p.returns[1].mute = true
    let d = try await bounce(p)
    #expect(d.left == b.left && d.right == b.right)
    p[strip: t].mute = true
    let silent = try await bounce(p)
    #expect(silent.sum < 1e-7)
}

@Test func allFactoryMixersAreDry() throws {
    for p in [Project(), .fourBarFixture, .rackFixture] {
        let restored = try ProjectFile.decode(ProjectFile.encode(p))
        #expect(restored.buses.allSatisfy { restored[effects: $0].isEmpty })
        #expect(restored.rack.allSatisfy { $0.sends == [0, 0] })
        #expect(restored.plugins.isEmpty)
        #expect(restored.name(.returnA) == "Return A")
        #expect(restored.name(.returnB) == "Return B")
    }
}

@MainActor @Test func emptyMasterIsLinearEvenAboveFullScale() async throws {
    // Doubling an identical voice must double every sample. A saturator,
    // limiter or normalization stage on the dry master would fail this test.
    var p = Project(length: 1, seed: 17)
    p.rack = []
    let kit = p.addTrack(.drums)
    p.phrases["A"]![Lane(kit, .kick), 0].pattern = 1
    p[strip: kit].sound = testSampler
    p[strip: kit].gain = 1
    p.phrases["A"]![Lane(kit, .kick), 0].controls["velocity"] = 127
    p.master = 1
    let one = try await bounce(p, frames: 8192)
    #expect(one.sum > 1 && one.audio.latencyFrames == 0)
    _ = p.duplicateTrack(kit)
    let two = try await bounce(p, frames: 8192)
    #expect(two.left == one.left.map { 2 * $0 })
    #expect(two.right == one.right.map { 2 * $0 })
    _ = p.duplicateTrack(kit)
    _ = p.duplicateTrack(kit)
    let four = try await bounce(p, frames: 8192)
    #expect(four.left.map(abs).max()! > 1)
    #expect(four.audio.takeMasterOver())
    #expect(!four.audio.takeMasterOver())
    #expect(four.left == one.left.map { 4 * $0 })
    p.master = 0.25
    let scaled = try await bounce(p, frames: 8192)
    #expect(scaled.left == one.left && scaled.right == one.right)
    #expect(!scaled.audio.takeMasterOver())
}

@MainActor @Test func explicitPluginBypassRemovalAndReturnSilence() async throws {
    var p = testMix()
    let t = p.tracks[0]
    let dry = try await bounce(p)
    let a = Audio()
    let rack = Rack(a)
    defer { rack.clear() }
    let plugin = Sound(id: "61756678:68706173:6170706C", name: "Apple: AUHipass")
    let fx = Insert(plugin: plugin)
    @MainActor func render() async throws -> [Float] {
        let issues = try await rack.apply(p)
        try #require(issues.isEmpty)
        for _ in 0..<32 { _ = a.render(256) }
        a.submit(Prepared(.phrase(p.resolve()), tempo: p.tempo), request: 1, at: 0)
        var result = [Float]()
        for _ in 0..<96 { result += a.render(256).0 }
        a.stop(panic: true)
        _ = a.render(128)
        #expect(a.status.renderErrors == 0)
        return result
    }
    for bus in [Bus.track(t), .master, .returnA, .returnB] {
        p[strip: t].sends = [1, 1]
        p[effects: bus] = [fx]
        let wet = try await render()
        #expect(wet != dry.left)
        if case .auxiliary(let i) = bus {
            p.returns[i].mute = true
            let muted = try await render()
            #expect(muted == dry.left)
            p.returns[i].mute = false
        } else {
            p[effects: bus][0].bypass = true
            let bypass = try await render()
            #expect(bypass == dry.left)
            p[effects: bus][0].bypass = false
            p[effects: bus][0].mix = 0
            let zero = try await render()
            #expect(zero == dry.left)
        }
        p[effects: bus] = []
        let removed = try await render()
        #expect(removed == dry.left)
        #expect(a.latencyFrames == 0 && rack.effect(fx.id) == nil)
    }
}

@MainActor @Test func absentReturnPluginsDoNotDuplicateTheDryMix() async throws {
    var p = testMix()
    let dry = try await bounce(p)
    p.rack[0].sends = [1, 1]
    for bus in p.buses {
        p[effects: bus] = [Insert(plugin: Sound(id: "61756678:DEADBEEF:12344321", name: "Unavailable"))]
    }
    let missing = try await bounce(p)
    #expect(missing.left == dry.left && missing.right == dry.right)
}

@MainActor @Test func liveMixWithInstalledEffects() async throws {
    var p = testMix()
    let t = p.tracks[0]
    p[strip: t].effects = [Insert(plugin: Sound(id: "61756678:68706173:6170706C", name: "Apple: AUHipass"))]
    p.masterEffects = [Insert(plugin: Sound(id: "61756678:6C706173:6170706C", name: "Apple: AULowpass"))]
    let a = Audio()
    let rack = Rack(a)
    defer { rack.clear() }
    let issues = try await rack.apply(p)
    try #require(issues.isEmpty)
    a.submit(Prepared(.phrase(p.resolve()), tempo: p.tempo), request: 2, at: 0)
    let generation = a.generation
    for i in 0..<64 {
        let level = Double(i) / 64
        p[strip: t].pan = level * 2 - 1
        p[strip: t].effects[0].mix = level
        p.masterEffects[0].mix = level
        p.masterEffects[0].bypass = i % 8 == 0
        p[strip: t].sends = [level, 1 - level]
        p.master = level
        a.mix(p)
        _ = a.render(256)
    }
    #expect(a.status.playing && a.generation == generation && a.status.renderErrors == 0)
    p.removeTrack(t)
    a.mix(p)
    #expect(a.status.active == 0 && a.status.noteOns == a.status.noteOffs && a.meter(t.id) == 0)
}
@MainActor @Test func newGraphAtMultipleRatesAndBlockSizes() async throws {
    var p = Project.rackFixture
    p[strip: .lead].sound = testSampler
    p.phrases["A"]![.lead, 0].pattern = 1
    p.phrases["A"]![.lead, 0].controls["gate"] = 100
    p[strip: .lead].feel = Feel()
    for rate in [44100, 48000, 96000] {
        let a = try await bounce(p, frames: 32768, rate: Double(rate), blockSize: 127)
        let b = try await bounce(p, frames: 32768, rate: Double(rate), blockSize: 1024)
        #expect(a.sum > 0.01 && b.sum > 0.01)
        #expect(abs(a.sum - b.sum) < 0.0001)
    }
}
@MainActor @Test func multipleKitsSparseSlotsAndReorderedTracksPlayIndependently() async throws {
    var p = Project.fourBarFixture
    let second = p.duplicateTrack(.drums)
    let other = p.duplicateTrack(.lead)
    p.removeTrack(.drums); p.removeTrack(.lead)
    p.moveTrack(other, to: 0)
    p[strip: second].solo = true
    p[strip: second].sound = testSampler
    try p.apply(.garage, Scope("A", p.bars, lanes: second.lanes))
    let test = try await bounce(p, frames: 42000)
    #expect(test.sum > 0.05 && test.audio.meter(second.id) > 0)
    #expect(test.audio.meter(0) == 0)
    #expect(test.audio.meter(other.id) < 0.00001)
}
