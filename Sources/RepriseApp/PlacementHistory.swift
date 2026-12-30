import Foundation
import RepriseMac

/// The narrow window surface that a placement transaction needs.
@MainActor
protocol PlacementWindow: AnyObject {
    var closed: Bool { get }
    func frame() throws -> CGRect
    /// Return nil without writing if the expected frame changed.
    func place(_ frame: CGRect, ifUnchanged expected: CGRect?) throws -> CGRect?
}

extension ManagedWindow: PlacementWindow {}

/// One-level undo with best-effort rollback. Preserve later changes to the observed frame.
@MainActor
final class PlacementHistory<Window: PlacementWindow> {
    private struct Change {
        let window: Window
        let before: CGRect
        let after: CGRect
    }

    private var history: [Change] = []
    /// Counts the placements that replaced the history, so that a caller can tell whether the one to undo is its own.
    private(set) var recorded = 0

    var canUndo: Bool { !history.isEmpty }

    func clear() { history = [] }

    func remove(where matches: (Window) -> Bool) {
        history.removeAll { matches($0.window) }
    }

    /// Returns the frames that the windows actually reached, in the order of the targets.
    @discardableResult
    func apply(_ targets: [(Window, CGRect)], dragStart: CGRect? = nil,
               allowed: (Window) -> Bool, reachable: (CGRect) -> Bool, canWrite: () -> Bool,
               verify: (Window, CGRect) throws -> Void = { _, _ in }) throws -> [CGRect] {
        guard !targets.isEmpty else { return [] }
        guard Set(targets.map { ObjectIdentifier($0.0) }).count == targets.count,
              dragStart == nil || targets.count == 1 else { throw Desktop.Problem.changed }

        // Read every starting frame before the batch. AX checks writability at placement.
        var plan: [(window: Window, target: CGRect, prior: CGRect)] = []
        for (window, target) in targets {
            guard permits(window, target, allowed: allowed, reachable: reachable, canWrite: canWrite),
                  let prior = try? window.frame()
            else { throw Desktop.Problem.changed }
            plan.append((window: window, target: target, prior: prior))
        }

        var changes: [Change] = []
        var ambiguous = false
        do {
            for step in plan {
                try verify(step.window, step.prior)
                guard permits(step.window, step.target, allowed: allowed,
                              reachable: reachable, canWrite: canWrite)
                else { throw Desktop.Problem.changed }
                let result: CGRect?
                do {
                    result = try step.window.place(step.target, ifUnchanged: step.prior)
                } catch {
                    // Only a frame explained by our own write may be rolled back.
                    if let current = try? step.window.frame() {
                        if current != step.prior {
                            if isPartial(current, from: step.prior, to: step.target) {
                                changes.append(Change(window: step.window, before: step.prior, after: current))
                            } else {
                                ambiguous = true
                            }
                        }
                    } else {
                        ambiguous = true
                    }
                    throw Desktop.Problem.unsupported
                }
                guard let actual = result else { throw Desktop.Problem.changed }
                changes.append(Change(window: step.window, before: step.prior, after: actual))
            }
        } catch {
            let rollback = restore(changes, allowed: allowed, reachable: reachable, canWrite: canWrite)
            guard rollback.complete, !ambiguous else {
                history = rollback.retry
                recorded += 1
                throw Desktop.Problem.incomplete
            }
            throw error
        }
        // Rollback uses the frame read before the write. Undo of a drag returns to its start.
        history = changes.map {
            Change(window: $0.window, before: dragStart ?? $0.before, after: $0.after)
        }
        recorded += 1
        return changes.map(\.after)
    }

    func undo(allowed: (Window) -> Bool, reachable: (CGRect) -> Bool, canWrite: () -> Bool) throws {
        let changes = history
        history = []
        let result = restore(changes, allowed: allowed, reachable: reachable, canWrite: canWrite)
        guard result.complete else {
            history = result.retry
            throw Desktop.Problem.incomplete
        }
    }

    /// Restores in reverse order and returns the safely retryable remainder in original order.
    private func restore(_ changes: [Change], allowed: (Window) -> Bool, reachable: (CGRect) -> Bool,
                         canWrite: () -> Bool) -> (complete: Bool, retry: [Change]) {
        var complete = true
        var retry: [Change] = []
        for change in changes.reversed() {
            let window = change.window
            guard !window.closed, allowed(window) else { complete = false; continue }
            guard let current = try? window.frame() else {
                retry.append(change)
                complete = false
                continue
            }
            if current == change.before { continue }
            // Someone else moved the window. Keep that adjustment and forget the change.
            guard current == change.after else { complete = false; continue }
            guard reachable(change.before), canWrite() else {
                retry.append(change)
                complete = false
                continue
            }
            do {
                guard let landed = try window.place(change.before, ifUnchanged: current)
                else { complete = false; continue }
                // A frame near enough to pass as whole rows proves nothing if the window never moved.
                if landed == current, !ManagedWindow.matches(landed, change.before) {
                    retry.append(change)
                    complete = false
                }
            } catch {
                guard let landed = try? window.frame() else {
                    retry.append(change)
                    complete = false
                    continue
                }
                if landed == change.before { continue }
                complete = false
                // Track a partial move so a retry can still recognise its own result.
                if isPartial(landed, from: change.after, to: change.before) {
                    retry.append(Change(window: window, before: change.before, after: landed))
                }
            }
        }
        return (complete, Array(retry.reversed()))
    }

    private func permits(_ window: Window, _ destination: CGRect, allowed: (Window) -> Bool,
                         reachable: (CGRect) -> Bool, canWrite: () -> Bool) -> Bool {
        allowed(window) && reachable(destination) && !window.closed && canWrite()
    }

    /// AX moves the top-left corner before it resizes. If resizing fails, the
    /// observed AppKit maxY can already match the target with the original height.
    /// The part we did not write must match exactly, even after a one-point nudge.
    private func isPartial(_ current: CGRect, from start: CGRect, to target: CGRect) -> Bool {
        func near(_ value: CGFloat, _ expected: CGFloat) -> Bool { abs(value - expected) <= 2 }
        let targetSize = near(current.width, target.width) && near(current.height, target.height)
        let targetPosition = near(current.minX, target.minX)
            && (near(current.maxY, target.maxY) || near(current.minY, target.minY))
        let originalPosition = current.minX == start.minX
            && (current.maxY == start.maxY || current.minY == start.minY)
        return (current.size == start.size || targetSize) && (originalPosition || targetPosition)
            // Whole rows and columns, with the corner that we wrote exactly in place.
            || ManagedWindow.fitsInSteps(current, target)
    }
}
