import Foundation
import Testing
@testable import RepriseMac

/// A command that a click on Reprise started must not take that click for new input. Synthetic counts and
/// times only.
@MainActor
struct PlacementInputTests {
    private typealias Event = StartingClick.Event

    /// Every test has its own event, because captures for the same event share what has been seen of it.
    private static var numbers = 1000
    private static func number() -> Int {
        numbers += 1
        return numbers
    }

    private func press(at time: TimeInterval = 0) -> Event { Event(isPress: true, number: Self.number(), time: time) }
    private func release(at time: TimeInterval = 0) -> Event { Event(isPress: false, number: Self.number(), time: time) }

    /// Holds the rule, since an expectation cannot change a value.
    private final class Rule {
        private var click: StartingClick
        var counted: TimeInterval { click.counted }

        init(_ click: StartingClick) { self.click = click }

        func uninterrupted(leftDown: Bool, current: UInt32, now: TimeInterval) -> Bool {
            click.uninterrupted(leftDown: leftDown, current: current, now: now)
        }
    }

    private func started(by event: Event, count: UInt32 = 7, leftDown: Bool = false,
                         now: TimeInterval = 0.005) throws -> Rule {
        Rule(try #require(StartingClick(event, press: count, leftDown: leftDown, now: now)))
    }

    // MARK: Started by a key

    @Test func aCommandThatNoClickStartedKeepsTheStrictRule() {
        let old = release(at: -DragPress.counterDelay)
        let ahead = release(at: 0.5)
        for event in [nil, old, ahead] {
            let input = PlacementInput.capture(press: 7, leftDown: false, event: event, now: 0)
            #expect(input.uninterrupted(leftDown: false, current: 7, now: 0.1))
            #expect(!input.uninterrupted(leftDown: true, current: 7, now: 0.1))
            // No press is forgiven, however soon it is counted.
            #expect(!input.uninterrupted(leftDown: false, current: 8, now: 0.1))
            #expect(input.uninterrupted(leftDown: false, current: 7, now: 0.1)
                == input.uninterrupted(leftDown: false, current: 7))
        }
    }

    @Test func aButtonThatIsDownWithoutAStartingPressNeverBecomesIdle() {
        // A release as the current event, or a press that is no longer fresh, cannot explain a pressed button.
        let stale = press(at: -DragPress.freshness)
        for event in [nil, release(at: -0.01), stale] {
            let input = PlacementInput.capture(press: 7, leftDown: true, event: event, now: 0)
            for down in [true, false] {
                #expect(!input.uninterrupted(leftDown: down, current: 7, now: 0.2))
            }
        }
    }

    // MARK: The starting click

    @Test func onlyARecentClickCanHaveStartedTheCommand() throws {
        let click = release()
        #expect(StartingClick(click, press: 7, leftDown: false, now: 0) != nil)
        #expect(StartingClick(click, press: 7, leftDown: false, now: 0.499) != nil)
        #expect(StartingClick(click, press: 7, leftDown: false, now: DragPress.counterDelay) == nil)
        #expect(StartingClick(click, press: 7, leftDown: false, now: -0.01) == nil)
        #expect(StartingClick(click, press: 7, leftDown: false, now: .nan) == nil)
        #expect(StartingClick(click, press: 7, leftDown: true, now: 0.001) == nil)
        let down = press()
        #expect(StartingClick(down, press: 7, leftDown: true, now: 0.099) != nil)
        #expect(StartingClick(down, press: 7, leftDown: true, now: DragPress.freshness) == nil)
        // The button is already up: the same press, counted late or not.
        #expect(StartingClick(down, press: 7, leftDown: false, now: 0.3) != nil)
        #expect(try started(by: click).counted == DragPress.counterDelay)
    }

    @Test func theLaterOfTwoClicksIsTheStartingOne() {
        let early = release(at: 0.1)
        let late = press(at: 0.2)
        #expect(Event.later(nil, nil) == nil)
        #expect(Event.later(early, nil) == early)
        #expect(Event.later(nil, early) == early)
        #expect(Event.later(early, late) == late)
        #expect(Event.later(late, early) == late)
        // The same click from both sources.
        #expect(Event.later(early, early) == early)
    }

