import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
@Suite struct ConfigurationDisplayTests {
    private static let usable = CGRect(x: 0, y: 25, width: 5120, height: 1415)

    private func display(
        id: UUID, name: String = "Synthetic Ultrawide",
        frame: CGRect = CGRect(x: 0, y: 0, width: 5120, height: 1440),
        area: CGRect = usable, generation: UInt64 = 1
    ) -> ConfigurationDisplay {
        ConfigurationDisplay(id: id, name: name, frame: frame, area: area, generation: generation)
    }

    private func gridRequest(_ project: UUID) -> Data {
        Data(#"""
        {"version":1,"revision":1,"changes":[
            {"op":"zones","id":"\#(project)","display":"current","name":"Grid","widths":"26/37/37","rows":"1"}
        ]}
        """#.utf8)
    }

    @Test func acceptsReorderingAndNegativeOrigin() {
        let target = display(id: UUID())
        let left = display(
            id: UUID(), name: "Left",
            frame: CGRect(x: -5120, y: -200, width: 5120, height: 1440),
            area: CGRect(x: -5120, y: -175, width: 5120, height: 1415))
        for connected in [[target, left], [left, target]] {
            #expect(target.matches(connected))
            #expect(left.matches(connected))
        }
    }

    @Test func rejectsMissingReplacedOrDuplicateID() {
        let id = UUID()
        let target = display(id: id)
        #expect(!target.matches([]))
        #expect(!target.matches([display(id: UUID())]))
        #expect(!target.matches([target, target]))
        #expect(!target.matches([target, display(id: id, name: "Mirror", generation: 2)]))
    }

    @Test func rejectsEachIndependentChange() {
        let id = UUID()
        let target = display(id: id)
        let changed = [
            display(id: id, name: "Renamed"),
            display(id: id, frame: CGRect(x: 0, y: 0, width: 5120, height: 1441)),
            display(id: id, area: CGRect(x: 0, y: 25, width: 5120, height: 1400)),
            display(id: id, generation: 2),
        ]
        for current in changed { #expect(!target.matches([current])) }
    }

    @Test func rejectsReversedRectanglesOnEitherSideOfTheReview() {
        let id = UUID()
        let target = display(id: id)
        let reversedFrame = CGRect(x: 5120, y: 0, width: -5120, height: 1440)
        let reversedArea = CGRect(x: 0, y: 1440, width: 5120, height: -1415)
        for screen in [display(id: id, frame: reversedFrame), display(id: id, area: reversedArea)] {
            #expect(!target.matches([screen]))
            #expect(!screen.matches([target]))
            #expect(!screen.matches([screen]))
        }
    }

    @Test func rejectsInvalidGeometryEvenWhenEqual() {
        let invalid = [
            display(id: UUID(), area: .zero),
            display(id: UUID(), area: CGRect(x: 0, y: 25, width: 5120, height: 0)),
            display(id: UUID(), area: CGRect(x: 1, y: 25, width: 5120, height: 1415)),
            display(id: UUID(), frame: .infinite),
        ]
        for target in invalid { #expect(!target.matches([target])) }
    }

    @Test func approvalIsBoundPersistedAndUndoable() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let original = desktop.book
        let project = desktop.active.id
        let fallback = desktop.active.options.custom
        let screen = UUID()
        let request = gridRequest(project)

        func expectUntouched() throws {
            #expect(desktop.book == original)
            #expect(desktop.revision == 1)
            #expect(!desktop.canUndoConfiguration)
            let disk = try Desktop(directory: root)
            #expect(disk.book == original)
            #expect(disk.revision == 1)
        }

        #expect(throws: Desktop.Problem.invalidProposal) {
            try desktop.previewConfiguration(request, only: project)
        }
        let plan = try desktop.previewConfiguration(request, only: project, currentDisplay: screen)
        #expect(plan.boundDisplay == screen)
        #expect(plan.before == original)
        #expect(plan.after != original)
        try expectUntouched()

        #expect(throws: Desktop.Problem.displayChanged) { try desktop.applyConfiguration(plan) }
        try expectUntouched()
        #expect(throws: Desktop.Problem.displayChanged) {
            try desktop.applyConfiguration(plan, verifiedDisplay: UUID())
        }
        try expectUntouched()

        try desktop.applyConfiguration(plan, verifiedDisplay: screen)
        let grid = try ZoneTemplate(name: "Grid", widths: [26, 37, 37], rows: 1)
        for current in [desktop, try Desktop(directory: root)] {
            #expect(current.book == plan.after)
            #expect(current.active.id == project)
            #expect(current.active.options.byDisplay == [screen.uuidString: grid])
            #expect(current.active.options.custom == fallback)
            #expect(current.revision == 2)
        }
        #expect(desktop.canUndoConfiguration)
        #expect(throws: Desktop.Problem.staleProposal) {
            try desktop.applyConfiguration(plan, verifiedDisplay: screen)
        }
        #expect(desktop.revision == 2)

        #expect(try desktop.previewUndo() == original)
        try desktop.undoConfiguration(expected: desktop.revision)
        #expect(!desktop.canUndoConfiguration)
        // The old proposal's before image now matches, but its revision must still be rejected.
        #expect(throws: Desktop.Problem.staleProposal) {
            try desktop.applyConfiguration(plan, verifiedDisplay: screen)
        }
        for current in [desktop, try Desktop(directory: root)] {
            #expect(current.book == original)
            #expect(current.revision == 3)
        }
    }
}
