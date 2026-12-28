/// Decides which preview evidence is available for the current press.
@MainActor
enum DragActivation {
    /// Promote any pending shortcut and mark the gesture verified only on `.show`.
    /// `.hint` permits a provisional preview on a curved path and cannot authorize a drop.
    enum Result: Equatable { case hide, wait, cancel, hint, show }

    /// `moving` and `focused` may block on AX, so live input is checked again after each call.
    /// Both preview callbacks reuse the existing read. Neither may issue an AX request.
    static func evaluate(verified: Bool, active: Bool, latched: Bool, pending: Bool,
                         live: () -> Bool, held: () -> Bool,
                         moving: () -> Bool, focused: () -> Bool,
                         retryBaseline: () -> Void = {}, hint: () -> Bool = { false }) -> Result {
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

        var result = Result.show
        if !verified {
            let moved = moving()
            if let stop = interruption() { return stop }
            if !moved {
                // AX motion may still trail the pointer, so the caller can retry.
                // Only a directly held modifier may preview before that proof.
                guard active, !latched, !pending else { return .wait }
                guard hint() else {
                    // A retry can only help later probes. This one still lacks motion.
                    retryBaseline()
                    return .wait
                }
                result = .hint
            }
        }

        // A real focus change is final, even if the button was released meanwhile.
        guard focused() else { return .cancel }
        return interruption() ?? result
    }
}
