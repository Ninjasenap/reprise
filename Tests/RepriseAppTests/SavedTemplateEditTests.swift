import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct SavedTemplateEditTests {
    private let display = "11111111-2222-3333-4444-555555555555"

    private func wide() throws -> ZoneTemplate {
        try ZoneTemplate(name: "Fokus", widths: [26, 37, 37], rows: 2)
    }

    private func other() throws -> ZoneTemplate {
        try ZoneTemplate(name: "Fokus", widths: [50, 50], rows: 1)
    }

    /// Custom, display and neighbour layouts all share the saved template's name.
    private func withDesktop(_ body: (Desktop, URL, ProjectBook.Project) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("reprise-saved-\(UUID().uuidString)", isDirectory: true)

        defer { try? FileManager.default.removeItem(at: dir) }
        let desktop = try Desktop(directory: dir)
        let shared = try other()
        try desktop.configure(desktop.active.id) {
            $0.custom = shared
            $0.byDisplay[display] = shared
        }
        let candidate = desktop.book.projects.first { $0.id != desktop.book.active }
        let project = try #require(candidate)
        var options = project.options
        options.saved = [try wide()]
        let id = project.id
        try desktop.edit { try $0.setOptions(options, for: id) }
        let neighbour = desktop.book.projects.first { $0.id == id }
        try body(desktop, dir, try #require(neighbour))
    }

    private func run(_ desktop: Desktop, _ action: Desktop.SavedTemplateEdit,
                     approve: (ConfigurationProposal) -> Bool = { _ in true }) throws -> Bool {
        try desktop.editSavedTemplate(action, project: desktop.active.id, revision: desktop.revision,
                                      visit: desktop.visit, approve: approve)
    }

    private func check(_ desktop: Desktop, _ dir: URL, saved: [ZoneTemplate],
                       neighbour: ProjectBook.Project) throws {
        let shared = try other()
        let reloaded = try Desktop(directory: dir)
        #expect(reloaded.book == desktop.book)
        #expect(reloaded.revision == desktop.revision)
        #expect(reloaded.active.options.saved == saved)
        #expect(reloaded.active.options.custom == shared)
        #expect(reloaded.active.options.byDisplay == [display: shared])
        let found = reloaded.book.projects.first { $0.id == neighbour.id }
        #expect(found == neighbour)
    }

    @Test func saveAndForgetReloadAndUndoSeparately() throws {
        try withDesktop { desktop, dir, neighbour in
            let template = try wide()
            let saved = try run(desktop, .save(template))
            #expect(saved)
            try check(desktop, dir, saved: [template], neighbour: neighbour)
            try desktop.undoConfiguration(expected: desktop.revision)
            try check(desktop, dir, saved: [], neighbour: neighbour)
            let savedAgain = try run(desktop, .save(template))
            let forgotten = try run(desktop, .forget(template))
            #expect(savedAgain && forgotten)
            try check(desktop, dir, saved: [], neighbour: neighbour)
            try desktop.undoConfiguration(expected: desktop.revision)
            try check(desktop, dir, saved: [template], neighbour: neighbour)
        }
    }

    @Test func cancelChangesNothing() throws {
        try withDesktop { desktop, dir, neighbour in
            let template = try wide(), before = desktop.book, revision = desktop.revision
            var reviews = 0
            let applied = try run(desktop, .save(template)) { proposal in
                reviews += 1
                #expect(proposal.before == before)
                #expect(proposal.after != before)
                return false
            }
            #expect(!applied && reviews == 1 && !desktop.canUndoConfiguration)
            #expect(desktop.book == before && desktop.revision == revision)
            try check(desktop, dir, saved: [], neighbour: neighbour)
        }
    }

    @Test func staleCatalogueDuringApprovalFails() throws {
        try withDesktop { desktop, dir, _ in
            let template = try wide(), second = try Desktop(directory: dir)
            #expect(throws: Desktop.Problem.self) {
                _ = try run(desktop, .save(template)) { _ in
                    do { try second.configure(second.active.id) { $0.previewDelay = 600 } }
                    catch { Issue.record(error) }
                    return true
                }
            }
            let reloaded = try Desktop(directory: dir)
            #expect(reloaded.book == second.book && reloaded.revision == second.revision)
            #expect(reloaded.active.options.previewDelay == 600)
            #expect(reloaded.active.options.saved.isEmpty && desktop.active.options.saved.isEmpty)
        }
    }

    @Test func invalidRequestsFailBeforeApproval() throws {
        try withDesktop { desktop, dir, neighbour in
            let template = try wide(), mismatch = try other()
            _ = try run(desktop, .save(template))
            let id = desktop.active.id, revision = desktop.revision, visit = desktop.visit
            let preset = ZoneTemplate.preset(desktop.active.layout)
            let requests: [(Desktop.SavedTemplateEdit, UUID, Int64, UUID)] = [
                (.forget(template), id, revision, UUID()), (.forget(template), id, revision - 1, visit),
                (.forget(template), neighbour.id, revision, visit), (.save(preset), id, revision, visit),
                (.forget(preset), id, revision, visit), (.forget(mismatch), id, revision, visit)]
            for (action, project, expected, original) in requests {
                #expect(throws: (any Error).self) {
                    _ = try desktop.editSavedTemplate(action, project: project, revision: expected, visit: original) { _ in
                        Issue.record("Approval must not be requested")
                        return true
                    }
                }
                #expect(desktop.revision == revision)
                try check(desktop, dir, saved: [template], neighbour: neighbour)
            }
        }
    }
}