    @Test func theStartingButtonMayBeLetGoOnce() throws {
        let click = try started(by: press(), leftDown: true)
        #expect(click.uninterrupted(leftDown: true, current: 7, now: 0.05))
        // Held for longer than the count can be late.
        #expect(click.uninterrupted(leftDown: true, current: 7, now: 1))
        #expect(click.uninterrupted(leftDown: false, current: 7, now: 1.1))
        #expect(click.uninterrupted(leftDown: false, current: 7, now: 1.2))
    }

    @Test func aButtonThatGoesDownAgainIsANewPress() throws {
        let click = try started(by: press(), leftDown: true)
        #expect(click.uninterrupted(leftDown: true, current: 7, now: 0.05))
        #expect(click.uninterrupted(leftDown: false, current: 7, now: 0.1))
        #expect(!click.uninterrupted(leftDown: true, current: 7, now: 0.2))
        // Letting go again does not undo it.
        #expect(!click.uninterrupted(leftDown: false, current: 7, now: 0.3))
    }

    @Test func aButtonThatWasUpAtTheStartMustStayUp() throws {
        let click = try started(by: release())
        #expect(click.uninterrupted(leftDown: false, current: 7, now: 0.05))
        #expect(!click.uninterrupted(leftDown: true, current: 7, now: 0.1))
    }

    @Test func theStartingPressMayBeCountedLateOnce() throws {
        for event in [press(), release()] {
            let click = try started(by: event, leftDown: event.isPress)
            #expect(click.uninterrupted(leftDown: false, current: 7, now: 0.05))
            #expect(click.uninterrupted(leftDown: false, current: 8, now: 0.3))
            #expect(click.uninterrupted(leftDown: false, current: 8, now: 0.4))
            #expect(click.uninterrupted(leftDown: false, current: 8, now: 3))
        }
    }

    @Test func aSecondPressAfterTheLateCountIsNewInput() throws {
        let click = try started(by: release())
        #expect(click.uninterrupted(leftDown: false, current: 8, now: 0.3))
        #expect(!click.uninterrupted(leftDown: false, current: 9, now: 0.4))
        #expect(!click.uninterrupted(leftDown: false, current: 9, now: 0.5))
    }

    @Test func twoCountsAtOnceAreNewInput() throws {
        let click = try started(by: release())
        #expect(click.uninterrupted(leftDown: false, current: 7, now: 0.1))
        #expect(!click.uninterrupted(leftDown: false, current: 9, now: 0.3))
        // The count never says less again, and an interruption stays.
        #expect(!click.uninterrupted(leftDown: false, current: 8, now: 0.3))
    }

    @Test func aCountThatWasCompleteAtTheLimitForgivesNothingAfterwards() throws {
        let click = try started(by: release())
        #expect(click.uninterrupted(leftDown: false, current: 7, now: 0.2))
        #expect(click.uninterrupted(leftDown: false, current: 7, now: click.counted))
        #expect(!click.uninterrupted(leftDown: false, current: 8, now: click.counted + 0.1))
    }

    /// The side chosen for what the count cannot tell apart: a blocking call can hide when the count changed.
    @Test func oneCountFirstSeenAfterTheLimitIsTakenForTheStartingPress() throws {
        let click = try started(by: release())
        #expect(click.uninterrupted(leftDown: false, current: 7, now: 0.1))
        #expect(click.uninterrupted(leftDown: false, current: 8, now: 0.9))
        #expect(!click.uninterrupted(leftDown: false, current: 9, now: 1))
    }

    @Test func theCountMayWrap() throws {
        let click = try started(by: release(), count: .max)
        #expect(click.uninterrupted(leftDown: false, current: 0, now: 0.2))
        #expect(!click.uninterrupted(leftDown: false, current: 1, now: 0.3))
    }

    // MARK: Several captures for one click

    @Test func capturesForTheSameClickForgiveItOnceBetweenThem() {
        let event = press()
        let outer = PlacementInput.capture(press: 7, leftDown: true, event: event, now: 0.004)
        #expect(outer.uninterrupted(leftDown: true, current: 7, now: 0.05))
        // A window is placed while the button is still down and the press is counted.
        let inner = PlacementInput.capture(press: 8, leftDown: true, event: event, now: 0.2)
        #expect(inner.uninterrupted(leftDown: false, current: 8, now: 0.3))
        #expect(outer.uninterrupted(leftDown: false, current: 8, now: 0.3))
        // The one late count is used up for both.
        #expect(!inner.uninterrupted(leftDown: false, current: 9, now: 0.35))
        #expect(!outer.uninterrupted(leftDown: false, current: 9, now: 0.35))
    }

