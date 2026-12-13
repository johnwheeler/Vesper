import Foundation

package struct Marker: Equatable, Sendable {
    package var name: String
    package var tick: Int
    package var card: Int
}

package struct Timeline: Sendable {
    package var events: [Event]
    package var length: Int
    package var markers: [Marker]
    package var origin = 0
    package var phraseTicks: Int
    package var sectionOffset = 0
    package func localTick(_ tick: Double) -> Double {
        (tick + Double(origin)).truncatingRemainder(dividingBy: Double(phraseTicks))
    }
    package func card(_ tick: Double) -> Int { markers.last { Double($0.tick) <= tick }?.card ?? 0 }
    package static func phrase(_ r: Resolution, context: ClosedRange<Int>? = nil) -> Timeline {
        let ticks = r.chords.count * barTicks
        let markers = [Marker(name: r.phrase.id, tick: 0, card: 0)]
        guard let context else {
            return Timeline(events: r.audible, length: ticks, markers: markers, phraseTicks: ticks)
        }
        let start = (context.lowerBound * barTicks - ppq + ticks) % ticks
        let end = start + context.count * barTicks + 2 * ppq
        var events: [Event] = []
        // A one-bar project needs parts of three successive cycles.
        for shift in stride(from: 0, to: end, by: ticks) {
            for event in r.audible where event.end + shift > start && event.tick + shift < end {
                var e = event
                let left = max(start, event.tick + shift)
                e.duration = min(end, event.end + shift) - left
                e.tick = left - start
                events.append(e)
            }
        }
        return Timeline(events: events, length: end - start, markers: markers, origin: start, phraseTicks: ticks)
    }
    package static func song(_ p: Project, selected: Int = 0) -> Timeline {
        var resolver = Resolver()
        return song(p, selected: selected, using: &resolver)
    }
    package static func song(_ p: Project, selected: Int = 0, using resolver: inout Resolver) -> Timeline {
        var timeline = Timeline(events: [], length: 0, markers: [], phraseTicks: p.ticks)
        var cache: [String: Resolution] = [:]
        let evolving = p.rack.contains { $0.feel.evolve && $0.feel.active && $0.feel.humanized }
        for (index, card) in p.arrangement.enumerated() {
            if index == selected { timeline.sectionOffset = timeline.length }
            for _ in 0..<card.repeats {
                if evolving || cache[card.phrase] == nil {
                    cache[card.phrase] = resolver.resolve(p, card.phrase, take: timeline.markers.count)
                }
                timeline.markers.append(Marker(name: card.phrase, tick: timeline.length, card: index))
                let start = timeline.length
                timeline.events += cache[card.phrase]!.audible.map { $0.shifted(by: start) }
                timeline.length += p.ticks
            }
        }
        return timeline
    }
}
extension Timeline {
    package static func audition(lane: Lane, notes: [Int]) -> Timeline {
        let events = notes.enumerated().map { voice, note in
            Event(address: Address(lane, 0, 0, voice), note: note, velocity: 82, tick: 0, duration: 480)
        }
        return Timeline(events: events, length: 960, markers: [], phraseTicks: 960)
    }
}
