import Foundation
import Testing
@testable import RepriseApp

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ResourceOpeningTests {
    /// A one-shot, single-waiter signal that deliberately ignores cancellation.
    @MainActor
    private final class Gate {
        private(set) var isOpen = false
        private var continuation: CheckedContinuation<Void, Never>?

        func open() {
            isOpen = true
            continuation?.resume()
            continuation = nil
        }

        func wait() async {
            guard !isOpen else { return }
            await withCheckedContinuation { continuation = $0 }
        }
    }

    private func expectIdle(_ opening: ResourceOpening) {
        #expect(opening.id == nil)
        #expect(!opening.isCancelling)
    }

    @Test func completionClearsStateAndAStaleIDCannotCancelARestart() async throws {
        let opening = ResourceOpening()
        expectIdle(opening)

        let firstRan = Gate()
        let firstStarted = opening.start { firstRan.open() }
        try #require(firstStarted)
        let firstID = try #require(opening.id)
        await opening.waitForCurrent()
        #expect(firstRan.isOpen)
        expectIdle(opening)

        #expect(!opening.cancel(firstID))
        let secondRan = Gate()
        let secondStarted = opening.start {
            if !Task.isCancelled { secondRan.open() }
        }
        try #require(secondStarted)
        let currentID = try #require(opening.id)
        #expect(currentID != firstID)
        #expect(!opening.cancel(firstID))
        #expect(opening.id == currentID)
        #expect(!opening.isCancelling)

        await opening.waitForCurrent()
        #expect(secondRan.isOpen)
        expectIdle(opening)
    }

    @Test func cancellationBeforeExecutionSkipsOperation() async throws {
        let opening = ResourceOpening()
        let ran = Gate()
        let started = opening.start { ran.open() }
        try #require(started)
        let id = try #require(opening.id)

        // The operation cannot begin before this main actor test suspends.
        #expect(opening.cancel(id))
        #expect(opening.isCancelling)
        #expect(opening.id == id)
        let overlap = opening.start { ran.open() }
        #expect(!overlap)

        await opening.waitForCurrent()
        #expect(!ran.isOpen)
        expectIdle(opening)
    }

    @Test func overlapsStayBlockedUntilCancelledOperationReturns() async throws {
        let opening = ResourceOpening()
        let entered = Gate()
        let release = Gate()
        let sawCancellation = Gate()
        let overlapRan = Gate()
        defer { release.open() }

        let started = opening.start {
            entered.open()
            await release.wait()
            if Task.isCancelled { sawCancellation.open() }
        }
        try #require(started)
        let id = try #require(opening.id)
        await entered.wait()

        let overlapWhileRunning = opening.start { overlapRan.open() }
        #expect(!overlapWhileRunning)
        #expect(opening.id == id)

        #expect(opening.cancel(id))
        #expect(!opening.cancel(id))
        #expect(opening.isCancelling)

        let overlapWhileCancelling = opening.start { overlapRan.open() }
        #expect(!overlapWhileCancelling)
        #expect(opening.id == id)

        release.open()
        await opening.waitForCurrent()
        #expect(sawCancellation.isOpen)
        #expect(!overlapRan.isOpen)
        expectIdle(opening)

        let restarted = opening.start {}
        #expect(restarted)
        await opening.waitForCurrent()
        expectIdle(opening)
    }
}
