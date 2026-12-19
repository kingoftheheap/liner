// swift-tools-version: 6.0
import Foundation
import PackageDescription

// TagLib is vendored outside the package (repo-root Vendor/, via scripts/bootstrap.sh).
// SwiftPM rejects headerSearchPath/linker paths that escape the package directory,
// so we hand clang/ld absolute paths computed from this manifest's own location.
// (The app target also gets these via project.yml for the xcodebuild link path.)
let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let taglibInclude = "\(packageDir)/../../Vendor/taglib/include"
let taglibLib = "\(packageDir)/../../Vendor/taglib/lib"

let package = Package(
    name: "Core",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "TagKit", targets: ["TagKit"]),
        .library(name: "MetaCore", targets: ["MetaCore"]),
        .library(name: "TagSources", targets: ["TagSources"]),
        .library(name: "AudioSplit", targets: ["AudioSplit"]),
    ],
    targets: [
        // C facade over TagLib (C++17). Needs the vendored TagLib headers to compile
        // and libtag/libz to link; both are supplied as absolute paths above.
        .target(
            name: "TagKitC",
            cxxSettings: [.unsafeFlags(["-I\(taglibInclude)"])],
            linkerSettings: [
                .unsafeFlags(["-L\(taglibLib)"]),
                .linkedLibrary("tag"),
                .linkedLibrary("z"),
            ]
        ),

        // Swift-safe wrapper over TagKitC — the tag engine surface. Depends on
        // MetaCore to vend portable Sendable snapshots (TrackTags / LoadedTrack).
        .target(name: "TagKit", dependencies: ["TagKitC", "MetaCore"]),

        // PORTABLE logic: models, pattern engine, actions. Foundation only.
        .target(name: "MetaCore"),

        // Discogs / MusicBrainz clients + the TagSource protocol (M7).
        .target(name: "TagSources", dependencies: ["MetaCore"]),

        // Mac-only: copies compressed audio packets into new files (#61).
        .target(name: "AudioSplit", dependencies: ["MetaCore"]),

        .testTarget(name: "AudioSplitTests", dependencies: ["AudioSplit"]),
        .testTarget(name: "MetaCoreTests", dependencies: ["MetaCore"]),
        // Mac-only: links TagLib and exercises real fixture files.
        .testTarget(name: "TagKitTests", dependencies: ["TagKit"]),
        .testTarget(
            name: "TagSourcesTests", dependencies: ["TagSources"],
            resources: [.copy("Fixtures")]
        ),
    ],
    cxxLanguageStandard: .cxx17
)
