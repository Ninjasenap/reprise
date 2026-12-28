/// Decides whether zones are visible for the current press.
@MainActor
enum DragActivation {
    /// Promote any pending shortcut only on `.show`.
    enum Result: Equatable { case hide, wait, cancel, show }

    /// `focused` may block on AX, so live input is checked again after each call. It returns nil
    /// while the pressed window cannot be confirmed yet, and false when it must not be used.
    static func evaluate(verified: Bool, active: Bool, latched: Bool, pending: Bool,
                         live: () -> Bool, held: () -> Bool,
                         moving: () -> Bool, focused: () -> Bool?) -> Result {
        // Read the button before the context, so a lost context always wins.
        func interruption() -> Result? {
            let down = held()
            guard live() else { return .cancel }
            return down ? nil : .wait
        }

        // Leave a released button to the queued mouse-up.
        if let stop = interruption() { return stop }
        guard active || latched || pending else { return .hide }
        if verified && !pending { return .show }
        // Nothing is shown before the window has followed the pointer.
        guard verified || moving() else { return interruption() ?? .wait }
        if let stop = interruption() { return stop }

        // A refused window or a real focus change is final, even if the button was released meanwhile.
        guard let answer = focused() else { return interruption() ?? .wait }
        guard answer else { return .cancel }
        return interruption() ?? .show
    }
}
