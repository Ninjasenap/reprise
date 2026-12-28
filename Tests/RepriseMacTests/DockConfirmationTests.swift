import ApplicationServices
@testable import RepriseMac
import Testing

struct DockConfirmationTests {
    private typealias Failure = DockConfirmation.Failure

    @Test(arguments: [true, false])
    func oneWriteDespiteTransientLossAndSlowAnimation(target: Bool) throws {
        var clock = ContinuousClock.now
        var pending: [Bool?] = [nil, !target, target, nil, target, target]
        var writes = 0
        try DockConfirmation.change(to: target, verifyOwner: {}, write: {
            writes += 1
            return .cannotComplete
        }, read: {
            guard !pending.isEmpty else { throw Failure.invalidValue }
            return pending.removeFirst()
        }, now: { clock }, pause: { clock += .milliseconds(100) })
        #expect(pending.isEmpty && writes == 1)
    }

    @Test func rejectionNeverConsultsAChangedState() {
        var writes = 0
        #expect(throws: Failure.write(AXError.attributeUnsupported.rawValue)) {
            try DockConfirmation.change(to: true, verifyOwner: {}, write: {
                writes += 1
                return .attributeUnsupported
            }, read: { Issue.record("Unexpected read"); return true })
        }
        #expect(writes == 1)
    }

    @Test func identityLossAfterAReadCannotConfirm() {
        var valid = true
        var writes = 0
        #expect(throws: Failure.invalidValue) {
            try DockConfirmation.change(to: true, verifyOwner: {
                if !valid { throw Failure.invalidValue }
            }, write: {
                writes += 1
                return .success
            }, read: { valid = false; return true })
        }
        #expect(writes == 1)
    }

    @Test func timeoutDoesNotReplay() {
        var clock = ContinuousClock.now
        var writes = 0
        #expect(throws: Failure.timeout) {
            try DockConfirmation.change(to: false, verifyOwner: {}, write: {
                writes += 1
                return .success
            }, read: { nil }, now: { clock }, pause: { clock += .milliseconds(200) })
        }
        #expect(writes == 1)
    }

    @Test func onlyMissingOrBusyReadCanBeRetried() throws {
        #expect(try DockConfirmation.sample(.cannotComplete, nil) == nil)
        #expect(try DockConfirmation.sample(.noValue, nil) == nil)
        #expect(throws: Failure.invalidValue) { _ = try DockConfirmation.sample(.success, nil) }
        for error: AXError in [.invalidUIElement, .apiDisabled, .attributeUnsupported, .illegalArgument] {
            #expect(throws: Failure.read(error.rawValue)) { _ = try DockConfirmation.sample(error, nil) }
        }
    }
}

@MainActor
private final class FakeClock {
    var now = ContinuousClock.now
    var pauses = 0

    func makeQueue(step: Duration) -> DockConfirmationQueue {
        DockConfirmationQueue(now: { self.now }, pause: {
            self.pauses += 1
            self.now += step
        })
    }
}

@MainActor
private final class FakeWindow {
    var writes = 0
    var reads = 0
    var ownerValid = true
    private let status: AXError
    private let state: @MainActor () throws -> Bool?

    init(status: AXError = .success, state: @escaping @MainActor () throws -> Bool?) {
        self.status = status
        self.state = state
    }

    func begin(on queue: DockConfirmationQueue) throws -> DockFinish {
        try queue.begin(to: true, verifyOwner: {
            if !self.ownerValid { throw DockConfirmation.Failure.invalidValue }
        }, write: {
            self.writes += 1
            return self.status
        }, read: {
            self.reads += 1
            return try self.state()
        })
    }
}

@MainActor
struct DockConfirmationQueueTests {
    private typealias Failure = DockConfirmation.Failure

    @Test func synchronousResponsesShareOnePause() throws {
        let clock = FakeClock()
        let queue = clock.makeQueue(step: .milliseconds(6))
        let windows = (0..<3).map { _ in FakeWindow { true } }
        let tickets = try windows.map { try $0.begin(on: queue) }
        #expect(windows.allSatisfy { $0.writes == 1 && $0.reads == 0 })
        #expect(clock.pauses == 0)

        for ticket in tickets { try ticket.run() }
        #expect(clock.pauses == 1)
        #expect(windows.allSatisfy { $0.writes == 1 && $0.reads == 2 })
    }

