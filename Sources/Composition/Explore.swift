import Foundation

/// A selection contains at least one position. Its hull is used only for contextual playback.
package struct Positions: RandomAccessCollection, Equatable, Sendable {
    private let items: [Int]
    package init(_ range: ClosedRange<Int>) { items = Array(range) }
    package init(_ index: Int) { items = [index] }
    package init(_ positions: [Int]) {
        precondition(!positions.isEmpty)
        items = Array(Set(positions)).sorted()
    }
    package var startIndex: Int { items.startIndex }
    package var endIndex: Int { items.endIndex }
    package subscript(_ index: Int) -> Int { items[index] }
    package var lowerBound: Int { items[0] }
    package var upperBound: Int { items.last! }
    package var hull: ClosedRange<Int> { lowerBound...upperBound }
    package var isContiguous: Bool { count == hull.count }
    package func toggling(_ position: Int) -> Positions {
        if !contains(position) { return Positions(items + [position]) }
        return count == 1 ? self : Positions(items.filter { $0 != position })
    }
    package var label: String {
        var ranges: [String] = []
        var first = lowerBound
        var last = first
        for position in items.dropFirst() + [upperBound + 2] {
            if position > last + 1 {
                ranges.append(first == last ? "\(first+1)" : "\(first+1)–\(last+1)")
                first = position
            }
            last = position
        }
        return ranges.joined(separator: ", ")
    }
}
package struct Scope: Equatable, Sendable {
    package var id: String
    package var bars: Positions
    package var lanes: [Lane]
    package var steps: Positions?
    package init(_ id: String, _ bars: ClosedRange<Int>, lanes: [Lane] = [], steps: ClosedRange<Int>? = nil) {
        self.init(id, Positions(bars), lanes: lanes, steps: steps.map(Positions.init))
    }
    package init(_ id: String, _ bars: Positions, lanes: [Lane] = [], steps: Positions? = nil) {
        self.id = id; self.bars = bars; self.lanes = lanes; self.steps = steps
    }
    package var isHarmony: Bool { lanes.isEmpty }
    package var title: String { title(in: nil) }
    package func title(in project: Project?) -> String {
        var part = lanes.count > 1 ? "Drums" : lanes.first?.kind.rawValue ?? "Harmony"
        if let project, let lane = lanes.first {
            let name = project[strip: lane.track].name
            if lane.isDrum && lanes.count == 1 {
                if name != Role.drums.rawValue { part = name + " · " + part }
            } else {
                part = name
            }
        }
        let bar = (bars.count > 1 ? "Bars " : "Bar ") + bars.label
        let step = steps.map { ($0.count > 1 ? "  /  Steps " : "  /  Step ") + $0.label } ?? ""
        return "\(id)  /  \(part)  /  \(bar)" + step
    }
}
package struct Candidate: Sendable, Identifiable {
    package var revision: UInt64
    package var scope: Scope
    package var dimension: EditDimension
    package var bank: Int
    package var id: Int
    package var patch: Phrase
    package var title: String
    package var summary: String
    package var resolved: Resolution
    package var fingerprint: UInt64
}
package struct Bank: Sendable {
    package var candidates: [Candidate] = []
    package var explanation = ""
    package init() {}
    package subscript(_ slot: Int) -> Candidate? { candidates.first { $0.id == slot } }
}

