import Foundation
import Testing
@testable import RepriseApp

@MainActor
private final class UndoWindow: PlacementWindow {
    enum Event: Equatable { case read, place(CGRect) }

    var closed = false
    var current: CGRect
    var events: [Event] = []

    init(_ current: CGRect) { self.current = current }

    func frame() throws -> CGRect {
        events.append(.read)
        return current
    }

    /// Rounds like a window that only accepts whole points.
    func place(_ frame: CGRect, ifUnchanged expected: CGRect?) throws -> CGRect? {
        guard current == expected else { return nil }
        events.append(.place(frame))
        current = CGRect(
            x: frame.minX.rounded(), y: frame.minY.rounded(),
            width: frame.width.rounded(), height: frame.height.rounded())
        return current
    }

    var placements: [CGRect] {
        events.compactMap { if case .place(let frame) = $0 { frame } else { nil } }
    }
}

@MainActor
struct PlacementUndoTests {
    private let start = CGRect(x: 10, y: 20, width: 300, height: 200)
    private let otherStart = CGRect(x: 50, y: 60, width: 320, height: 240)
    private let target = CGRect(x: 100.4, y: 80.4, width: 400.4, height: 300.4)
    private let rounded = CGRect(x: 100, y: 80, width: 400, height: 300)
    private let manual = CGRect(x: 140, y: 90, width: 410, height: 310)

    private func applied(
        _ windows: [UndoWindow], dragStart: CGRect? = nil
    ) throws -> PlacementHistory<UndoWindow> {
        let history = PlacementHistory<UndoWindow>()
        #expect(!history.canUndo)
        try history.apply(
            windows.map { ($0, target) }, dragStart: dragStart,
            allowed: { _ in true }, reachable: { _ in true }, canWrite: { true })
        #expect(history.canUndo)
        for window in windows {
            #expect(window.current == rounded)
            // The confirmed result is the last word, so nothing is read after placing.
            #expect(window.events.last == .place(target))
            #expect(window.placements == [target])
            window.events = []
        }
        return history
    }

    private func undo(
        _ history: PlacementHistory<UndoWindow>, allowed: Bool = true,
        reachable: Bool = true, canWrite: Bool = true
    ) throws {
        try history.undo(
            allowed: { _ in allowed }, reachable: { _ in reachable }, canWrite: { canWrite })
    }

    @Test func undoAcceptsConfirmedRoundedResult() throws {
        let window = UndoWindow(start)
        let history = try applied([window])
        try undo(history)
        #expect(window.current == start)
        #expect(window.placements == [start])
        #expect(!history.canUndo)
    }

    @Test func dragUndoReturnsToDragStart() throws {
        let window = UndoWindow(CGRect(x: 90, y: 70, width: 300, height: 200))
        let history = try applied([window], dragStart: start)
        try undo(history)
        #expect(window.current == start)
        #expect(!history.canUndo)
    }

    @Test func manualAdjustmentIsKeptAndClearsUndo() throws {
        let window = UndoWindow(start)
        let history = try applied([window])
        // Even a move to the originally requested frame differs from the confirmed one.
        window.current = target
        #expect(throws: Desktop.Problem.incomplete) { try undo(history) }
        #expect(window.current == target)
        #expect(window.placements.isEmpty)
        #expect(!history.canUndo)
    }

    @Test func manualAdjustmentDoesNotBlockOtherWindows() throws {
        let adjusted = UndoWindow(start)
        let untouched = UndoWindow(otherStart)
        let history = try applied([adjusted, untouched])
        adjusted.current = manual
        #expect(throws: Desktop.Problem.incomplete) { try undo(history) }
        #expect(adjusted.placements.isEmpty)
        #expect(adjusted.current == manual)
        #expect(untouched.current == otherStart)
        #expect(!history.canUndo)
    }

    @Test(arguments: [(false, true), (true, false)])
    func temporaryObstacleKeepsRetry(reachable: Bool, canWrite: Bool) throws {
        let window = UndoWindow(start)
        let history = try applied([window])
        #expect(throws: Desktop.Problem.incomplete) {
            try undo(history, reachable: reachable, canWrite: canWrite)
        }
        #expect(window.placements.isEmpty)
        #expect(window.current == rounded)
        #expect(history.canUndo)

        try undo(history)
        #expect(window.current == start)
        #expect(!history.canUndo)
    }

    @Test func manualChangeDuringDisplayLossCancelsRetry() throws {
        let missing = UndoWindow(start)
        let available = UndoWindow(otherStart)
        let history = try applied([missing, available])
        #expect(throws: Desktop.Problem.incomplete) {
            try history.undo(allowed: { _ in true }, reachable: { $0 != start }, canWrite: { true })
        }
        #expect(available.current == otherStart)
        #expect(history.canUndo)
        available.events = []
        missing.current = manual
        #expect(throws: Desktop.Problem.incomplete) { try undo(history) }
        #expect(available.events.isEmpty)
        #expect(missing.current == manual)
        #expect(missing.placements.isEmpty)
        #expect(!history.canUndo)
    }

    @Test func clearedHistoryCannotTouchPreviousWindows() throws {
        let window = UndoWindow(start)
        let history = try applied([window])
        history.clear()
        #expect(!history.canUndo)
        try undo(history)
        #expect(window.events.isEmpty)
    }

    @Test func removedWindowIsNeverRestored() throws {
        let removed = UndoWindow(start)
        let kept = UndoWindow(otherStart)
        let history = try applied([removed, kept])
        history.remove { $0 === removed }
        try undo(history)
        #expect(removed.events.isEmpty)
        #expect(removed.current == rounded)
        #expect(kept.current == otherStart)
        #expect(!history.canUndo)
    }

    @Test func disallowedTargetStopsTheBatchBeforeReadingItsFrame() {
        let history = PlacementHistory<UndoWindow>()
        let first = UndoWindow(start), denied = UndoWindow(otherStart)
        #expect(throws: Desktop.Problem.changed) {
            try history.apply([(first, target), (denied, target)],
                              allowed: { $0 !== denied }, reachable: { _ in true }, canWrite: { true })
        }
        #expect(denied.events.isEmpty)
        #expect(first.placements.isEmpty)
        #expect(!history.canUndo)
    }

    @Test(arguments: [true, false])
    func closedOrDisallowedWindowIsNotRetried(closed: Bool) throws {
        let window = UndoWindow(start)
        let history = try applied([window])
        window.closed = closed
        #expect(throws: Desktop.Problem.incomplete) { try undo(history, allowed: closed) }
        #expect(window.events.isEmpty)
        #expect(!history.canUndo)

        window.closed = false
        try undo(history)
        #expect(window.events.isEmpty)
        #expect(window.current == rounded)
    }
}
