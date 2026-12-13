import Foundation
import Testing
import StudioHost
@testable import Composition

@MainActor private func monitor(_ p: Project, frames: Int) async throws -> ([Float], [Float]) {
    let audio = Audio()
    let rack = Rack(audio)
    defer { rack.clear() }
    let problems = try await rack.apply(p)
    try #require(problems.isEmpty)
    // Let the smoothed faders settle at their targets before the first note.
    for _ in 0..<20 { _ = audio.render(256) }
    audio.submit(Prepared(.phrase(p.resolve()), tempo: p.tempo), request: 1, at: 0)
    var left = [Float](), right = [Float]()
    for offset in stride(from: 0, to: frames, by: 256) {
        let pair = audio.render(min(256, frames - offset))
        left += pair.0; right += pair.1
    }
    audio.stop(panic: true); _ = audio.render(128)
    #expect(audio.status.renderErrors == 0 && audio.status.active == 0)
    return (left, right)
}

@MainActor @Test func tracksRemainSilentUntilAssignedAndRespectMute() async throws {
    var p = Project(length: 1)
    for t in Track.starter {
        try p.apply(StartPattern.choices(t)[0], Scope("A", p.bars, lanes: t.lanes))
    }
    let reference = p.resolve().events
    for t in Track.starter {
        var isolated = p
        isolated.rack[t.index].solo = true
        let empty = try await monitor(isolated, frames: 8192)
        #expect(empty.0.allSatisfy { $0 == 0 } && empty.1.allSatisfy { $0 == 0 })
        isolated[strip: t].sound = testSampler
        let (left, right) = try await monitor(isolated, frames: 32000)
        for side in [left, right] {
            #expect(side.allSatisfy { $0.isFinite && abs($0) < 1 })
            #expect(side.map(abs).max() ?? 0 > 0.01)
        }
        isolated.rack[t.index].mute = true
        let silenced = try await monitor(isolated, frames: 32000)
        #expect(silenced.0.allSatisfy { abs($0) < 0.00001 })
        #expect(silenced.1.allSatisfy { abs($0) < 0.00001 })
        #expect(isolated.resolve().events == reference)
    }
}

@MainActor @Test func drumPitchGateAndVelocityAreAudible() async throws {
    var p = Project(length: 1)
    p[strip: .drums].sound = testSampler
    let address = Address(.kick, 0, 0)
    p.phrases["A"]![.kick, 0].pattern = 1
    let original = try await monitor(p, frames: 16000).0
    func energy(_ samples: ArraySlice<Float>) -> Double {
        samples.reduce(0.0) { $0 + Double($1 * $1) }
    }
    var high = p
    try high.editEvent(address, in: "A", pitch: .absolute([48]))
    let pitched = try await monitor(high, frames: 16000).0
    #expect(zip(original, pitched).contains { abs($0 - $1) > 0.05 })
    var short = p
    try short.editEvent(address, in: "A", gate: 5)
    let truncated = try await monitor(short, frames: 16000).0
    #expect(energy(truncated[9000...]) < energy(original[9000...]) * 0.05)
    var soft = p
    try soft.editEvent(address, in: "A", velocity: 28)
    let quiet = try await monitor(soft, frames: 16000).0
    #expect(energy(quiet[...]) < energy(original[...]) * 0.2)
}
