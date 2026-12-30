import AppKit

/// Checks for new left clicks throughout a placement or undo. Never records pointer positions.
package struct PlacementInput {
    private let press: UInt32
    private let idle: Bool
    /// The click on Reprise itself that started the command, if one did.
    private let start: ClickStart?

    package init(press: UInt32, leftDown: Bool) {
        self.press = press
        idle = !leftDown
        start = nil
    }

    private init(press: UInt32, leftDown: Bool, start: ClickStart) {
        self.press = press
        idle = !leftDown
        self.start = start
    }

    /// The rule for a command that no click started. A pressed button at the start never becomes idle.
    package func uninterrupted(leftDown: Bool, current: UInt32) -> Bool {
        idle && !leftDown && current == press
    }

    /// The click that started the command belongs to it. Every other press is new input.
    @MainActor package func uninterrupted(leftDown: Bool, current: UInt32, now: TimeInterval) -> Bool {
        guard let start else { return uninterrupted(leftDown: leftDown, current: current) }
        return start.uninterrupted(leftDown: leftDown, current: current, now: now)
    }

    @MainActor fileprivate static var pressCount: UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
    }

    @MainActor fileprivate static var leftDown: Bool { NSEvent.pressedMouseButtons & 1 != 0 }

    /// Seconds since startup, as in an event's timestamp.
    fileprivate static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    @MainActor package static func capture() -> Self {
        let now = Self.now
        let input = capture(press: pressCount, leftDown: leftDown, event: ClickStart.newest(NSApp?.currentEvent),
                            now: now)
        input.start?.settle(from: now)
        return input
    }

    /// `event` is the latest left press or release that Reprise itself received. A command from a menu, the dial
    /// or a dialog is captured within moments of the click that chose it.
    @MainActor package static func capture(press: UInt32, leftDown: Bool, event: StartingClick.Event?,
                                           now: TimeInterval) -> Self {
        guard let event, let start = ClickStart.find(event, press: press, leftDown: leftDown, now: now)
        else { return Self(press: press, leftDown: leftDown) }
        return Self(press: press, leftDown: leftDown, start: start)
    }

    /// Check the counter last. A complete click may fit inside one blocking AX call.
    @MainActor package var unchanged: Bool {
        uninterrupted(leftDown: Self.leftDown, current: Self.pressCount, now: Self.now)
    }
}

/// The left click on Reprise's own dial, menu or dialog that started a command. It is part of the command and
/// not new input: its button may still be down and is let go once, and macOS may count its press late, once.
/// A button that goes down again, a second count and everything after an interruption is the user doing
/// something else.
package struct StartingClick: Equatable, Sendable {
    /// A left press or release as the app received it. No position, window or modifier.
    package struct Event: Equatable, Sendable {
        package let isPress: Bool
        package let number: Int
        /// Seconds since startup.
        package let time: TimeInterval

        package init(isPress: Bool, number: Int, time: TimeInterval) {
            self.isPress = isPress
            self.number = number
            self.time = time
        }

        @MainActor init?(_ event: NSEvent) {
            guard event.type == .leftMouseDown || event.type == .leftMouseUp else { return nil }
            self.init(isPress: event.type == .leftMouseDown, number: event.eventNumber, time: event.timestamp)
        }

        /// The later of the two. Either may be an older click.
        package static func later(_ one: Event?, _ other: Event?) -> Event? {
            guard let one else { return other }
            guard let other else { return one }
            return other.time > one.time ? other : one
        }
    }

    /// The press count for as long as nothing new has been pressed.
    private var press: UInt32
    /// The button has not been seen up since the starting press.
    private var held: Bool
    /// The count may still be without the starting press.
    private var owed = true
    /// When the count must include the starting press, in seconds since startup.
    package let counted: TimeInterval
    private var interrupted = false

    /// Nil unless `event` can be the click that started a command at `now`. It must be so recent that its press
    /// may be uncounted. A button that is down belongs to it only if the event is the press itself and so fresh
    /// that nobody can have let go and pressed again. The press behind a release is earlier still, so the
    /// release's own time is a safe limit for the count.
    package init?(_ event: Event, press: UInt32, leftDown: Bool, now: TimeInterval) {
        let age = now - event.time
        guard age.isFinite, age >= 0, age < DragPress.counterDelay else { return nil }
        let held = leftDown && event.isPress && age < DragPress.freshness
        guard held || !leftDown else { return nil }
        self.press = press
        self.held = held
        counted = event.time + DragPress.counterDelay
    }

    /// The count cannot say whether one more press is the starting one or a new one. One is therefore accepted
    /// until the count has been seen unchanged after `counted`. Never a second one.
    package mutating func uninterrupted(leftDown: Bool, current: UInt32, now: TimeInterval) -> Bool {
        guard !interrupted else { return false }
        if !leftDown {
            held = false
        } else if !held {
            interrupted = true
        }
        if current == press {
            if now >= counted { owed = false }
        } else if owed, current == press &+ 1 {
            press = current
            owed = false
        } else {
            interrupted = true
        }
        return !interrupted
    }
}

/// One starting click and what has been seen of it since. Every capture made for that click before its press
/// must be counted shares it, so that the click is forgiven once and not once for each capture.
@MainActor
private final class ClickStart {
    private static var latest: ClickStart?
    /// The latest left press or release in one of Reprise's own windows.
    private static var received: StartingClick.Event?
    /// macOS 27 sends a button's action apart from its click, and the click is then no longer the current event.
    /// The clicks are therefore also read as they arrive, from the first capture on. A click inside an open menu
    /// never arrives this way.
    private static let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
        received = StartingClick.Event(event) ?? received
        return event
    }

    /// The app's current event or the latest click in one of its windows, whichever is later.
    static func newest(_ current: NSEvent?) -> StartingClick.Event? {
        _ = monitor
        return .later(current.flatMap { StartingClick.Event($0) }, received)
    }

    private let event: StartingClick.Event
    private(set) var click: StartingClick
    private var settles = false

    private init(_ event: StartingClick.Event, _ click: StartingClick) {
        self.event = event
        self.click = click
    }

    static func find(_ event: StartingClick.Event, press: UInt32, leftDown: Bool, now: TimeInterval) -> ClickStart? {
        if let latest, latest.event == event {
            // The same event can stay the latest one for hours. After the limit a capture is judged by itself,
            // also with the button down, since nobody has watched whether it was let go in between.
            guard now < latest.click.counted else { return nil }
            _ = latest.uninterrupted(leftDown: leftDown, current: press, now: now)
            return latest
        }
        guard let click = StartingClick(event, press: press, leftDown: leftDown, now: now) else { return nil }
        let start = ClickStart(event, click)
        latest = start
        return start
    }

    func uninterrupted(leftDown: Bool, current: UInt32, now: TimeInterval) -> Bool {
        click.uninterrupted(leftDown: leftDown, current: current, now: now)
    }

    /// Looks once when the count must include the starting press. A command that waits for the user, such as the
    /// zone picker, would otherwise take a much later press for the starting one.
    func settle(from now: TimeInterval) {
        guard !settles else { return }
        settles = true
        let wait = max(0, click.counted - now) + 0.01
        Task { @MainActor in
            // The same clock as an event's timestamp, which stands still while the Mac sleeps.
            try? await Task.sleep(for: .seconds(wait), clock: .suspending)
            _ = self.uninterrupted(leftDown: PlacementInput.leftDown, current: PlacementInput.pressCount,
                                   now: PlacementInput.now)
        }
    }
}
