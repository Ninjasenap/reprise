import Foundation

/// Owns at most one resource opening operation at a time.
/// A cancelled operation keeps its slot until it has actually returned.
@MainActor
final class ResourceOpening {
    typealias FollowUp = @MainActor () -> Void

    /// Identifies the current operation, or nil when idle.
    private(set) var id: UUID?
    private(set) var isCancelling = false
    private var task: Task<Void, Never>?

    /// Returns false without running the operation if another one still owns the slot.
    @discardableResult
    func start(_ operation: @escaping @MainActor () async -> Void) -> Bool {
        startWithFollowUp {
            await operation()
            return nil
        }
    }

    /// Like `start`, but runs the returned follow-up after the slot has been cleared,
    /// unless the operation was cancelled before it returned.
    @discardableResult
    func startWithFollowUp(_ operation: @escaping @MainActor () async -> FollowUp?) -> Bool {
        guard id == nil else { return false }
        id = UUID()
        // The task keeps this owner alive until the state has been cleared.
        task = Task { @MainActor in
            guard !Task.isCancelled else {
                self.clear()
                return
            }
            let followUp = await operation()
            self.clear()
            guard !Task.isCancelled else { return }
            // Do not suspend once the slot is free. Cancellation can no longer reach this work.
            followUp?()
        }
        return true
    }

    /// Requests cooperative cancellation. Returns false for stale IDs and repeated requests.
    @discardableResult
    func cancel(_ expected: UUID) -> Bool {
        guard id == expected, !isCancelling, let task else { return false }
        // Cancellation handlers can run synchronously, so update the state first.
        isCancelling = true
        task.cancel()
        return true
    }

    /// Waits for the current operation without exposing its cancellable task.
    func waitForCurrent() async {
        await task?.value
    }

    private func clear() {
        id = nil
        isCancelling = false
        task = nil
    }
}
