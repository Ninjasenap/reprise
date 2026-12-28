import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
@Suite struct EditorInputPreviewTests {
    private static let usable = CGRect(x: 0, y: 25, width: 5120, height: 1415)

    private func display(id: UUID = UUID(), area: CGRect = usable) -> ConfigurationDisplay {
        let frame = CGRect(x: 0, y: 0, width: 5120, height: 1440)
        return ConfigurationDisplay(id: id, name: "Synthetic", frame: frame, area: area, generation: 1)
    }

    private func layout(_ project: UUID, revision: Int64 = 1, bound: Bool = true) throws -> LayoutPreview {
        let grid = try ZoneTemplate(name: "Grid", widths: [26, 37, 37], rows: 1)
        let preview = LayoutPreview(
            project: project, revision: revision, template: grid,
            width: Self.usable.width, height: Self.usable.height, currentDisplay: bound)
        return try #require(preview)
    }

    private func withDesktop(_ body: (Desktop, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(try Desktop(directory: root), root)
    }

    /// Rejection must throw and leave the store alone. The specific error is not part of the contract.
    private func expectRejected(
        _ desktop: Desktop, _ data: Data, only project: UUID?, display: ConfigurationDisplay?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let book = desktop.book
        let revision = desktop.revision
        var rejected = false
        do { _ = try desktop.previewEditorInput(data, only: project, display: display) } catch { rejected = true }
        let sameBook = desktop.book == book
        let sameRevision = desktop.revision == revision
        #expect(rejected, sourceLocation: sourceLocation)
        #expect(sameBook, sourceLocation: sourceLocation)
        #expect(sameRevision, sourceLocation: sourceLocation)
    }

    @Test(arguments: [true, false])
    func fullPreviewMatchesStrictProposalWithoutWriting(bound: Bool) throws {
        try withDesktop { desktop, root in
            let original = desktop.book
            let project = desktop.active.id
            let screen = display()
            let source = try layout(project, bound: bound)
            let strictData = try source.proposalData()
            let full = try desktop.previewEditorInput(try source.encoded(), only: project, display: screen)
            let passed = try desktop.previewEditorInput(strictData, only: project, display: screen)
            let strict = try desktop.previewConfiguration(strictData, only: project, currentDisplay: screen.id)
            let expectedDisplay: UUID? = bound ? screen.id : nil
            #expect(full.reviewDisplay == screen)
            #expect(passed.reviewDisplay == screen)
            #expect(full.geometry != nil)
            #expect(passed.geometry == full.geometry)
            for plan in [full.plan, passed.plan, strict] {
                let sameBefore = plan.before == original
                let sameAfter = plan.after == strict.after
                #expect(sameBefore)
                #expect(sameAfter)
                #expect(plan.boundDisplay == expectedDisplay)
            }
            for current in [desktop, try Desktop(directory: root)] {
                let unchanged = current.book == original
                #expect(unchanged)
                #expect(current.revision == 1)
                #expect(!current.canUndoConfiguration)
            }
        }
    }

    @Test func importStillNeedsVerifiedDisplayThenAppliesReloadsAndUndoes() throws {
        try withDesktop { desktop, root in
            let original = desktop.book
            let project = desktop.active.id
            let screen = display()
            let data = try layout(project).encoded()
            let plan = try desktop.previewEditorInput(data, only: project, display: screen).plan
            #expect(throws: Desktop.Problem.displayChanged) { try desktop.applyConfiguration(plan) }
            #expect(desktop.revision == 1)

            try desktop.applyConfiguration(plan, verifiedDisplay: screen.id)
            let reloaded = try Desktop(directory: root)
            let persisted = reloaded.book == plan.after
            #expect(persisted)
            #expect(reloaded.revision == 2)
            expectRejected(desktop, data, only: project, display: screen)

            try desktop.undoConfiguration(expected: desktop.revision)
            let restored = try Desktop(directory: root).book == original
            #expect(restored)
            #expect(desktop.revision == 3)
            expectRejected(desktop, data, only: project, display: screen)
        }
    }

    @Test func rejectsWrongRevisionScopeOrDisplay() throws {
        try withDesktop { desktop, _ in
            let project = desktop.active.id
            let screen = display()
            let data = try layout(project).encoded()
            let future = try layout(project, revision: 2).encoded()
            let foreign = try layout(UUID()).encoded()
            expectRejected(desktop, future, only: project, display: screen)
            expectRejected(desktop, foreign, only: project, display: screen)
            expectRejected(desktop, data, only: nil, display: screen)
            expectRejected(desktop, data, only: UUID(), display: screen)
            expectRejected(desktop, data, only: project, display: nil)
            for height: CGFloat in [1400, 1414.5, 0] {
                let area = CGRect(x: 0, y: 25, width: 5120, height: height)
                expectRejected(desktop, data, only: project, display: display(id: screen.id, area: area))
            }
        }
    }

    @Test(arguments: [
        ["\"approvalRequired\":true", "\"approvalRequired\":false"],
        ["\"status\":\"preview\"", "\"status\":\"approved\""],
        ["\"version\":1", "\"version\":2"],
        ["{\"approvalRequired\"", "{\"approved\":true,\"approvalRequired\""],
        ["26/37/37", "30/35/35"],
    ])
    func rejectsChangedFlagsAndContent(edit: [String]) throws {
        try withDesktop { desktop, _ in
            let project = desktop.active.id
            let text = String(decoding: try layout(project).encoded(), as: UTF8.self)
            let changed = text.replacingOccurrences(of: edit[0], with: edit[1])
            try #require(changed != text)
            expectRejected(desktop, Data(changed.utf8), only: project, display: display())
        }
    }
}
