import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

/// The record of linked windows. Invented numbers and a folder of its own only.
struct LinkRecordTests {
    private let here = UUID(), there = UUID()

    private func entry(_ number: UInt32, pid: Int32 = 10) -> HiddenWindow { HiddenWindow(pid: pid, started: 1.25, number: number) }

    private func link(_ number: UInt32, pid: Int32 = 10, to workspaces: Set<UUID>? = nil) -> NotedLink {
        NotedLink(window: entry(number, pid: pid), plan: .init(workspaces: workspaces ?? [there], zones: [:]))
    }

    private func folder(_ body: (LinkRecord, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(LinkRecord(directory: directory), directory.appendingPathComponent(LinkRecord.name))
    }

    /// Unlike the note from a quit, the record has no time limit and is not used up by a start.
    @Test func theRecordIsPrivateAndStaysWhenRead() throws {
        let zone = try #require(SharedZone(display: UUID().uuidString, template: .preset(.thirds), index: 1, fixed: true))
        let plan = RestoreRules.Plan(workspaces: [here, there], zones: [there: zone])
        try folder { record, file in
            #expect(record.read().isEmpty)
            #expect(record.write([NotedLink(window: entry(1), plan: plan), link(2)]))
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
            #expect(mode?.int16Value == 0o600)
            for _ in 0..<2 {
                let found = record.read()
                #expect(found.map(\.window) == [entry(1), entry(2)] && found.first?.plan == plan)
            }
            // No app and no window title. The only name is that of a zone's layout, as in the saved links.
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("title") && !text.contains("bundle") && !text.contains("app"))
            #expect(text.components(separatedBy: "\"name\"").count == 2)
            #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == [LinkRecord.name])
        }
    }

    @Test func aLaterWriteReplacesTheRecordAndNoLinksRemoveIt() throws {
        try folder { record, file in
            #expect(record.write([link(1), link(2)]))
            #expect(record.write([link(3)]))
            #expect(record.read().map(\.window) == [entry(3)])
            #expect(record.write([]))
            #expect(!FileManager.default.fileExists(atPath: file.path) && record.read().isEmpty)
        }
    }

    /// An earlier build that is used in between keeps no record, but writes its note when it quits. What it linked
    /// and unlinked is then unknown, so the record is not used.
    @Test func aRecordFromBeforeTheLastQuitIsRemovedUnread() throws {
        try folder { record, file in
            #expect(record.write([link(1)], now: Date(timeIntervalSinceReferenceDate: 1000)))
            // This build writes its note first and the record after it. Without a note nothing speaks against it.
            #expect(record.read(note: 999).count == 1 && record.read(note: 1000).count == 1 && record.read().count == 1)
            #expect(record.read(note: 1000.5).isEmpty)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    /// An old record must never outlive a write that failed, since its links may no longer hold.
    @Test func aListThatIsTooLongLeavesNoRecord() throws {
        try folder { record, file in
            #expect(record.write([link(1)]))
            #expect(!record.write((0...UInt32(LinkRecord.most)).map { link($0) }))
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test func aRecordThatOthersCanReadOrALinkOrDamageGivesNothing() throws {
        try folder { record, file in
            #expect(record.write([link(1)]))
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            #expect(record.read().isEmpty)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            #expect(record.read().count == 1)
            // A link to a file elsewhere is never followed, for reading or for writing.
            let other = file.deletingLastPathComponent().appendingPathComponent("elsewhere")
            try FileManager.default.moveItem(at: file, to: other)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
            #expect(record.read().isEmpty)
            #expect(record.write([link(2)]) && record.read().map(\.window) == [entry(2)])
            #expect(try Data(contentsOf: other) != Data(contentsOf: file))
            for text in ["{", #"{"version":2,"links":[]}"#, #"{"version":1}"#] {
                try Data(text.utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                #expect(record.read().isEmpty)
            }
        }
    }

    /// The quit a moment ago knows best. Windows of apps that have ended are dropped.
    @Test func aStartWorksFromTheNoteFirstAndThenTheRecord() {
        let note = [link(1, to: [here])], record = [link(1), link(2), link(3, pid: 20)]
        let merged = LinkRecord.merged(note: note, record: record) { $0.pid == 10 }
        #expect(merged.map(\.window) == [entry(1), entry(2)] && merged[0].plan.workspaces == [here])
        #expect(LinkRecord.merged(note: [], record: record) { _ in false }.isEmpty)
    }

    /// Links from before the start are kept for a window that has not been found yet, never beside newer ones.
    @Test func theRecordHoldsLiveLinksAndThoseThatStillWait() {
        let written = LinkRecord.current([link(2, to: [here])], waiting: [link(1), link(2)])
        #expect(written.map(\.window) == [entry(1), entry(2)] && written[1].plan.workspaces == [here])
        // At a quit the window is found again or known from before. What was found at the quit comes first.
        let twice = LinkRecord.current([link(3, to: [here]), link(3), link(4)], waiting: [link(4, to: [here])])
        #expect(twice.map(\.window) == [entry(3), entry(4)] && twice[0].plan.workspaces == [here])
        #expect(twice[1].plan.workspaces == [there])
    }

    private final class Handle {}

    /// Focus moves a window first among the linked ones. The record compares the links in the order that the
    /// windows became known, so that a change of focus alone never makes it ask the apps again.
    @MainActor @Test func focusAloneIsNoChangeOfLinks() {
        let group = WindowGroup<Handle>()
        let first = Handle(), second = Handle(), third = Handle()
        for window in [first, second, third] { group.bind(window, to: here) }
        let before = Desktop.byArrival(group).map(ObjectIdentifier.init)
        let focus = group.linked.map(ObjectIdentifier.init)
        for window in [first, third, second] {
            group.touch(window, in: here)
            #expect(Desktop.byArrival(group).map(ObjectIdentifier.init) == before)
        }
        // The focus order did change meanwhile.
        #expect(group.linked.map(ObjectIdentifier.init) != focus)
        // A link that ends is a change.
        group.detach(third)
        #expect(Desktop.byArrival(group).map(ObjectIdentifier.init) == before.filter { $0 != ObjectIdentifier(third) })
    }
}
