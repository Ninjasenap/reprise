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
        let storage = root
        try test(Desktop(directory: storage), storage)
    }

    private func request(_ changes: String, revision: Int64 = 1) -> Data {
        Data(#"{"version":1,"revision":\#(revision),"changes":[\#(changes)]}"#.utf8)
    }

    @Test func configurationChangesOnlyAfterConfirmationAndUndoRestoresIdentities() throws {
        try isolated { desktop, directory in
            let before = desktop.book
            let request = request(#"""
            {"op":"create","name":"Experiment","layout":"halves"},
            {"op":"layout","id":"\#(before.active)","layout":"thirds"},
            {"op":"rename","id":"\#(before.active)","name":"Today"},
            {"op":"remove","id":"\#(before.projects[1].id)"}
            """#)
            let plan = try desktop.previewConfiguration(request)
            #expect(try Desktop(directory: directory).book == before)
            #expect(!desktop.canUndoConfiguration)
            try desktop.applyConfiguration(plan)
            #expect(desktop.revision == 2 && desktop.canUndoConfiguration)
            #expect(desktop.active.name == "Today" && desktop.active.layout == .thirds)
            #expect(desktop.book == plan.after)
            #expect(try Desktop(directory: directory).book == plan.after)
            #expect(throws: Desktop.Problem.staleProposal) { try desktop.applyConfiguration(plan) }
            #expect(throws: Desktop.Problem.staleProposal) { try desktop.previewConfiguration(request) }
            let current = desktop.active
            _ = try desktop.select(current.id)
            try desktop.edit { try $0.setLayout(current.layout, for: current.id) }
            #expect(try desktop.previewUndo() == before)
            #expect(desktop.revision == 2 && desktop.canUndoConfiguration)
            #expect(throws: Desktop.Problem.staleProposal) { try desktop.undoConfiguration(expected: 1) }
            #expect(try Desktop(directory: directory).book == plan.after)
            try desktop.undoConfiguration(expected: desktop.revision)
            #expect(desktop.book == before && desktop.revision == 3)
            #expect(try Desktop(directory: directory).book == before)
            #expect(!desktop.canUndoConfiguration)
            #expect(throws: Desktop.Problem.staleProposal) { try desktop.undoConfiguration(expected: desktop.revision) }
        }
    }

    @Test func configurationCannotSwitchOrDeleteActiveWorkspace() throws {
        try isolated { desktop, directory in
            let before = desktop.book
            let removal = request(#"{"op":"remove","id":"\#(before.active)"}"#)
            #expect(throws: Desktop.Problem.activeRemoval) { try desktop.previewConfiguration(removal) }
            let invalid = request(#"{"op":"create","name":"New"},{"op":"switch","id":"\#(before.active)"}"#)
            #expect(throws: Desktop.Problem.invalidProposal) { try desktop.previewConfiguration(invalid) }
            let reloaded = try Desktop(directory: directory)
            #expect(reloaded.book == before)
            #expect(desktop.book == before && desktop.revision == 1)
        }
    }

    @Test func manualOrExternalChangesWinOverApprovalAndUndo() throws {
        try isolated { desktop, directory in
            let plan = try desktop.previewConfiguration(request(#"{"op":"create","name":"Experiment"}"#))
            let other = try Desktop(directory: directory)
            try desktop.applyConfiguration(plan)
            #expect(throws: Desktop.Problem.externalEdit) { try other.applyConfiguration(plan) }
            let newer = try Desktop(directory: directory)
            try newer.edit { _ = try $0.create("Manual") }
            #expect(throws: Desktop.Problem.externalEdit) { try desktop.undoConfiguration(expected: desktop.revision) }
            #expect(!desktop.canUndoConfiguration)
            #expect(desktop.book == newer.book && desktop.revision == newer.revision)
            #expect(try Desktop(directory: directory).book == newer.book)
            let current = try newer.previewConfiguration(
                request(#"{"op":"create","name":"Next"}"#, revision: newer.revision))
            try newer.applyConfiguration(current)
            try newer.edit { _ = try $0.create("Local") }
            #expect(!newer.canUndoConfiguration)
            #expect(throws: Desktop.Problem.staleProposal) { try newer.undoConfiguration(expected: newer.revision) }
        }
    }

    @Test func manualAndProposedValuesUseTheSameRules() throws {
        try isolated { desktop, _ in
            let id = desktop.active.id
            var manual = desktop.book
            try manual.rename(id, to: "Nytt namn")
            try manual.setLayout(.halves, for: id)
            let valid = request(#"""
            {"op":"rename","id":"\#(id)","name":"Nytt namn"},
            {"op":"layout","id":"\#(id)","layout":"halves"}
            """#)
            let plan = try desktop.previewConfiguration(valid)
            #expect(plan.after == manual)
            let duplicate = desktop.book.projects[1].name
            let invalid = request(#"{"op":"rename","id":"\#(id)","name":"\#(duplicate)"}"#)
            #expect(throws: ProjectBook.Failure.duplicateName) {
                try desktop.edit { try $0.rename(id, to: duplicate) }
            }
            #expect(throws: Desktop.Problem.invalidProposal) { try desktop.previewConfiguration(invalid) }
            try desktop.edit { try $0.rename(id, to: "Manuell") }
            #expect(throws: Desktop.Problem.staleProposal) { try desktop.applyConfiguration(plan) }
            #expect(desktop.active.name == "Manuell" && desktop.revision == 2)
        }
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
            #expect(try Desktop(directory: storage).book == desktop.book)
        }
    }

    @Test func staleSwitchRollsBackWithoutLosingAnExternalEdit() throws {
        try isolated { desktop, storage in
            let start = desktop.book
            let other = try Desktop(directory: storage)
            try other.edit { try $0.rename(start.active, to: "Another copy") }
            #expect(throws: Desktop.Problem.externalEdit) {
                _ = try desktop.select(start.projects[1].id)
            }
            #expect(desktop.book == other.book)
            #expect(try Desktop(directory: storage).book == other.book)
        }
    }

    @Test func catalogueRoundTripAndRemovalNeedNoDesktopAccess() throws {
        try isolated { desktop, storage in
            let initial = desktop.active
            try desktop.edit { _ = try $0.create("Disposable") }
            let last = try #require(desktop.book.projects.last)
            _ = try desktop.select(last.id)
            #expect(try Desktop(directory: storage).active == last)
            _ = try desktop.removeActive(expected: last.id)
            #expect(try Desktop(directory: storage).active == initial)
            #expect(!desktop.canUndo)
        }
    }
}