package struct Explorer: Sendable {
    package let snapshot: Project
    package let scope: Scope
    package let dimension: EditDimension
    package let revision: UInt64
    package let original: Resolution
    package var generator: Generator = .explore
    private var reference: Resolver
    package init(
        _ p: Project, _ scope: Scope, _ dimension: EditDimension, revision: UInt64 = 0, cache: Resolver = Resolver()
    ) {
        self.snapshot = p; self.scope = scope; self.dimension = dimension; self.revision = revision
        var resolver = cache
        original = resolver.resolve(p, scope.id)
        reference = resolver
    }
    package func generate(bank: Int = 0, amount: Int = 100, excluding: Set<UInt64> = []) -> Bank {
        var result = Bank()
        guard amount > 0 else {
            result.explanation = "Variation is at zero. Raise it to hear alternatives."; return result
        }
        var seen = excluding
        seen.insert(original.fingerprint)
        var resolver = reference
        let changes = scope.isHarmony ? harmony(bank, amount) : parts(bank, amount)
        for (patch, title, summary) in changes {
            if Task.isCancelled || result.candidates.count == 8 { break }
            var p = snapshot
            p.phrases[scope.id] = patch
            let r = resolver.resolve(p, scope.id)
            let key = r.fingerprint
            guard seen.insert(key).inserted else { continue }
            let label = scope.isHarmony ? (title, summary) : describe(r, title, summary)
            result.candidates.append(
                Candidate(
                    revision: revision, scope: scope, dimension: dimension, bank: bank,
                    id: result.candidates.count + 1, patch: patch, title: label.0, summary: label.1, resolved: r,
                    fingerprint: key))
        }
        if result.candidates.count < 8 {
            let pinned =
                scope.lanes.contains { lane in
                    scope.bars.contains { b in
                        let c = original.phrase[lane, b]
                        return c.locked(dimension) || c.cells.values.contains(where: \.pinned)
                    }
                } || (scope.isHarmony && scope.bars.contains { original.chords[$0].locked })
            let follows = scope.lanes.contains { (original.phrase[$0].rhythm ?? .none) != .none }
            if pinned {
                result.explanation = "\(dimension.rawValue) locks or pinned steps limit the available changes."
            } else if follows && dimension == .rhythm {
                result.explanation = "The live rhythm link limits these changes. Unlink to edit the authored steps."
            } else if !scope.isHarmony && dimension != .rhythm
                && scope.lanes.allSatisfy({ lane in scope.bars.allSatisfy { original[lane, $0].hits.isEmpty } })
            {
                result.explanation = "There are no onsets here. Choose a starting pattern first."
            } else {
                result.explanation = "No other distinct choices fit this selection and amount."
            }
        }
        return result
    }

    func rng(_ bank: Int, _ index: Int = 0, _ lane: Lane? = nil, _ bar: Int = 0) -> SplitMix {
        SplitMix(
            snapshot.seed, original.phrase.lineage, lane?.key ?? "Harmony", String(bar), dimension.rawValue,
            String(bank), String(index), generator.rawValue)
    }
    typealias Option = (Phrase, String, String)
    private func harmony(_ bank: Int, _ amount: Int) -> [Option] {
        var gen = rng(bank)
        let eligible = gen.shuffle(scope.bars.filter { !original.chords[$0].locked })
        guard !eligible.isEmpty else { return [] }
        let chosen = eligible.prefix((eligible.count * amount + 99) / 100)
        let single = scope.bars.count == 1
        let b = scope.bars.lowerBound
        let available = single && dimension == .harmony && generator == .explore ? chordChoices(b, bank) : []
        var result: [Option] = []
        for index in 0..<32 {
            var local = snapshot.phrases[scope.id]!
            for bar in chosen {
                let current = original.chords[bar]
                var h = local.harmony[bar] ?? Harmony()
                if dimension == .voicing && generator != .explore {
                    let previous = original.chords[(bar + snapshot.length - 1) % snapshot.length].voicing
                    let c = voicing(current, after: previous, choice: index + bank * 8)
                    h.inversion = c.inversion; h.spread = c.spread; h.auto = false
                    h.setOctave(c.root / 12 - 1)
                } else if dimension == .voicing {
                    let count = current.quality.intervals.count
                    let option = (index + 1 + bank * 8 + current.inversion) % (count * 6)
                    h.inversion = option % count
                    h.auto = false
                    h.spread = (option / count) % 2 != 0
                    let target = (current.root + [0, 12, -12][option / (2 * count)]).chordRoot
                    if target != original.phrase.chord(bar).root { h.setOctave(target / 12 - 1) }
                } else if generator != .explore || (!single && bank >= 2) {
                    let c = harmonize(scope.bars.firstIndex(of: bar)!, index: index, bank: bank)
                    h.root = c.root; h.quality = c.quality; h.rootOctave = nil
                } else if single {
                    guard index < available.count else { continue }
                    let c = available[index]
                    h.quality = c.quality; h.root = c.root; h.rootOctave = nil
                    if c.root == 45 && c.quality == .seventh && isReferenceBar(b, bank) {
                        h.inversion = 0; h.spread = false; h.auto = false
                    }
                } else {
                    let c = progression(scope.bars.firstIndex(of: bar)!, index, bank)
                    h.root = c.root; h.quality = c.quality; h.rootOctave = nil
                }
                local.harmony[bar] = h
            }
            var p = snapshot; p.phrases[scope.id] = local
            let changed = p.inherited(scope.id)
            let first = changed.chord(b)
            let title: String, summary: String
            if dimension == .voicing {
                title = first.voicing.map(\.noteName).joined(separator: " ")
                summary =
                    "\(first.inversion == 0 ? "Root" : "Inv. \(first.inversion)") · \(first.spread ? "Spread" : "Close")"
            } else if single {
                guard generator != .explore || index < available.count else { break }
                title = first.name
                let next = original.chords[(b + 1) % snapshot.length]
                if first.quality == .seventh && (first.root - next.root).pc == 7 {
                    summary = "Strong return to \(next.root.tone)\(next.quality == .min9 ? "m" : next.quality.suffix)"
                } else {
                    let common = Set(first.pitchClasses).intersection(next.pitchClasses).count
                    if first.pitchClasses.contains(where: { !snapshot.scale.contains($0) }) {
                        summary = "Borrowed · into \(next.name)"
                    } else if common == 0 {
                        summary = "Contrast into \(next.name)"
                    } else {
                        summary = "\(common) shared with \(next.name)"
                    }
                }
            } else {
                title = scope.bars.prefix(4).map { changed.chord($0).name }.joined(separator: "  ")
                summary =
                    scope.bars.count > 4
                    ? scope.bars.dropFirst(4).map { changed.chord($0).name }.joined(separator: "  ")
                    : "Resolves to \(changed.chord((scope.bars.upperBound+1)%snapshot.length).name)"
            }
            result.append((local, title, summary))
        }
        return result
    }
    private func isReferenceBar(_ b: Int, _ bank: Int) -> Bool {
        bank == 0 && b == 3 && snapshot.length == 4 && snapshot.tonic == 2 && snapshot.mode == .minor
            && original.chords[3].name == "C7"
    }
    private func chordChoices(_ b: Int, _ bank: Int) -> [Chord] {
        if isReferenceBar(b, bank) {
            return [
                Chord(45, .seventh), Chord(48, .maj7), Chord(46, .maj7), Chord(43, .min7), Chord(45, .min7),
                Chord(52, .diminished), Chord(53, .major), Chord(50, .minor),
            ]
        }
        let before = original.chords[(b + snapshot.length - 1) % snapshot.length]
        let after = original.chords[(b + 1) % snapshot.length]
        let originalRoot = original.chords[b].root
        func root(_ pc: Int) -> Int { (originalRoot + (pc - originalRoot + 6).pc - 6).chordRoot }
        var all: [Chord] = []
        for (i, pc) in snapshot.scale.enumerated() {
            let majorIndex = (i + (snapshot.mode == .major ? 0 : 5)) % 7
            let q: [Quality] = [.major, .minor, .minor, .major, .major, .minor, .diminished]
            let q7: [Quality] = [.maj7, .min7, .min7, .maj7, .seventh, .min7, .diminished]
            all.append(Chord(root(pc), q[majorIndex]))
            all.append(Chord(root(pc), q7[majorIndex]))
            all.append(Chord(root(pc + 7), .seventh))
            all.append(Chord(root(pc), q[majorIndex] == .major ? .min7 : .maj7))
        }
        for offset in [1, 3, 6, 8, 10] { all.append(Chord(root(snapshot.tonic + offset), .major)) }
        func score(_ c: Chord) -> Int {
            let pcs = Set(c.pitchClasses)
            let common = pcs.intersection(before.pitchClasses).count + pcs.intersection(after.pitchClasses).count
            let dominant = (c.root - after.root).pc == 7 && c.quality == .seventh
            return common * 7 + (dominant ? 36 : 0) - Chord.motion(before.voicing, c.voicing)
                - Chord.motion(c.voicing, after.voicing)
        }
        var seen = Set<String>()
        var ranked = all.filter { seen.insert($0.name).inserted }.sorted { score($0) > score($1) }
        if bank > 0 {
            for pc in 0...11 {
                for quality in Quality.allCases {
                    let extra = Chord(root(pc), quality)
                    if seen.insert(extra.name).inserted { ranked.append(extra) }
                }
            }
            var gen = rng(bank, 0, nil, b)
            ranked = gen.shuffle(ranked)
        } else if ranked.count > 12 {
            ranked.insert(ranked.removeLast(), at: 6)
            ranked.insert(ranked.remove(at: ranked.count - 3), at: 7)
        }
        return ranked
    }
    private func progression(_ bar: Int, _ index: Int, _ bank: Int) -> Chord {
        // Negative 5 denotes a major dominant in minor.
        let minor = [
            [1, 6, 3, 7], [1, 4, 6, -5], [1, 7, 6, 7], [1, 3, 4, 6], [6, 7, 1, 1], [4, 1, 6, 7], [1, 6, 4, 7],
            [1, 7, 4, -5],
            [6, 4, 1, 3], [1, 4, 7, 3], [1, 5, 6, 3], [4, 7, 3, -5], [3, 7, 6, 4], [1, 6, 7, -5], [1, 3, 7, 4],
            [6, 3, 1, -5],
        ]
        let major = [
            [1, 5, 6, 4], [1, 3, 4, 5], [6, 4, 1, 5], [1, 4, 6, 5], [2, 5, 1, 6], [1, 6, 2, 5], [4, 5, 3, 6],
            [1, 4, 1, 5],
            [6, 5, 4, 1], [1, 2, 4, 5], [4, 1, 5, 6], [2, 4, 6, 5], [1, 3, 6, 2], [5, 4, 1, 6], [1, 5, 4, 2],
            [6, 2, 5, 1],
        ]
        let rows = snapshot.mode == .major ? major : minor
        let row = rows[(index + bank * 8) % rows.count]
        var degree = row[bar % 4]
        if bar >= 4 && bar == scope.bars.count - 1 {
            degree = abs(degree) == 5 ? 1 : (snapshot.mode == .major ? 5 : -5)
        }
        let i = abs(degree) - 1
        let pc = snapshot.scale[i]
        let majorIndex = (i + (snapshot.mode == .major ? 0 : 5)) % 7
        let quality: [Quality] = [.major, .minor, .minor, .major, .major, .minor, .diminished]
        let seventh: [Quality] = [.maj7, .min7, .min7, .maj7, .seventh, .min7, .diminished]
        let extended = (index / 16 + bank / 2) % 2 == 1
        return Chord(43 + (pc - 43).pc, degree < 0 ? .major : (extended ? seventh : quality)[majorIndex])
    }
}
