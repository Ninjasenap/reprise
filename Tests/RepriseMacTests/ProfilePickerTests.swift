import Foundation
@testable import RepriseMac
import Testing

/// Synthetic directories in a temporary folder. The real Edge folder is never consulted.
struct ProfilePickerTests {
    private let files = FileManager.default

    /// A physical temporary path, since the scan refuses the system /var alias.
    private func withRoot(_ test: (URL) throws -> Void) throws {
        let path = files.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let root = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        try test(root)
    }

    private func make(_ names: [String], in root: URL) throws {
        for name in names {
            try files.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: false)
        }
    }

    @Test func listsOnlyExactDirectoriesInNumericOrder() throws {
        try withRoot { root in
            try make(["Profile 10", "Profile 2", "Default", "profile 3", "Profile 04", "Profile 5 copy",
                      "Guest Profile", "System Profile", "Crashpad"], in: root)
            try Data().write(to: root.appendingPathComponent("Profile 6"))
            #expect(try ProfilePicker.scan(in: root).map(\.name) == ["Default", "Profile 2", "Profile 10"])
        }
    }

    @Test func skipsLinkedProfilesAndRefusesLinkedRoot() throws {
        try withRoot { root in
            let real = root.appendingPathComponent("real", isDirectory: true)
            try make(["real"], in: root)
            try make(["Profile 1"], in: real)
            try files.createSymbolicLink(at: real.appendingPathComponent("Profile 2"),
                                         withDestinationURL: real.appendingPathComponent("Profile 1"))
            #expect(try ProfilePicker.scan(in: real).map(\.name) == ["Profile 1"])

            let alias = root.appendingPathComponent("alias")
            try files.createSymbolicLink(at: alias, withDestinationURL: real)
            #expect(throws: ProfilePicker.Failure.unreadable) { try ProfilePicker.scan(in: alias) }
        }
    }

    @Test func reportsMissingRootAndExceededLimits() throws {
        try withRoot { root in
            #expect(throws: ProfilePicker.Failure.missing) {
                try ProfilePicker.scan(in: root.appendingPathComponent("absent"))
            }
            #expect(try ProfilePicker.scan(in: root).isEmpty)
            try make(["Profile 1", "Profile 2"], in: root)
            #expect(throws: ProfilePicker.Failure.tooMany) { try ProfilePicker.scan(in: root, maximumEntries: 1) }
            #expect(throws: ProfilePicker.Failure.tooMany) { try ProfilePicker.scan(in: root, maximumDirectories: 1) }
            #expect(try ProfilePicker.scan(in: root, maximumDirectories: 2).count == 2)
        }
    }

    @Test func confirmationRejectsADirectoryRemovedAfterTheScan() throws {
        try withRoot { root in
            try make(["Profile 1"], in: root)
            let directory = try #require(try ProfilePicker.scan(in: root).first)
            try ProfilePicker.confirm(directory, in: root)
            try files.removeItem(at: root.appendingPathComponent(directory.name))
            #expect(throws: ProfilePicker.Failure.gone) { try ProfilePicker.confirm(directory, in: root) }
        }
    }
}
