import AppKit
import Foundation
import Composition
import StudioAudio
import SwiftUI

/// Only metadata is read during discovery. A file cannot request loading code
/// from an arbitrary path. Its identity must resolve in a local VST3 directory.
struct VSTModule: Hashable, Sendable {
    let url: URL
    let identity: String
    let cid: String
    let name: String
    let effect: Bool?
    var id: String { "vst3:\(identity):\(cid)" }
    private struct Description: Decodable {
        let classes: [Entry]
        enum CodingKeys: String, CodingKey { case classes = "Classes" }
        struct Entry: Decodable {
            let name: String
            let vendor: String?
            let category: String
            let cid: String
            let types: [String]?
            enum CodingKeys: String, CodingKey {
                case name = "Name", vendor = "Vendor", category = "Category", cid = "CID", types = "Sub Categories"
            }
        }
    }
    static func read(_ url: URL) -> [Self] {
        let infoURL = url.appending(path: "Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return [] }
        let base = url.deletingPathExtension().lastPathComponent
        let key = (info["CFBundleIdentifier"] as? String) ?? base
        let identity = Data((key + "/" + base).utf8).base64EncodedString()
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        if let data = try? Data(contentsOf: url.appending(path: "Contents/Resources/moduleinfo.json")),
            let metadata = try? decoder.decode(Description.self, from: data)
        {
            let items = metadata.classes.compactMap { entry -> VSTModule? in
                guard entry.category == "Audio Module Class", entry.cid.count == 32,
                    entry.cid.allSatisfy(\.isHexDigit)
                else { return nil }
                let vendor = entry.vendor?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let label = vendor.isEmpty ? entry.name : vendor + ": " + entry.name
                let fx = entry.types.flatMap { $0.isEmpty ? nil : !$0.contains("Instrument") }
                return VSTModule(url: url, identity: identity, cid: entry.cid.uppercased(), name: label, effect: fx)
            }
            if !items.isEmpty { return items }
        }
        // Older bundles often omit metadata. Their class is checked at load time.
        return [VSTModule(url: url, identity: identity, cid: "", name: base, effect: nil)]
    }
    static func installed() -> [Self] {
        let fs = FileManager.default
        let roots = fs.urls(for: .libraryDirectory, in: [.userDomainMask, .localDomainMask])
        var seen = Set<String>()
        var result: [Self] = []
        for root in roots {
            let folder = root.appending(path: "Audio/Plug-Ins/VST3")
            guard
                let files = fs.enumerator(
                    at: folder, includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { continue }
            for case let url as URL in files where url.pathExtension.lowercased() == "vst3" {
                files.skipDescendants()
                for item in read(url) where seen.insert(item.id).inserted { result.append(item) }
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
struct VSTIssue: LocalizedError {
    let name: String
    let code: Int32
    let effect: Bool
    var errorDescription: String? {
        switch code {
        case 1: "Couldn’t load \(name). Check its native Mac installation and license."
        case 2: "\(name) has no matching VST3 \(effect ? "effect" : "instrument") for this slot."
        case 4: "\(name) doesn’t support the stereo audio format required here."
        default: "Couldn’t initialize the VST3 plug-in \(name)."
        }
    }
}

package struct VSTParameter: Identifiable, Sendable {
    package var id: Int
    package var name: String
    package var value: Double
}
package final class VSTInstance {
    let raw: OpaquePointer
    package let name: String
    @MainActor package private(set) var hasNativeEditor = false
    @MainActor init(_ module: VSTModule, sound: Sound, effect: Bool) throws {
        name = sound.name
        var issue: Int32 = 0
        guard let ptr = VSPluginCreate(module.url.path, module.cid, effect, &issue) else {
            throw VSTIssue(name: sound.name, code: issue, effect: effect)
        }
        if let bytes = sound.state, !bytes.withUnsafeBytes({ VSPluginLoad(ptr, $0.baseAddress, Int64($0.count)) }) {
            VSPluginDestroy(ptr)
            throw UnitFailure.state(sound.name)
        }
        raw = ptr
    }
    deinit { VSPluginDestroy(raw) }
    func save() throws -> Data {
        var buffer: UnsafeMutableRawPointer?
        var size: Int64 = 0
        guard VSPluginSave(raw, &buffer, &size), let buffer else { throw UnitFailure.state(name) }
        return Data(bytesNoCopy: buffer, count: Int(size), deallocator: .free)
    }
    @MainActor package func parameter(_ index: Int) -> VSTParameter? {
        var title = [UInt16](repeating: 0, count: 128)
        var value = 0.0
        guard VSPluginParameter(raw, Int32(index), &title, &value) else { return nil }
        let name = String(decoding: title.prefix(while: { $0 != 0 }), as: UTF16.self)
        return VSTParameter(id: index, name: name, value: value)
    }
    @MainActor package var parameters: [VSTParameter] {
        (0..<Int(VSPluginParameterCount(raw))).compactMap { parameter($0) }
    }
    @MainActor package func setParameter(_ id: Int, value: Double) -> Bool {
        VSPluginSetParameter(raw, Int32(id), value)
    }
    @MainActor func editor() -> NSViewController {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 440))
        let holder = NSViewController()
        holder.view = view
        let pointer = Unmanaged.passUnretained(view).toOpaque()
        let opened = VSPluginView(raw, pointer) { ptr, width, height in
            guard let ptr, Thread.isMainThread, width > 0, height > 0 else { return }
            MainActor.assumeIsolated {
                let view = Unmanaged<NSView>.fromOpaque(ptr).takeUnretainedValue()
                let size = NSSize(width: Int(width), height: Int(height))
                if let window = view.window { window.setContentSize(size) } else { view.setFrameSize(size) }
            }
        }
        hasNativeEditor = opened
        if opened { return holder }
        return NSHostingController(rootView: ParameterEditor(instance: self, options: parameters))
    }
}

private struct ParameterEditor: View {
    let instance: VSTInstance
    @State var options: [VSTParameter]
    @State private var search = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(instance.name).font(.headline)
            TextField("Search parameters", text: $search).textFieldStyle(.roundedBorder)
            if options.isEmpty { Text("This plug-in has no editable parameters.") }
            ScrollView {
                LazyVStack {
                    ForEach($options) { $parameter in
                        if search.isEmpty || parameter.name.localizedCaseInsensitiveContains(search) {
                            HStack {
                                Text(parameter.name).lineLimit(1).frame(width: 188, alignment: .leading)
                                Slider(value: $parameter.value, in: 0...1)
                                Text(parameter.value, format: .number.precision(.fractionLength(3))).monospacedDigit()
                            }.onChange(of: parameter.value) { _, v in
                                _ = instance.setParameter(parameter.id, value: v)
                            }
                        }
                    }
                }
            }
        }.padding(20).frame(width: 520, height: 440)
    }
}
