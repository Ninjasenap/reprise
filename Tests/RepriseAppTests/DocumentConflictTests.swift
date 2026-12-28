#if DEBUG
import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

/// Temporary catalogue with no window handles. Never show an alert or open a file.
@MainActor
struct DocumentConflictTests {
    private func isolated(_ test: (AppDelegate, UUID, ProjectResources, URL) throws -> Void) throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let desktop = try Desktop(directory: folder)
        let other = desktop.book.projects[1].id
        let file = URL(fileURLWithPath: "/synthetic/Example.docx", isDirectory: false)
        let reference = try ProjectResources(tabs: [], chat: nil, document: file)
        try desktop.edit { book in
            var options = book.projects[1].options
            options.resources = reference
            try book.setOptions(options, for: other)
        }
        let draft = try ProjectResources(
            tabs: ["https://example.test/one", "https://example.test/two"],
            chat: "https://chatgpt.com/c/00000000-0000-0000-0000-000000000033", document: file)
        try test(AppDelegate(testing: desktop), other, draft, folder)
    }

    @Test func declineRestoresTheEntireDraftAndCancelChangesNothing() throws {
        try isolated { app, _, draft, folder in
            let original = app.desktop.book
            var seen: [ProjectResources] = []
            let decision = try app.reviewResources(edit: { current in
                seen.append(current)
                return seen.count == 1 ? draft : nil
            }, approve: { _ in false })
            #expect(seen == [.empty, draft])
            if decision != nil { Issue.record("Cancellation must not produce a decision") }
            #expect(app.desktop.book == original)
            #expect(try Desktop(directory: folder).book == original)
        }
    }

    @Test func correctingTheDocumentKeepsOtherEdits() throws {
        try isolated { app, _, draft, _ in
            let fixed = try ProjectResources(tabs: draft.tabs, chat: draft.chat, document: nil)
            var count = 0
            let decision = try app.reviewResources(edit: { current in
                count += 1
                guard count <= 2 else { return nil }
                return current == draft ? fixed : draft
            }, approve: { _ in false })
            guard case .save(let source, let resources) = decision else {
                Issue.record("No corrected draft")
                return
            }
            #expect(source == app.desktop.active.id)
            #expect(resources == fixed)
        }
    }

    @Test func aVisitOnlySelectsTheExistingOwnerAndCannotBeReplayed() throws {
        try isolated { app, other, draft, folder in
            let original = app.desktop.book
            let revision = app.desktop.revision
            let decision = try app.reviewResources(edit: { _ in draft }, approve: { plan in
                #expect(plan.destination == other)
                return true
            })
            guard case .visit(let plan) = decision else {
                Issue.record("Expected an owner visit")
                return
            }
            #expect(app.desktop.book == original)
            try app.visitOwner(plan)
            #expect(!app.opening)
            #expect(app.desktop.active.id == other)
            #expect(app.desktop.book.projects == original.projects)
            #expect(app.desktop.revision == revision + 1)
            #expect(try Desktop(directory: folder).book == app.desktop.book)
            #expect(throws: Desktop.Problem.changed) { try app.visitOwner(plan) }
        }
    }

    @Test func externalEditAfterApprovalBlocksTheSwitch() throws {
        try isolated { app, _, draft, folder in
            let original = app.desktop.book
            let decision = try app.reviewResources(edit: { _ in draft }, approve: { _ in true })
            guard case .visit(let plan) = decision else {
                Issue.record("Expected an owner visit")
                return
            }
            let editor = try Desktop(directory: folder)
            try editor.edit { try $0.rename(plan.destination, to: "Nytt namn") }
            #expect(throws: Desktop.Problem.changed) { try app.visitOwner(plan) }
            #expect(app.desktop.book == original)
            #expect(try Desktop(directory: folder).book == editor.book)
        }
    }
}
#endif
