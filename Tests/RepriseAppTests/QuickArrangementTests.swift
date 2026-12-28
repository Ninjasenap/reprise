import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct QuickArrangementTests {
    private struct Failure: Error, Equatable { let step: Int }

    /// Records every stage and optionally throws at one position in the sequence.
    @MainActor
    private final class Probe {
        static let sequence = ["store", "read", "approve", "store", "read", "arrange"]
        private(set) var events: [String] = []
        private var reads = 0

        private func step(_ name: String, failAt: Int?) throws {
            events.append(name)
            if events.count - 1 == failAt { throw Failure(step: events.count - 1) }
        }

        func run(_ template: ZoneTemplate, expected: QuickArrangement.Context,
                 first: QuickArrangement.Context? = nil, second: QuickArrangement.Context? = nil,
                 approves: Bool = true, failAt: Int? = nil) throws -> String? {
            try QuickArrangement.run(template, expected: expected, read: {
                try step("read", failAt: failAt)
                reads += 1
                return (reads == 1 ? first : second) ?? expected
            }, checkStore: {
                try step("store", failAt: failAt)
            }, approve: {
                events.append("approve")
                return approves
            }, arrange: {
                try step("arrange", failAt: failAt)
                return "done"
            })
        }
    }

    private static let ids = (project: UUID(), visit: UUID(), display: UUID())
    private static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private static let usable = CGRect(x: 0, y: 0, width: 1440, height: 860)

    private func template() throws -> ZoneTemplate {
        try ZoneTemplate(name: "Demo", widths: [26, 37, 37], rows: 2)
    }

    private func display(id: UUID? = nil, name: String = "Test Display", frame: CGRect? = nil,
                         area: CGRect? = nil, generation: UInt64 = 1) -> ConfigurationDisplay {
        ConfigurationDisplay(id: id ?? Self.ids.display, name: name, frame: frame ?? Self.screen,
                             area: area ?? Self.usable, generation: generation)
    }

    private func context(project: UUID? = nil, visit: UUID? = nil, revision: Int64 = 1,
                         manual: UInt64 = 1, display: ConfigurationDisplay? = nil) -> QuickArrangement.Context {
        QuickArrangement.Context(project: project ?? Self.ids.project, visit: visit ?? Self.ids.visit,
                                 revision: revision, manual: manual, display: display ?? self.display())
    }

    @Test func successValidatesOnBothSidesOfApproval() throws {
        let probe = Probe()
        #expect(try probe.run(template(), expected: context()) == "done")
        #expect(probe.events == Probe.sequence)
    }

    @Test func cancellationStopsWithoutArranging() throws {
        let probe = Probe()
        #expect(try probe.run(template(), expected: context(), approves: false) == nil)
        #expect(probe.events == ["store", "read", "approve"])
    }

    @Test(arguments: [false, true])
    func rejectsStaleState(afterApproval: Bool) throws {
        let template = try template()
        let stale: [(String, QuickArrangement.Context)] = [
            ("project", context(project: UUID())), ("visit", context(visit: UUID())),
            ("revision", context(revision: 2)), ("manual", context(manual: 2)),
            ("display id", context(display: display(id: UUID()))),
            ("display name", context(display: display(name: "Other"))),
            ("display frame", context(display: display(frame: Self.screen.insetBy(dx: -10, dy: 0)))),
            ("display area", context(display: display(area: Self.usable.insetBy(dx: 10, dy: 0)))),
            // CGRect equality alone may normalize the reversed area to the expected one.
            ("reversed area", context(display: display(area: CGRect(x: 1440, y: 0, width: -1440, height: 860)))),
            ("display generation", context(display: display(generation: 2)))
        ]
        for (field, changed) in stale {
            let probe = Probe()
            #expect(throws: Desktop.Problem.changed, "\(field)") {
                try probe.run(template, expected: context(), first: afterApproval ? nil : changed,
                              second: afterApproval ? changed : nil)
            }
            #expect(probe.events == Array(Probe.sequence.prefix(afterApproval ? 5 : 2)), "\(field)")
        }
    }

    @Test func unusableGeometryIsRejectedEvenWhenUnchanged() throws {
        let template = try template()
        let malformed: [(String, ConfigurationDisplay)] = [
            ("negative width", display(area: CGRect(x: 1440, y: 0, width: -1440, height: 860))),
            ("zero height", display(area: CGRect(x: 0, y: 0, width: 1440, height: 0))),
            ("infinite frame", display(frame: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 900))),
            ("imprecise origin", display(frame: CGRect(x: 1e17, y: 0, width: 1440, height: 900))),
            ("area outside frame", display(area: Self.usable.offsetBy(dx: 100, dy: 0))),
            ("too narrow", display(area: CGRect(x: 0, y: 0, width: 2, height: 860)))
        ]
        for (name, bad) in malformed {
            let probe = Probe()
            #expect(throws: Desktop.Problem.changed, "\(name)") {
                try probe.run(template, expected: context(display: bad))
            }
            #expect(probe.events == ["store", "read"], "\(name)")
        }
    }

    @Test func errorsPropagateFromEveryThrowingStageWithoutRetry() throws {
        let template = try template()
        for index in Probe.sequence.indices where Probe.sequence[index] != "approve" {
            let probe = Probe()
            #expect(throws: Failure(step: index)) {
                try probe.run(template, expected: context(), failAt: index)
            }
            #expect(probe.events == Array(Probe.sequence.prefix(index + 1)))
        }
    }

    @Test func detachedAlertIsHiddenAndNeedsAnExplicitChoice() throws {
        let template = try template()
        _ = NSApplication.shared
        let project = try ProjectBook(names: ["Studio"]).projects[0]
        let alert = QuickArrangement.alert(template, project: project, display: display())
        #expect(!alert.window.isVisible)
        #expect(alert.window.sheetParent == nil)
        #expect(alert.messageText == "Ordna fönstren en gång?")
        for text in ["Studio", "Test Display", "Demo", "26/37/37", "2 rader",
                     "Zon 1 till 6", "synliga fönster", "kopplade", "inte är fästa",
                     "Inga appar öppnas", "inga inställningar ändras", "Ångra placering"] {
            #expect(alert.informativeText.contains(text), "\(text)")
        }

        try #require(alert.buttons.map(\.title) == ["Ordna en gång", "Avbryt"])
        let approve = alert.buttons[0], decline = alert.buttons[1]
        #expect(!approve.hasDestructiveAction)
        #expect(approve.keyEquivalent.isEmpty)
        #expect(decline.keyEquivalent == "\u{1b}")
        #expect(alert.window.defaultButtonCell == nil)
        #expect(alert.window.initialFirstResponder === decline)

        let diagram = try #require(alert.accessoryView as? LayoutDiagram)
        #expect(diagram.window === alert.window)
        #expect(!diagram.bounds.isEmpty)
    }
}
