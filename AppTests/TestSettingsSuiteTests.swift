import Foundation
import Testing

// #115: a test's own settings suite must have a fixed name. `removePersistentDomain` empties a
// suite but macOS keeps its file in ~/Library/Preferences, so a name with a UUID in it left a
// new empty file on every run (4,971 of them). A fixed name per test reuses one file.

@Test func settingsSuitesHaveFixedNames() throws {
    let thisFile = URL(fileURLWithPath: #filePath)
    let files = try FileManager.default.contentsOfDirectory(
        at: thisFile.deletingLastPathComponent(), includingPropertiesForKeys: nil
    )
    .filter { $0.pathExtension == "swift" && $0.lastPathComponent != thisFile.lastPathComponent }
    #expect(!files.isEmpty)
    var offenders: [String] = []
    for file in files {
        let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
        for (index, line) in lines.enumerated()
            where line.contains("liner.tests.") && line.contains("UUID")
        {
            offenders.append("\(file.lastPathComponent):\(index + 1)")
        }
    }
    #expect(offenders.isEmpty, "settings suites named with a UUID: \(offenders)")
}
