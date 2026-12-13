// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Vesper",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Vesper", targets: ["Vesper"])],
    targets: [
        .target(name: "Composition"),
        .target(
            name: "StudioAudio", publicHeadersPath: "include",
            cxxSettings: [.headerSearchPath("SDK")],
            linkerSettings: [
                .linkedFramework("AudioToolbox"), .linkedFramework("CoreAudio"), .linkedFramework("AudioUnit"),
            ]),
        .target(name: "StudioHost", dependencies: ["Composition", "StudioAudio"]),
        .executableTarget(name: "Vesper", dependencies: ["Composition", "StudioHost"]),
        .executableTarget(name: "Lab", dependencies: ["Composition", "StudioHost", "StudioAudio"]),
        .testTarget(name: "VesperTests", dependencies: ["Composition", "StudioHost", "StudioAudio"]),
    ],
    swiftLanguageModes: [.v6],
    cxxLanguageStandard: .cxx20
)
