import Foundation
import Testing
@testable import MetaCore

@Test func supportedFormatsAllowlist() {
    func supported(_ path: String) -> Bool {
        SupportedFormats.isSupported(url: URL(fileURLWithPath: path))
    }
    #expect(supported("/music/song.mp3"))
    #expect(supported("/music/SONG.FLAC")) // case-insensitive
    #expect(supported("song.m4a"))
    #expect(!supported("/music/cover.jpg"))
    #expect(!supported("/music/readme")) // no extension
}

/// Builds a temp tree: two supported files + one unsupported at the root, and one
/// supported file in a subfolder.
private func makeTree() throws -> URL {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)")
    let sub = root.appendingPathComponent("disc2")
    try fm.createDirectory(at: sub, withIntermediateDirectories: true)
    try Data().write(to: root.appendingPathComponent("a.mp3"))
    try Data().write(to: root.appendingPathComponent("b.flac"))
    try Data().write(to: root.appendingPathComponent("notes.txt"))
    try Data().write(to: sub.appendingPathComponent("c.wav"))
    return root
}

@Test func scanRecursiveFindsNestedSupportedFilesOnly() throws {
    let root = try makeTree()
    defer { try? FileManager.default.removeItem(at: root) }

    let names = AudioLibraryScanner.scan(directory: root, recursive: true)
        .map(\.lastPathComponent)
    #expect(names == ["a.mp3", "b.flac", "c.wav"]) // sorted by path; notes.txt excluded
}

@Test func scanNonRecursiveSkipsSubfolders() throws {
    let root = try makeTree()
    defer { try? FileManager.default.removeItem(at: root) }

    let names = AudioLibraryScanner.scan(directory: root, recursive: false)
        .map(\.lastPathComponent)
    #expect(names == ["a.mp3", "b.flac"]) // c.wav is in a subfolder
}

@Test func expandMixesFilesAndFoldersAndDeduplicates() throws {
    let root = try makeTree()
    defer { try? FileManager.default.removeItem(at: root) }

    let drop = [
        root, // a folder
        root.appendingPathComponent("a.mp3"), // already covered by the folder
        root.appendingPathComponent("notes.txt"), // unsupported, dropped
    ]
    let names = AudioLibraryScanner.expand(drop).map(\.lastPathComponent)
    #expect(names == ["a.mp3", "b.flac", "c.wav"])
}

/// A drop counts only when it holds at least one supported audio file, directly or in a
/// dropped folder (the drop handler rejects the rest).
@Test func containsSupportedAudioChecksFilesAndFolders() throws {
    let root = try makeTree()
    defer { try? FileManager.default.removeItem(at: root) }
    let fm = FileManager.default
    let empty = root.appendingPathComponent("empty")
    try fm.createDirectory(at: empty, withIntermediateDirectories: true)
    try Data().write(to: empty.appendingPathComponent("cover.jpg"))

    #expect(AudioLibraryScanner.containsSupportedAudio([root.appendingPathComponent("a.mp3")]))
    #expect(AudioLibraryScanner.containsSupportedAudio([root])) // folder with audio
    #expect(AudioLibraryScanner
        .containsSupportedAudio([root.appendingPathComponent("disc2")])) // nested only
    #expect(!AudioLibraryScanner.containsSupportedAudio([root.appendingPathComponent("notes.txt")]))
    #expect(!AudioLibraryScanner.containsSupportedAudio([empty])) // folder without audio
    #expect(!AudioLibraryScanner.containsSupportedAudio([root.appendingPathComponent("gone.mp3")]))
    #expect(!AudioLibraryScanner.containsSupportedAudio([]))
}

/// #93: files load in Finder order: numbers by value (Chapter 2 before Chapter 10),
/// capitals mixed in with small letters, and folders compared name by name.
@Test func scanSortsLikeFinder() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    for folder in ["Disc 2", "Disc 10"] {
        try fm.createDirectory(at: root.appendingPathComponent(folder),
                               withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("\(folder)/01.mp3"))
    }
    for name in ["Chapter 10.mp3", "chapter 3.mp3", "Chapter 2.mp3", "Chapter 1.mp3"] {
        try Data().write(to: root.appendingPathComponent(name))
    }

    let paths = AudioLibraryScanner.scan(directory: root, recursive: true).map {
        $0.pathComponents.suffix(2).joined(separator: "/")
    }
    let name = root.lastPathComponent
    #expect(paths == ["\(name)/Chapter 1.mp3", "\(name)/Chapter 2.mp3", "\(name)/chapter 3.mp3",
                      "\(name)/Chapter 10.mp3", "Disc 2/01.mp3", "Disc 10/01.mp3"])
}