    @Test func aLaterCaptureSeesThatTheButtonWentDownAgain() {
        let event = press()
        let outer = PlacementInput.capture(press: 7, leftDown: true, event: event, now: 0.004)
        #expect(outer.uninterrupted(leftDown: false, current: 7, now: 0.1))
        let inner = PlacementInput.capture(press: 7, leftDown: true, event: event, now: 0.2)
        #expect(!inner.uninterrupted(leftDown: false, current: 7, now: 0.25))
        #expect(!outer.uninterrupted(leftDown: false, current: 7, now: 0.25))
    }

    @Test func aCaptureAfterTheClickIsOverStartsAfresh() {
        let event = release()
        let outer = PlacementInput.capture(press: 7, leftDown: false, event: event, now: 0.1)
        #expect(outer.uninterrupted(leftDown: false, current: 8, now: 0.3))
        // The same event is still the current one, since nothing else has arrived.
        let later = PlacementInput.capture(press: 8, leftDown: false, event: event, now: 0.6)
        #expect(later.uninterrupted(leftDown: false, current: 8, now: 0.7))
        #expect(!later.uninterrupted(leftDown: false, current: 9, now: 0.7))
        // Strict and on its own: nothing is forgiven and nothing is remembered.
        #expect(later.uninterrupted(leftDown: false, current: 8, now: 0.8))
        #expect(!outer.uninterrupted(leftDown: false, current: 9, now: 0.8))
    }

    @Test func aCaptureAfterTheLimitNeverJoinsTheClick() {
        let event = press()
        let outer = PlacementInput.capture(press: 7, leftDown: true, event: event, now: 0.004)
        #expect(outer.uninterrupted(leftDown: true, current: 8, now: 0.4))
        // Still down, but nobody has watched the button for this capture, so it may be another press.
        let inner = PlacementInput.capture(press: 8, leftDown: true, event: event, now: 0.9)
        #expect(!inner.uninterrupted(leftDown: true, current: 8, now: 1))
        #expect(!inner.uninterrupted(leftDown: false, current: 8, now: 1.1))
        // The command that the press started keeps it.
        #expect(outer.uninterrupted(leftDown: true, current: 8, now: 1))
        #expect(outer.uninterrupted(leftDown: false, current: 8, now: 1.1))
        #expect(!outer.uninterrupted(leftDown: false, current: 9, now: 1.2))
    }

    @Test func anInterruptedClickNeverStopsALaterCommand() {
        let event = press()
        let first = PlacementInput.capture(press: 7, leftDown: true, event: event, now: 0.004)
        // Interrupted while the button was never seen up.
        #expect(!first.uninterrupted(leftDown: true, current: 9, now: 0.3))
        // Before the limit a capture for the same click shares the interruption.
        let soon = PlacementInput.capture(press: 9, leftDown: false, event: event, now: 0.4)
        #expect(!soon.uninterrupted(leftDown: false, current: 9, now: 0.45))
        // The same event is still the latest one a minute later. A new command is judged by itself.
        let later = PlacementInput.capture(press: 9, leftDown: false, event: event, now: 60)
        #expect(later.uninterrupted(leftDown: false, current: 9, now: 60.1))
        #expect(!later.uninterrupted(leftDown: false, current: 10, now: 60.2))
    }

    @Test func anotherClickIsJudgedByItself() {
        let first = PlacementInput.capture(press: 7, leftDown: false, event: release(at: 0), now: 0.1)
        #expect(first.uninterrupted(leftDown: false, current: 8, now: 0.2))
        let second = PlacementInput.capture(press: 8, leftDown: false, event: release(at: 0.3), now: 0.35)
        // The second click's own press is counted late. For the first command it is new input.
        #expect(second.uninterrupted(leftDown: false, current: 9, now: 0.5))
        #expect(!first.uninterrupted(leftDown: false, current: 9, now: 0.5))
    }
}
