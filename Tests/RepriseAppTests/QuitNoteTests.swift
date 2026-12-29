import Foundation
import RepriseMac
import Testing
@testable import RepriseApp

/// What one run of Reprise tells the next about hidden windows.
struct QuitNoteTests {
    private let window = HiddenWindow(pid: 10, started: 1234.5678901, number: 77)

    private func folder(_ body: (QuitNote, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(QuitNote(directory: directory), directory.appendingPathComponent(QuitNote.name))
    }

    @Test func theNoteIsPrivateAndReadOnce() throws {
        try folder { note, file in
            note.write([window])
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
            let text = try String(contentsOf: file, encoding: .utf8)
            let content = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            #expect(Set(content.keys) == ["version", "written", "windows"])
            #expect((content["windows"] as? [[String: Any]])?.map { Set($0.keys) } == [["pid", "started", "number"]])
            #expect(note.take() == [window])
            #expect(!FileManager.default.fileExists(atPath: file.path))
            #expect(note.take().isEmpty)
        }
    }

    @Test func aLaterQuitReplacesTheNote() throws {
        try folder { note, file in
            note.write([window])
            note.write([])
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test func anOldFutureOrDamagedNoteGivesNothingAndIsDeleted() throws {
        try folder { note, file in
            let now = Date()
            for (offset, count) in [(0, 1), (QuitNote.lifetime, 1), (QuitNote.lifetime + 1, 0), (-1, 0)] {
                note.write([window], now: now)
                #expect(note.take(now: now + offset).count == count)
                #expect(!FileManager.default.fileExists(atPath: file.path))
            }
            for text in ["", "{}", "[1]", String(repeating: " ", count: 70_000)] {
                try Data(text.utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                #expect(note.take().isEmpty)
                #expect(!FileManager.default.fileExists(atPath: file.path))
            }
        }
    }

    @Test func aNoteOthersCanReadOrALinkIsRefused() throws {
        try folder { note, file in
            note.write([window])
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            #expect(note.take().isEmpty)
            note.write([window])
            let real = file.deletingLastPathComponent().appendingPathComponent("real")
            try FileManager.default.moveItem(at: file, to: real)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: real)
            #expect(note.take().isEmpty)
            #expect(FileManager.default.fileExists(atPath: real.path))
        }
    }

    @Test func whatTheUserTurnsToStaysInView() {
        let visit = UUID(), start = ContinuousClock.now
        let other = HiddenWindow(pid: 20, started: 1, number: 78)
        var left = Leftovers([window, other], visit: visit, front: 10, now: start)
        // Returning to the app that was in front, for example when Krans closes.
        left.activated(10)
        #expect(left.remaining(visit: visit, now: start) == [window, other])
        #expect(left.remaining(visit: UUID(), now: start).isEmpty)
        #expect(left.remaining(visit: visit, now: start + .seconds(QuitNote.lifetime)).isEmpty)
        left.activated(20)
        #expect(left.remaining(visit: visit, now: start) == [window])
        left.activated(10)
        #expect(left.remaining(visit: visit, now: start).isEmpty)
        var inside = Leftovers([window, other], visit: visit, front: 10, now: start)
        inside.focusChanged(in: 10)
        #expect(inside.remaining(visit: visit, now: start) == [other])
    }

    @Test func onlyAppsLinkedHereWaitForTheSavedLinks() {
        let visit = UUID(), other = HiddenWindow(pid: 20, started: 1, number: 78)
        let third = HiddenWindow(pid: 30, started: 1, number: 79)
        var left = Leftovers([window, other, third], visit: visit, front: nil)
        left.activated(30)
        let elsewhere = left.takeEarly(held: [], visit: UUID())
        #expect(elsewhere.isEmpty && left.remaining(visit: visit) == [window, other])
        let early = left.takeEarly(held: [10], visit: visit)
        #expect(early == [other])
        #expect(left.remaining(visit: visit) == [window])
    }
}
