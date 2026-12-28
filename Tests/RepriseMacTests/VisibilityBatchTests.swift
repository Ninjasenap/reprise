@testable import RepriseMac
import Testing

@MainActor
struct VisibilityBatchTests {
    private enum SyntheticError: Error { case lostIdentity, changedState }

    private enum Event: Equatable {
        case verify(Int), read(Int), observe(Int, Bool)
        case surfaces, verified, write
    }

    enum Mismatch: CaseIterable, Sendable {
        case nonstandard, fullScreen, minimized

        var sample: VisibilitySample {
            VisibilitySample(
                standard: self != .nonstandard,
                fullScreen: self == .fullScreen,
                minimized: self == .minimized
            )
        }
    }

    @MainActor private final class Recorder {
        let members: [Int]
        var events: [Event] = []
        var mismatches: [Int: Mismatch] = [:]
        var failingIndex: Int?
        var duringScan: (Recorder) -> Void = { _ in }

        init(count: Int) { members = Array(0..<count) }

        private func record(_ event: Event) throws {
            events.append(event)
            if events.count - 1 == failingIndex { throw SyntheticError.lostIdentity }
        }

        func eligible() throws -> Bool {
            try VisibilityBatch.eligible(
                members,
                verify: { try record(.verify($0)) },
                read: { id in
                    try record(.read(id))
                    return mismatches[id]?.sample
                        ?? VisibilitySample(standard: true, fullScreen: false, minimized: false)
                },
                observe: { events.append(.observe($0, $1)) }
            )
        }

        func run() throws {
            try VisibilityPreflight.application(
                hiding: true,
                candidate: { try eligible() },
                surfaces: {
                    duringScan(self)
                    try record(.surfaces)
                    return true
                },
                recheck: { guard try eligible() else { throw SyntheticError.changedState } },
                verified: { try record(.verified) }
            )
            events.append(.write) // Stand in for the setter after a successful gate.
        }
    }

    private func pass(_ members: Range<Int>) -> [Event] {
        members.flatMap { id -> [Event] in
            [.verify(id), .read(id), .verify(id), .observe(id, false)]
        }
    }

    private func rejected(_ id: Int, _ mismatch: Mismatch) -> [Event] {
        let checks: [Event] = [.verify(id), .read(id), .verify(id)]
        return mismatch == .minimized ? checks + [.observe(id, true)] : checks
    }

    @Test(arguments: [1, 4, 16])
    func readsEachWindowTwiceAroundOneScan(count: Int) throws {
        let recorder = Recorder(count: count)
        try recorder.run()
        #expect(recorder.events == pass(0..<count) + [.surfaces] + pass(0..<count) + [.verified, .write])
    }

    @Test func emptySetNeverReachesTheScan() {
        let recorder = Recorder(count: 0)
        #expect(throws: VisibilityFailure.notAttempted) { try recorder.run() }
        #expect(recorder.events.isEmpty)
    }

    @Test(arguments: Mismatch.allCases)
    func firstKnownMismatchIsIneligible(mismatch: Mismatch) {
        let recorder = Recorder(count: 3)
        recorder.mismatches[1] = mismatch
        #expect(throws: VisibilityFailure.ineligible) { try recorder.run() }
        #expect(recorder.events == pass(0..<1) + rejected(1, mismatch))
    }

    @Test(arguments: Mismatch.allCases)
    func changeBeforeRecheckIsNotAttempted(mismatch: Mismatch) {
        let recorder = Recorder(count: 3)
        recorder.duringScan = { $0.mismatches[1] = mismatch }
        #expect(throws: VisibilityFailure.notAttempted) { try recorder.run() }
        #expect(recorder.events == pass(0..<3) + [.surfaces] + pass(0..<1) + rejected(1, mismatch))
    }

    // Fail at verification, read or post-read verification in either pass.
    @Test(arguments: [0, 1, 2], [false, true])
    func memberErrorStopsBeforeWrite(step: Int, rechecking: Bool) {
        let recorder = Recorder(count: 1)
        let prior = rechecking ? pass(0..<1) + [.surfaces] : []
        recorder.failingIndex = prior.count + step
        #expect(throws: VisibilityFailure.notAttempted) { try recorder.run() }
        #expect(recorder.events == prior + pass(0..<1).prefix(step + 1))
    }

    @Test(arguments: Mismatch.allCases)
    func lostIdentityAfterReadThrowsEvenForKnownMismatch(mismatch: Mismatch) {
        let recorder = Recorder(count: 2)
        recorder.mismatches[0] = mismatch
        recorder.failingIndex = 2
        #expect(throws: SyntheticError.lostIdentity) { _ = try recorder.eligible() }
        #expect(recorder.events == [.verify(0), .read(0), .verify(0)])
    }
}
