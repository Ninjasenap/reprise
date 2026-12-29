import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

/// The dial that opens by itself at launch. No panel is shown here.
@Suite(.serialized)
@MainActor
struct DialLaunchTests {
    init() { _ = NSApplication.shared }

    private final class Pointer { var place = CGPoint(x: -9000, y: -9000) }

    private func dial(limit: Duration?, pointer: Pointer = Pointer()) throws -> DialController {
        let book = try ProjectBook(names: ["Alfa", "Beta"])
        let dial = DialController(pointer: { pointer.place }, pressed: { false })
        dial.prepareForTesting(book.projects.map { DialItem(project: $0) }, active: book.active, held: false,
                               mode: .switchProject, onRecall: nil, limit: limit) { _ in }
        return dial
    }

    /// Saved links are restored by the same schedule as in the app, which waits while the dial is open.
    private func restores(under dial: DialController, ticks: Int = 20) async -> Int {
        var restored = 0, left = ticks
        let schedule = RestoreSchedule(poll: .milliseconds(1), state: {
            dial.tickForTesting()
            left -= 1
            if left <= 0 { return .drop }
            return dial.stateForTesting == nil ? .ready : .wait
        }, action: { restored += 1 })
        schedule.request(after: .zero)
        await schedule.waitForCurrent()
        return restored
    }

    @Test func anUnusedDialClosesAndTheSavedLinksAreRestored() async throws {
        let dial = try dial(limit: .milliseconds(5))
        #expect(await restores(under: dial, ticks: 5000) == 1)
        #expect(dial.stateForTesting == nil)
    }

    @Test func aDialInUseStaysAndRestoringWaitsUntilItCloses() async throws {
        let dial = try dial(limit: .zero)
        dial.key(124)
        #expect(await restores(under: dial) == 0)
        #expect(dial.stateForTesting != nil)
        dial.key(53)
        #expect(await restores(under: dial) == 1)
    }

    @Test func aDialThatTheUserOpenedHasNoLimit() async throws {
        let dial = try dial(limit: nil)
        #expect(await restores(under: dial) == 0)
        #expect(dial.stateForTesting != nil)
        dial.cancel()
    }

    @Test func aPressKeepsItOpen() throws {
        let dial = try dial(limit: .zero)
        // The middle of the ring.
        _ = dial.press(at: CGPoint(x: RingGeometry.preferred / 2, y: RingGeometry.preferred / 2))
        #expect(dial.closesForTesting == nil)
        dial.tickForTesting()
        #expect(dial.stateForTesting != nil)
        dial.cancel()
    }

    @Test func onlyMovingOverItGivesMoreTime() async throws {
        let pointer = Pointer(), dial = try dial(limit: .seconds(10), pointer: pointer)
        dial.placeForTesting(CGRect(x: 0, y: 0, width: 700, height: 700))
        dial.tickForTesting()
        let first = try #require(dial.closesForTesting)
        try await Task.sleep(for: .milliseconds(2))
        pointer.place = CGPoint(x: -8000, y: -8000)
        dial.tickForTesting()
        #expect(dial.closesForTesting == first)
        pointer.place = CGPoint(x: 350, y: 350)
        dial.tickForTesting()
        #expect(try #require(dial.closesForTesting) > first)
        dial.cancel()
        #expect(dial.closesForTesting == nil)
    }
}
