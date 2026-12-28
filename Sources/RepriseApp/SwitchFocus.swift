/// Restores focus after a committed switch without silently choosing another window.
@MainActor
enum SwitchFocus {
    /// Focuses the first visible window once and reports whether that same window was confirmed.
    /// An empty or fully minimized list succeeds because there is nothing to focus.
    static func restore<Window>(
        _ windows: [Window],
        uninterrupted: () -> Bool,
        minimized: (Window) throws -> Bool,
        focus: (Window) throws -> Void,
        confirmed: (Window) -> Bool
    ) -> Bool {
        // A failing operation still gets its trailing input check.
        func checked<Value>(_ operation: () throws -> Value) -> Value? {
            guard uninterrupted() else { return nil }
            let value = try? operation()
            return uninterrupted() ? value : nil
        }

        for window in windows {
            guard let isMinimized = checked({ try minimized(window) }) else { return false }
            if isMinimized { continue }

            guard checked({ try focus(window) }) != nil else { return false }
            return checked({ confirmed(window) }) == true
        }
        return true
    }
}
