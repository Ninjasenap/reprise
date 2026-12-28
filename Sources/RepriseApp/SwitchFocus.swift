import RepriseMac

/// Restores focus after a committed switch without silently choosing another window.
@MainActor
enum SwitchFocus {
    /// Focuses the first visible window once and reports whether that same window was confirmed.
    /// An empty or fully minimized list succeeds because there is nothing to focus.
    static func restore<Window>(
        _ windows: [Window],
        uninterrupted: () -> Bool,
        attempt: (Window) throws -> SwitchAttempt,
        confirmed: (Window) -> Bool
    ) -> Bool {
        // A failing operation still gets its trailing input check.
        func checked<Value>(_ operation: () throws -> Value) -> Value? {
            guard uninterrupted() else { return nil }
            let value = try? operation()
            return uninterrupted() ? value : nil
        }

        for window in windows {
            guard let result = checked({ try attempt(window) }) else { return false }
            if result == .minimized { continue }
            return checked({ confirmed(window) }) == true
        }
        return true
    }
}