    @Test func slowerResponsesOverlap() throws {
        let clock = FakeClock()
        let start = clock.now
        let queue = clock.makeQueue(step: .milliseconds(100))
        let windows = [300, 600, 600].map { delay in
            FakeWindow { clock.now >= start + .milliseconds(delay) }
        }
        let tickets = try windows.map { try $0.begin(on: queue) }

        try tickets[0].run()
        #expect(clock.now == start + .milliseconds(400))
        try tickets[1].run()
        try tickets[2].run()
        #expect(clock.now == start + .milliseconds(700))
        #expect(windows.allSatisfy { $0.writes == 1 })
    }

    @Test func firstWindowCanFinishLastWhenDockSerializesAnimations() throws {
        let clock = FakeClock()
        let start = clock.now
        let queue = clock.makeQueue(step: .milliseconds(10))
        let first = FakeWindow { clock.now >= start + .milliseconds(1180) }
        let second = FakeWindow { clock.now >= start + .milliseconds(590) }
        let a = try first.begin(on: queue)
        let b = try second.begin(on: queue)
        try a.run()
        try b.run()
        #expect(clock.now == start + .milliseconds(1190))
        #expect(first.writes == 1 && second.writes == 1)
    }

    @Test func samplesStayDistinctAcrossWaiters() throws {
        let clock = FakeClock()
        let start = clock.now
        let queue = clock.makeQueue(step: .milliseconds(6))
        let first = FakeWindow { true }
        let second = FakeWindow { clock.now >= start + .milliseconds(6) }
        let firstTicket = try first.begin(on: queue)
        let secondTicket = try second.begin(on: queue)

        try firstTicket.run()
        #expect(clock.pauses == 1 && second.reads == 2)
        // The second window has matched once; another pause must come first.
        try secondTicket.run()
        #expect(clock.pauses == 2 && second.reads == 3)
    }

    @Test func interruptedMatchStartsOver() throws {
        let clock = FakeClock()
        let queue = clock.makeQueue(step: .milliseconds(6))
        let source = StateSequence([true, false, true, nil, true, true])
        let window = FakeWindow(status: .cannotComplete) { try source.next() }
        try window.begin(on: queue).run()
        #expect(window.reads == 6 && window.writes == 1)
    }

    @Test func droppedTicketIsNeverPolled() throws {
        let clock = FakeClock()
        let queue = clock.makeQueue(step: .milliseconds(6))
        let dropped = FakeWindow { true }
        let kept = FakeWindow { true }
        _ = try dropped.begin(on: queue)
        let ticket = try kept.begin(on: queue)
        try ticket.run()
        #expect(dropped.writes == 1 && dropped.reads == 0)
        #expect(kept.reads == 2)
    }

    @Test func failuresBelongToTheirOwnTicket() throws {
        let clock = FakeClock()
        let queue = clock.makeQueue(step: .milliseconds(6))
        let healthy = FakeWindow { true }
        let replaced = FakeWindow { true }
        let invalid = FakeWindow { throw DockConfirmation.Failure.read(AXError.invalidUIElement.rawValue) }
        let healthyTicket = try healthy.begin(on: queue)
        let replacedTicket = try replaced.begin(on: queue)
        let invalidTicket = try invalid.begin(on: queue)
        replaced.ownerValid = false

        try healthyTicket.run()
        #expect(throws: Failure.invalidValue) { try replacedTicket.run() }
        #expect(throws: Failure.read(AXError.invalidUIElement.rawValue)) { try invalidTicket.run() }
        #expect(replaced.reads == 0 && invalid.reads == 1)
        #expect(replaced.writes == 1 && invalid.writes == 1)
    }

    @Test func deadlinesStartAtEachWrite() throws {
        let clock = FakeClock()
        let start = clock.now
        let queue = clock.makeQueue(step: .milliseconds(100))
        let stuck = FakeWindow { nil }
        let slow = FakeWindow { clock.now >= start + .milliseconds(1000) }
        let stuckTicket = try stuck.begin(on: queue)
        clock.now += .milliseconds(300)
        let slowTicket = try slow.begin(on: queue)

        #expect(throws: Failure.timeout) { try stuckTicket.run() }
        #expect(clock.now == start + .milliseconds(900))
        try slowTicket.run()
        #expect(clock.now == start + .milliseconds(1100))
        #expect(stuck.writes == 1 && slow.writes == 1)
    }

