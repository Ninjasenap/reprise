/// Shared proof logic for `ShiftDrag.sample` and `ShiftDrag.latch`. Reads state only through its closures.
@MainActor
enum DragActivation {
    /// Promote any pending shortcut and mark the gesture verified only on `.show`.
    enum Result: Equatable { case hide, wait, cancel, show }

    /// `moving` and `focused` may block on AX, so live input is checked again after each call.
    static func evaluate(verified: Bool, active: Bool, latched: Bool, pending: Bool,
                         live: () -> Bool, held: () -> Bool,
                         moving: () -> Bool, focused: () -> Bool) -> Result {
        // Read the button before the context. An unchanged input counter then
        // proves that the button state belongs to this press, not a later one.
        func interruption() -> Result? {
            let down = held()
            guard live() else { return .cancel }
            return down ? nil : .wait
        }

        // Leave a released button to the queued mouse-up.
        if let stop = interruption() { return stop }
        guard active || latched || pending else { return .hide }
        if verified && !pending { return .show }

        if !verified {
            let moved = moving()
            if let stop = interruption() { return stop }
            // AX motion may still trail the pointer, so the caller can retry.
            guard moved else { return .wait }
        }

        // A real focus change is final, even if the button was released meanwhile.
        guard focused() else { return .cancel }
        return interruption() ?? .show
    }
}
