import Foundation
import AVFoundation
import Composition
import StudioAudio

package enum BounceIssue: LocalizedError {
    case unavailable(String), noInstrument, tooLong, render, format
    package var errorDescription: String? {
        switch self {
        case .unavailable(let name):
            "The audio export couldn’t load \(name). Check the plug-in or replace it before exporting."
        case .noInstrument: "Add an instrument to a track with notes, or export MIDI instead."
        case .tooLong:
            "This arrangement exceeds the size of a 24-bit stereo WAV. Export a shorter arrangement or phrase."
        case .render: "A plug-in reported an error while rendering. No file was replaced."
        case .format: "The stereo WAV format is unavailable."
        }
    }
}

package struct BounceReport: Sendable {
    package let frames: Int
    package let peak: Float
    package let rate: Int
}
/// Render the same timeline and mixer to a new, disconnected graph. Plug-in state is copied
/// from the document. No system output, audio input or live graph is opened or captured.
@MainActor package enum Bounce {
    @discardableResult
    package static func write(
        _ p: Project, to url: URL, phrase: String? = nil, tail: Int = 0, rate: Int = 48000,
        progress: (Double) -> Void = { _ in }
    ) async throws -> BounceReport {
        try ProjectFile.validate(p)
        guard (0...30).contains(tail), (8000...192000).contains(rate), phrase.map({ p.phrases[$0] != nil }) ?? true
        else {
            throw BounceIssue.format
        }
        let ticks = phrase == nil ? p.songBars * barTicks : p.ticks
        let bodyFrames = Int((Double(ticks) * Double(rate) * 60 / Double(ppq * p.tempo)).rounded())
        let total = bodyFrames + tail * rate
        guard total * 6 < Int(UInt32.max) - 65536 else { throw BounceIssue.tooLong }
        let timeline: Timeline = phrase.map { .phrase(p.resolve($0)) } ?? .song(p)
        let assigned = Set(p.rack.filter { $0.sound != nil }.map(\.track))
        guard timeline.events.contains(where: { assigned.contains($0.track) }) else { throw BounceIssue.noInstrument }
        let engine = Audio(rate: Double(rate))
        let rack = Rack(engine)
        let missing = try await rack.apply(p)
        defer { rack.clear() }
        if let key = missing.keys.first { throw BounceIssue.unavailable(p.plugins[key]?.name ?? "a plug-in") }
        try Task.checkCancellation()
        let fileManager = FileManager.default
        let temp = url.deletingLastPathComponent().appending(path: ".vesper-\(UUID().uuidString).wav")
        defer { try? fileManager.removeItem(at: temp) }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Double(rate), AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(
            forWriting: temp, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let quantum = 512
        guard
            let block = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(quantum)),
            let channels = block.floatChannelData
        else { throw BounceIssue.format }
        // Settle pan and mute ramps before the downbeat.
        for _ in 0..<16 { VSProcess(engine.raw, channels[0], channels[1], UInt32(quantum)) }
        engine.submit(Prepared(timeline, tempo: p.tempo, loop: false), request: 1, at: 0, quantize: false)
        // Render fixed-size quanta regardless of reported lookahead. Changing
        // the first block length changes some AU envelopes and event offsets.
        // Drop only the delayed prefix when copying into the WAV.
        var skip = engine.latencyFrames
        var start = 0
        var peak: Float = 0
        var lastUpdate = ProcessInfo.processInfo.systemUptime
        while start < total {
            try Task.checkCancellation()
            block.frameLength = AVAudioFrameCount(quantum)
            VSProcess(engine.raw, channels[0], channels[1], UInt32(quantum))
            let first = min(quantum, skip)
            skip -= first
            let n = min(quantum - first, total - start)
            guard n > 0 else { continue }
            for i in 0..<n {
                // End a tail gently. Exact-length loop exports retain the original boundary.
                let fade = tail == 0 ? 1 : min(1, Float(total - start - i - 1) / Float(rate / 40))
                channels[0][i] = channels[0][first + i] * fade
                channels[1][i] = channels[1][first + i] * fade
                peak = max(peak, abs(channels[0][i]), abs(channels[1][i]))
            }
            block.frameLength = AVAudioFrameCount(n)
            try file.write(from: block)
            start += n
            let now = ProcessInfo.processInfo.systemUptime
            // Even a short render must offer a cancellable progress update before replacing a file.
            if start == n || (start < total && now - lastUpdate >= 0.03) {
                lastUpdate = now; progress(Double(start) / Double(total))
                await Task.yield()
            }
        }
        file.close()
        try Task.checkCancellation()
        guard engine.status.renderErrors == 0 else { throw BounceIssue.render }
        if fileManager.fileExists(atPath: url.path) {
            _ = try fileManager.replaceItemAt(url, withItemAt: temp)
        } else {
            try fileManager.moveItem(at: temp, to: url)
        }
        progress(1)
        return BounceReport(frames: total, peak: peak, rate: rate)
    }
}
