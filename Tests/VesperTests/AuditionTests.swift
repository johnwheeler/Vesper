import Testing
@testable import Composition

@Test func referenceChoices() {
    let p = Project.fourBarFixture
    let explorer = Explorer(p, Scope("A", 3...3), .harmony)
    let bank = explorer.generate()
    #expect(bank.candidates.map(\.title) == ["A7", "Cmaj7", "B♭maj7", "Gm7", "Am7", "Edim", "F", "Dm"])
    #expect(bank[1]?.summary == "Strong return to Dm")
    #expect(bank[1]?.resolved[.bass, 3].hits.first?.notes == [33])
    #expect(Set(bank.candidates.map(\.fingerprint)).count == 8)
    #expect(explorer.generate(amount: 0).candidates.isEmpty)
    #expect(explorer.generate(bank: 1).candidates.map(\.fingerprint) != bank.candidates.map(\.fingerprint))
}

@Test func progressionBankAndLocks() {
    for mode in Mode.allCases {
        var p = Project(length: 8, mode: mode, seed: 123)
        let bank = Explorer(p, Scope("A", p.bars), .harmony).generate()
        #expect(bank.candidates.count == 8)
        for c in bank.candidates {
            #expect(c.resolved.chords[3].name != c.resolved.chords[7].name)
        }
        if mode == .minor {
            #expect(bank[1]?.resolved.chords.prefix(4).map(\.name) == ["Dm", "B♭", "F", "C"])
            #expect(bank[2]?.resolved.chords.prefix(4).map(\.name) == ["Dm", "Gm", "B♭", "A"])
        } else {
            #expect(bank[1]?.resolved.chords.prefix(4).map(\.name) == ["D", "A", "Bm", "G"])
            #expect(bank[2]?.resolved.chords.prefix(4).map(\.name) == ["D", "F♯m", "G", "A"])
        }
        p.lock(Scope("A", 1...1), .harmony, true)
        let locked = Explorer(p, Scope("A", p.bars), .harmony).generate()
        #expect(locked.candidates.allSatisfy { $0.resolved.chords[1] == p.resolve().chords[1] })
    }
}
@Test func singleDimensionInvariants() {
    var p = Project.fourBarFixture
    let scope = Scope("A", p.bars, lanes: [.lead])
    p.lock(scope, .expression, true)
    let original = p.resolve()
    var x = Explorer(p, scope, .pitch)
    for option in x.generate(amount: 25).candidates {
        let before = original.parts[.lead]!.flatMap(\.hits)
        let after = option.resolved.parts[.lead]!.flatMap(\.hits)
        #expect(zip(before, after).filter { $0.notes != $1.notes }.count <= 5)
        #expect(before.map(\.expression) == after.map(\.expression))
    }
    p.lock(scope, .expression, false); p.expireHolds()
    p.lock(scope, .pitch, true)
    x = Explorer(p, scope, .expression)
    for option in x.generate().candidates {
        #expect(
            original.parts[.lead]!.flatMap(\.hits).map(\.notes)
                == option.resolved.parts[.lead]!.flatMap(\.hits).map(\.notes))
        #expect(original.parts[.lead]!.map(\.mask) == option.resolved.parts[.lead]!.map(\.mask))
    }
}
