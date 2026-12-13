import AVFoundation
import Foundation
import StudioHost
import Testing
@testable import Composition

private func exportExample() -> Project {
    var p = Project(length: 1, tempo: 120, seed: 2048)
    p.rack = []
    let track = p.addTrack(.notes)
    p[strip: track].sound = testSampler
    p.phrases["A"]![track.lane, 0].pattern = mask([1, 6, 10, 16])
    p.phrases["A"]![track.lane, 0].controls["gate"] = 100
    p.phrases["A"]![track.lane, 0].sequence = [.absolute([60, 64, 67, 71])]
    p[strip: track].pan = 0.22
    p[strip: track].sends = [0.5, 0.4]
    p.returns[0].effects = [Insert(plugin: Sound(id: "61756678:72766232:6170706C", name: "Apple: AUReverb2"))]
    p.arrangement[0].repeats = 2
    return p
}

private func readAudio(_ path: URL, frames: Int) throws -> [[Float]] {
    let file = try AVAudioFile(forReading: path)
    #expect(file.length == frames)
    #expect(file.fileFormat.sampleRate == 48000)
    #expect(file.fileFormat.channelCount == 2)
    #expect(file.fileFormat.streamDescription.pointee.mBitsPerChannel == 24)
    let buffer = try #require(
        AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)))
    try file.read(into: buffer)
    let channels = try #require(buffer.floatChannelData)
    #expect(buffer.frameLength == frames)
    return (0..<2).map { Array(UnsafeBufferPointer(start: channels[$0], count: Int(buffer.frameLength))) }
}

@MainActor @Test func audioExportIsStereoAndHasTheRequestedTail() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: file) }
    let p = exportExample()
    var progress: [Double] = []
    let phrase = try await Bounce.write(p, to: file, phrase: "A") { progress.append($0) }
    #expect(phrase.frames == 96000 && phrase.rate == 48000)
    #expect(phrase.peak > 0.02 && phrase.peak <= 1)
    #expect(progress.last == 1)
    #expect(progress == progress.sorted())
    let loop = try readAudio(file, frames: 96000)
    #expect(loop[0] != loop[1])
    let song = try await Bounce.write(p, to: file, tail: 2)
    #expect(song.frames == 288000)
    let full = try readAudio(file, frames: 288000)
    for samples in full {
        #expect(samples[192000...].contains { abs($0) > 0.001 })
        #expect(abs(samples.last!) < 0.000001)
    }
}

@MainActor @Test func audioExportIncludesEffectsAndMixer() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: file) }
    var p = exportExample()
    try await Bounce.write(p, to: file, phrase: "A")
    let wet = try readAudio(file, frames: 96000)
    p.returns[0].effects = []
    try await Bounce.write(p, to: file, phrase: "A")
    let withoutPlugin = try readAudio(file, frames: 96000)
    #expect(wet[0] != withoutPlugin[0])
    p.rack[0].sends = [0, 0]
    try await Bounce.write(p, to: file, phrase: "A")
    let noSends = try readAudio(file, frames: 96000)
    #expect(noSends == withoutPlugin)
    p.rack[0].pan = -1
    try await Bounce.write(p, to: file, phrase: "A")
    let dry = try readAudio(file, frames: 96000)
    #expect(wet[0] != dry[0])
    #expect(dry[0].contains { abs($0) > 0.01 })
    #expect(dry[1].allSatisfy { abs($0) <= 0.000001 })
    p.rack[0].mute = true
    let silent = try await Bounce.write(p, to: file, phrase: "A")
    #expect(silent.peak < 0.000001)
}

@MainActor @Test func unavailablePlugInOrCancellationKeepsExistingAudio() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "mix.wav")
    let original = Data("leave this intact".utf8)
    try original.write(to: file)
    var p = exportExample()
    p.masterEffects = [Insert(plugin: Sound(id: "61756678:DEADBEEF:12344321", name: "Absent"))]
    do {
        try await Bounce.write(p, to: file)
        Issue.record("Expected an unavailable Audio Unit")
    } catch BounceIssue.unavailable(let unit) {
        #expect(unit == "Absent")
    }
    #expect(try Data(contentsOf: file) == original)
    let task = Task { @MainActor in
        try await Bounce.write(exportExample(), to: file, tail: 4) { value in
            if value > 0 { withUnsafeCurrentTask { $0?.cancel() } }
        }
    }
    do {
        _ = try await task.value
        Issue.record("Expected cancellation")
    } catch is CancellationError {}
    #expect(try Data(contentsOf: file) == original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["mix.wav"])
}

@MainActor @Test func unassignedMIDITrackDoesNotCreateASilentWAV() async throws {
    let path = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: path) }
    var p = Project(length: 1)
    p.phrases["A"]![.bass, 0].pattern = 15
    p[strip: .lead].sound = testSampler
    do {
        try await Bounce.write(p, to: path, phrase: "A")
        Issue.record("Expected a missing instrument warning")
    } catch BounceIssue.noInstrument {}
    #expect(!FileManager.default.fileExists(atPath: path.path))
    #expect(!p.resolve().audible.isEmpty)
}
