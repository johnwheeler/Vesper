import Foundation
import Testing
@testable import StudioHost
@testable import Composition

private func moduleFolder(_ name: String, in root: URL, metadata: String?) throws -> URL {
    let dir = root.appending(path: name + ".vst3")
    let content = dir.appending(path: "Contents")
    try FileManager.default.createDirectory(
        at: content.appending(path: "Resources"), withIntermediateDirectories: true)
    let info = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": "test.vesper"], format: .xml, options: 0)
    try info.write(to: content.appending(path: "Info.plist"))
    try metadata?.write(to: content.appending(path: "Resources/moduleinfo.json"), atomically: true, encoding: .utf8)
    return dir
}

@Test func pluginMetadataCanEnumerateMultipleClassesWithoutLoadingCode() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = try moduleFolder(
        "Synth", in: dir,
        metadata: """
            {"Classes":[
              {"Name":"Lab Keys","Vendor":"Maker","CID":"abcdef0123456789abcdef0123456789",
               "Category":"Audio Module Class","Sub Categories":["Instrument","Synth",],},
              {"Name":"Lab Filter","Vendor":"Maker","CID":"11111111111111111111111111111111",
               "Category":"Audio Module Class","Sub Categories":["Fx","Filter"]},
              {"Name":"Editor","CID":"22222222222222222222222222222222","Category":"Component Controller Class"},
            ],}
            """)
    let bank = VSTModule.read(path)
    try #require(bank.count == 2)
    #expect(bank[0].effect == false)
    #expect(bank[0].cid == "ABCDEF0123456789ABCDEF0123456789")
    #expect(bank[1].effect == true)
    #expect(bank[0].id != bank[1].id)
    #expect(!bank[0].id.contains(dir.path))
    let lists = UnitInfo.catalog(instruments: [], effects: [], plugins: bank)
    #expect(lists.instruments.map(\.shortName) == ["Lab Keys"])
    #expect(lists.effects.map(\.shortName) == ["Lab Filter"])
    var p = Project.rackFixture
    p.rack[1].sound = lists.instruments[0].sound
    p.rack[1].effects = [Insert(plugin: lists.effects[0].sound)]
    let restored = try ProjectFile.decode(ProjectFile.encode(p))
    #expect(restored == p && restored.plugins.values.allSatisfy(\.isVST))
}

@Test func untaggedBundlesUseOnlyUnambiguousNameMatches() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try moduleFolder("Test-Keys", in: dir, metadata: nil)
    let b = try moduleFolder("Test-Echo", in: dir, metadata: "not a manifest")
    let c = try moduleFolder("Unknown", in: dir, metadata: nil)
    let values = [a, b, c].flatMap(VSTModule.read)
    #expect(Set(values.map(\.id)).count == 3)
    let lists = UnitInfo.catalog(
        instruments: [UnitInfo(kind: 1, code: 2, maker: 3, name: "Example: Test Keys")],
        effects: [UnitInfo(kind: 4, code: 5, maker: 6, name: "Other: Test Echo")], plugins: values)
    #expect(lists.instruments.filter(\.isVST).map(\.shortName) == ["Test-Keys", "Unknown"])
    #expect(lists.effects.filter(\.isVST).map(\.shortName) == ["Test-Echo", "Unknown"])
    #expect(lists.effects.filter(\.unclassified).count == 1)
}

@MainActor @Test func missingVST3SlotsRetainOpaqueStateAndStaySilent() async throws {
    let audio = Audio()
    let rack = Rack(audio)
    defer { rack.clear() }
    var p = Project.fourBarFixture
    let absent = Sound(
        id: "vst3:nonexistent:00000000000000000000000000000000", name: "Unavailable", state: Data([4, 7, 1]))
    p[strip: .lead].sound = absent
    let fx = Insert(plugin: absent)
    p.masterEffects = [fx]
    let failures = try await rack.apply(p)
    #expect(failures.keys.contains(.instrument(Track.lead.id)))
    #expect(failures.keys.contains(.effect(fx.id)))
    #expect(!rack.available(.lead))
    audio.submit(Prepared(.phrase(p.resolve()), tempo: p.tempo), request: 1, at: 0)
    for _ in 0..<8 { _ = audio.render(256) }
    #expect(audio.meter(Track.lead.id) == 0 && audio.meter(Bus.master.slot) == 0)
    try rack.store(in: &p)
    #expect(p[strip: .lead].sound == absent && p.masterEffects[0].plugin == absent)
    #expect(audio.status.renderErrors == 0)
}
