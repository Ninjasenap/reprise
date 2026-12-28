import Foundation
import Testing
@testable import RepriseApp

struct AgentScopeTests {
    private let first = UUID(), second = UUID(), third = UUID(), visit = UUID()

    private func scope() -> AgentScope {
        var value = AgentScope()
        value.sync(projects: [first, second, third], active: first, visit: visit)
        return value
    }

    @Test func startsWithOnlyTheActiveProject() {
        let value = scope()
        #expect(value.selected == [first])
        #expect(!value.hasCurrentHandoff)
    }

    @Test func selectsSeveralAndAllowsLeavingOutTheActiveProject() throws {
        var value = scope()
        try value.toggle(second, expected: value.ticket, dialog: false)
        #expect(value.selected == [first, second])
        try value.toggle(first, expected: value.ticket, dialog: false)
        #expect(value.selected == [second])
    }

    @Test func keepsAtLeastOneProject() {
        var value = scope()
        let ticket = value.ticket
        #expect(throws: AgentScope.Problem.empty) {
            try value.toggle(first, expected: ticket, dialog: false)
        }
        #expect(value.selected == [first])
        #expect(value.ticket == ticket)
    }

    @Test func rejectsStaleUnknownAndDialogChanges() throws {
        var value = scope()
        let old = value.ticket
        try value.toggle(second, expected: old, dialog: false)
        let current = value.ticket
        #expect(throws: AgentScope.Problem.changed) { try value.toggle(third, expected: old, dialog: false) }
        #expect(throws: AgentScope.Problem.changed) { try value.toggle(UUID(), expected: current, dialog: false) }
        #expect(throws: AgentScope.Problem.dialog) { try value.toggle(third, expected: current, dialog: true) }
        #expect(throws: AgentScope.Problem.changed) { try value.require(old) }
        #expect(value.selected == [first, second])
        #expect(value.ticket == current)
    }

    @Test func aChangeInvalidatesTheHandoffEvenWhenReversed() throws {
        var value = scope()
        let issued = value.ticket
        try value.markIssued(issued)
        #expect(value.hasCurrentHandoff)
        try value.toggle(second, expected: value.ticket, dialog: false)
        #expect(!value.hasCurrentHandoff)
        try value.toggle(second, expected: value.ticket, dialog: false)
        #expect(value.selected == [first])
        #expect(!value.hasCurrentHandoff)
        #expect(throws: AgentScope.Problem.changed) { try value.markIssued(issued) }
    }

    @Test func unchangedSyncKeepsSelectionAndHandoff() throws {
        var value = scope()
        try value.toggle(second, expected: value.ticket, dialog: false)
        try value.markIssued(value.ticket)
        value.sync(projects: [first, second, third, UUID()], active: first, visit: visit)
        #expect(value.selected == [first, second])
        #expect(value.hasCurrentHandoff)
    }

    @Test func switchOrRemovedProjectResetsToTheActiveProject() throws {
        var selected = scope()
        try selected.toggle(second, expected: selected.ticket, dialog: false)
        try selected.markIssued(selected.ticket)

        var switched = selected
        switched.sync(projects: [first, second, third], active: third, visit: UUID())
        #expect(switched.selected == [third])
        #expect(!switched.hasCurrentHandoff)

        var returned = selected
        returned.sync(projects: [first, second, third], active: first, visit: UUID())
        #expect(returned.selected == [first])
        #expect(!returned.hasCurrentHandoff)

        var removed = selected
        removed.sync(projects: [first, third], active: first, visit: visit)
        #expect(removed.selected == [first])
        #expect(!removed.hasCurrentHandoff)
    }

    @Test func textNamesExactlyWhatIsShared() {
        #expect(AgentScope.summary(["Synthetic A"], total: 3) == "Delas (1 av 3): \"Synthetic A\"")
        let text = AgentScope.disclosure(names: ["Synthetic A", "Synthetic B"], total: 3,
                                         labels: ["Rapport"], display: "Synthetic Screen")
        #expect(text.contains("Arbetsytor som delas (2 av 3): \"Synthetic A\", \"Synthetic B\"\n"))
        #expect(text.contains("Fönsteretiketter som delas (1): \"Rapport\"\n"))
        #expect(text.contains("Övriga arbetsytor (1) utelämnas."))
        let all = AgentScope.disclosure(names: ["Synthetic A"], total: 1, labels: [], display: "Synthetic Screen")
        #expect(all.contains("Fönsteretiketter som delas (0): inga"))
        #expect(all.contains("Alla arbetsytor ingår."))
    }
}