    @Test func unsampledTicketExpires() throws {
        let clock = FakeClock()
        let queue = clock.makeQueue(step: .milliseconds(6))
        let window = FakeWindow { true }
        let ticket = try window.begin(on: queue)
        clock.now += .milliseconds(900)
        #expect(throws: Failure.timeout) { try ticket.run() }
        #expect(window.reads == 0 && window.writes == 1)
    }

    @Test func blockedSettersConsumeEarlierConfirmationBudget() throws {
        let clock = FakeClock()
        let start = clock.now
        let queue = clock.makeQueue(step: .milliseconds(6))
        let first = FakeWindow { true }
        let firstFinish = try first.begin(on: queue)
        var writes = 0
        let later = try (0..<3).map { _ in
            try queue.begin(to: false, verifyOwner: {}, write: {
                writes += 1
                clock.now += .milliseconds(300)
                return .cannotComplete
            }, read: { false })
        }
        #expect(clock.pauses == 0 && clock.now == start + .milliseconds(900))
        #expect(throws: Failure.timeout) { try firstFinish.run() }
        #expect(first.reads == 0 && first.writes == 1)
        for finish in later { try finish.run() }
        #expect(clock.pauses == 1 && writes == 3)
    }

    @Test func earlierConfirmationSurvivesALateFinish() throws {
        let clock = FakeClock()
        let queue = clock.makeQueue(step: .milliseconds(6))
        let first = FakeWindow { true }
        let second = FakeWindow { true }
        let firstTicket = try first.begin(on: queue)
        let secondTicket = try second.begin(on: queue)
        try firstTicket.run()
        clock.now += .seconds(2)
        try secondTicket.run()
        #expect(second.reads == 2 && clock.pauses == 1)
    }

    @Test func finishingAfterOwnerLossRejectsCachedConfirmation() throws {
        let clock = FakeClock()
        let queue = clock.makeQueue(step: .milliseconds(6))
        let first = FakeWindow { true }
        let second = FakeWindow { true }
        let firstTicket = try first.begin(on: queue)
        let secondTicket = try second.begin(on: queue)
        try firstTicket.run()
        #expect(second.reads == 2)
        second.ownerValid = false
        #expect(throws: Failure.invalidValue) { try secondTicket.run() }
        #expect(second.writes == 1 && second.reads == 2)
    }

    @Test func rejectedWriteIsNotQueued() throws {
        let clock = FakeClock()
        let queue = clock.makeQueue(step: .milliseconds(6))
        let rejected = FakeWindow(status: .attributeUnsupported) { true }
        #expect(throws: Failure.write(AXError.attributeUnsupported.rawValue)) {
            _ = try rejected.begin(on: queue)
        }
        try FakeWindow { true }.begin(on: queue).run()
        #expect(rejected.writes == 1 && rejected.reads == 0)
    }

    @Test func lostOwnerPreventsTheWrite() {
        let queue = FakeClock().makeQueue(step: .milliseconds(6))
        let window = FakeWindow { true }
        window.ownerValid = false
        #expect(throws: Failure.invalidValue) { _ = try window.begin(on: queue) }
        #expect(window.writes == 0 && window.reads == 0)
    }

    @Test(arguments: [true, false])
    func finishRunsOnlyOnce(succeeds: Bool) throws {
        let counter = FakeWindow { true }
        let finish = DockFinish {
            counter.reads += 1
            if !succeeds { throw DockConfirmation.Failure.timeout }
        }
        #expect(finish.isPending)
        if succeeds {
            try finish.run()
        } else {
            #expect(throws: Failure.timeout) { try finish.run() }
        }
        #expect(!finish.isPending)
        #expect(throws: Failure.invalidValue) { try finish.run() }
        #expect(counter.reads == 1)
    }
}

@MainActor
private final class StateSequence {
    private var states: [Bool?]

    init(_ states: [Bool?]) {
        self.states = states
    }

    func next() throws -> Bool? {
        guard !states.isEmpty else { throw DockConfirmation.Failure.invalidValue }
        return states.removeFirst()
    }
}
