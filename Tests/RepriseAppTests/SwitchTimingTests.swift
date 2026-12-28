import Foundation
@testable import RepriseApp
import Testing

/// A private temporary catalogue with no linked windows keeps the desktop out of the tests.
@MainActor
struct SwitchTimingTests {
    private struct ActionFailure: Error {}

    private final class SyntheticClock {
        private(set) var instant = ContinuousClock.now
        func advance(_ milliseconds: Int) { instant = instant.advanced(by: .milliseconds(milliseconds)) }
    }

    private func isolated(_ test: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(root)
    }

    @Test func accumulatesEachStageAndCountsUnmeasuredTimeOnlyInTotal() throws {
        let clock = SyntheticClock()
        let timing = SwitchTiming(now: { clock.instant })
        clock.advance(1)
        timing.measure(.applications) { clock.advance(2) }
        let first = timing.beginDock {
            clock.advance(1)
            return { clock.advance(1) }
        }
        let second = timing.beginDock {
            clock.advance(1)
            return { clock.advance(1) }
        }
        try first?()
        try second?()
        timing.measure(.storage) { clock.advance(8) }
        timing.measure(.applications) { clock.advance(16) }
        let value = timing.measure(.focus) { () -> Int in
            clock.advance(32)
            return 7
        }
        let report = timing.report(.completed)
        #expect(value == 7)
        #expect(report.applications == .milliseconds(18))
        #expect(report.dock == .milliseconds(4))
        #expect(report.storage == .milliseconds(8))
        #expect(report.focus == .milliseconds(32))
        #expect(report.total == .milliseconds(63))
        #expect(report.dockRequests == 2)
    }

    @Test func dockCountsOnlyIssuedTicketsAndTimesIncompleteOperations() {
        let clock = SyntheticClock()
        let timing = SwitchTiming(now: { clock.instant })
        let noChange = timing.beginDock { clock.advance(1); return nil }
        #expect(noChange == nil)
        #expect(throws: ActionFailure.self) {
            _ = try timing.beginDock { clock.advance(2); throw ActionFailure() }
        }
        let pending = timing.beginDock {
            clock.advance(3)
            return { clock.advance(4); throw ActionFailure() }
        }
        clock.advance(70)
        #expect(throws: ActionFailure.self) { try pending?() }
        let report = timing.report(.failed)
        #expect(report.dockRequests == 1)
        #expect(report.dock == .milliseconds(10))
        #expect(report.total == .milliseconds(80))
    }

    @Test func thrownActionKeepsItsElapsedTimeAndError() {
        let clock = SyntheticClock()
        let timing = SwitchTiming(now: { clock.instant })
        #expect(throws: ActionFailure.self) {
            try timing.measure(.storage) { () throws -> Void in
                clock.advance(5)
                throw ActionFailure()
            }
        }
        timing.measure(.storage) { clock.advance(3) }
        let report = timing.report(.failed)
        #expect(report.storage == .milliseconds(8))
        #expect(report.total == .milliseconds(8))
    }

    @Test(arguments: [SwitchReport.Outcome.completed, .focusFailed, .failed, .incomplete])
    func reportsOutcomeWithoutInventingWork(_ outcome: SwitchReport.Outcome) {
        let clock = SyntheticClock()
        let report = SwitchTiming(now: { clock.instant }).report(outcome)
        #expect(report.outcome == outcome)
        #expect(report.total == .zero)
        #expect([report.applications, report.dock, report.storage, report.focus].allSatisfy { $0 == .zero })
        #expect(report.dockRequests == 0)
    }

    @Test func activeWorkspaceSelectionRecordsNothing() throws {
        try isolated { directory in
            let desktop = try Desktop(directory: directory)
            #expect(desktop.lastSwitch == nil)
            _ = try desktop.select(desktop.active.id)
            #expect(desktop.lastSwitch == nil)
        }
    }

    @Test func emptySwitchCompletesWithoutDockRequestsAndIsNotPersisted() throws {
        try isolated { directory in
            let desktop = try Desktop(directory: directory)
            let target = try #require(desktop.book.projects.first { $0.id != desktop.active.id })
            let switched = try desktop.select(target.id)
            #expect(switched && desktop.active.id == target.id)
            let report = try #require(desktop.lastSwitch)
            #expect(report.outcome == .completed)
            #expect(report.dockRequests == 0)
            #expect(report.total >= report.applications + report.dock + report.storage + report.focus)
            _ = try desktop.select(target.id)
            #expect(desktop.lastSwitch == report)
            let reopened = try Desktop(directory: directory)
            #expect(reopened.active.id == target.id)
            #expect(reopened.lastSwitch == nil)
        }
    }

    @Test func staleCatalogueReportsFailureWithoutDockWork() throws {
        try isolated { directory in
            let desktop = try Desktop(directory: directory)
            let target = try #require(desktop.book.projects.first { $0.id != desktop.active.id })
            let other = try Desktop(directory: directory)
            try other.configure(other.active.id) { $0.previewDelay = 561 }
            #expect(throws: Desktop.Problem.externalEdit) { _ = try desktop.select(target.id) }
            let report = try #require(desktop.lastSwitch)
            #expect(report.outcome == .failed && report.dockRequests == 0)
            #expect(desktop.active.id == other.active.id)
        }
    }
}
