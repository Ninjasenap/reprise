import Foundation
@testable import RepriseApp
import RepriseCore
import Testing

/// An empty workspace never inspects the active desktop, even on an authorized Mac.
@MainActor
struct DesktopTests {
    private func isolated(_ test: (Desktop, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("projects.json")
        try test(Desktop(storage: storage), storage)
    }

    @Test func staleRemovalDoesNotAffectCurrentProject() throws {
        try isolated { desktop, storage in
            let previous = desktop.active
            let current = desktop.book.projects[1]
            let raised = try desktop.select(current.id)
            #expect(raised)
            #expect(throws: Desktop.Problem.changed) { _ = try desktop.removeActive(expected: previous.id) }
            #expect(desktop.active == current)
            #expect(desktop.book.projects.contains(previous))
            #expect(try ProjectBook.load(from: storage) == desktop.book)
        }
    }

    @Test func staleSwitchRollsBackWithoutLosingAnExternalEdit() throws {
        try isolated { desktop, storage in
            let start = desktop.book
            let other = try Desktop(storage: storage)
            try other.edit { try $0.rename(start.active, to: "Another copy") }
            #expect(throws: ProjectBook.Failure.invalidLocation) {
                _ = try desktop.select(start.projects[1].id)
            }
            #expect(desktop.book == start)
            #expect(try ProjectBook.load(from: storage) == other.book)
        }
    }

    @Test func catalogueRoundTripAndRemovalNeedNoDesktopAccess() throws {
        try isolated { desktop, storage in
            let initial = desktop.active
            try desktop.edit { _ = try $0.create("Disposable") }
            let last = try #require(desktop.book.projects.last)
            _ = try desktop.select(last.id)
            #expect(try Desktop(storage: storage).active == last)
            _ = try desktop.removeActive(expected: last.id)
            #expect(try Desktop(storage: storage).active == initial)
            #expect(!desktop.canUndo)
        }
    }
}
