import Foundation
import RepriseMac
import Testing
@testable import RepriseApp

@MainActor
struct SwitchPreparationTests {
    @Test(arguments: [SwitchReport.Outcome.completed, .focusFailed, .failed, .incomplete])
    func preparationIsSeparateFromDestinationFocusAndOverhead(outcome: SwitchReport.Outcome) {
        var instant = ContinuousClock.now
        let timing = SwitchTiming(now: { instant })
        timing.measure(.preparation) { instant += .milliseconds(3) }
        instant += .milliseconds(2)
        timing.measure(.preparation) { instant += .milliseconds(4) }
        timing.measure(.focus) { instant += .milliseconds(5) }

        let report = timing.report(outcome)
        #expect(report.outcome == outcome)
        #expect(report.preparation == .milliseconds(7))
        #expect(report.total == .milliseconds(14))
        let lines = report.details.split(separator: "\n")
        #expect(lines.contains("Förberedelser · 7 ms"))
        #expect(lines.contains("Fokus · 5 ms"))
        #expect(lines.contains("Övrigt · 2 ms"))
        #expect(report.menuTitle.contains("14 ms"))
    }

    /// The empty workspace and injected input avoid all native focus and pointer reads.
    @Test(arguments: [false, true])
    func selectionKeepsTheOriginalTimerAndMeasuresPruningOnce(stale: Bool) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let target = try #require(desktop.book.projects.first { $0.id != desktop.active.id })
        if stale {
            let other = try Desktop(directory: root)
            try other.configure(other.active.id) { $0.previewDelay = 561 }
        }

        // Every measured operation takes one synthetic tick plus its explicit work.
        var instant = ContinuousClock.now
        let timing = SwitchTiming(now: {
            defer { instant += .milliseconds(1) }
            return instant
        })
        let input = PlacementInput(press: 1, leftDown: false)
        timing.measure(.preparation) { instant += .milliseconds(17) }
        if stale {
            #expect(throws: Desktop.Problem.externalEdit) {
                _ = try desktop.select(target.id, input: input, timing: timing)
            }
        } else {
            let switched = try desktop.select(target.id, input: input, timing: timing)
            #expect(switched)
        }
        let report = try #require(desktop.lastSwitch)
        #expect(report.outcome == (stale ? .failed : .completed))
        #expect(report.preparation == .milliseconds(19)) // 18 for focus lookup and one for pruning.
        #expect(report.total >= report.preparation + report.applications + report.storage + report.focus)
        #expect(report.dockRequests == 0)
        _ = try desktop.select(desktop.active.id, input: input)
        #expect(desktop.lastSwitch == report)
    }
}
