import AppKit

/// Checks for new left clicks throughout a placement or undo. Never records pointer positions.
package struct PlacementInput {
    private let press: UInt32
    private let idle: Bool

    package init(press: UInt32, leftDown: Bool) {
        self.press = press
        idle = !leftDown
    }

    package func uninterrupted(leftDown: Bool, current: UInt32) -> Bool {
        idle && !leftDown && current == press
    }

    @MainActor private static var pressCount: UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
    }

    @MainActor package static func capture() -> Self {
        Self(press: pressCount, leftDown: NSEvent.pressedMouseButtons & 1 != 0)
    }

    /// Check the counter last. A complete click may fit inside one blocking AX call.
    @MainActor package var unchanged: Bool {
        uninterrupted(leftDown: NSEvent.pressedMouseButtons & 1 != 0, current: Self.pressCount)
    }
}
