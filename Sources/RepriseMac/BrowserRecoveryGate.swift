/// Fail-closed validation of an explicitly selected browser window. The caller runs it once after
/// lookup consent, then again with the exact reviewed candidate after the second approval.
@MainActor
package enum BrowserRecoveryGate {
    private static func requireCurrent(_ stillCurrent: @MainActor () -> Bool) throws {
        try Task.checkCancellation()
        guard stillCurrent() else { throw ProjectBrowser.Failure.changed }
    }

    /// Inspect, verify and recheck one candidate, confirming the scope around every step.
    /// A step's error is relevant only while its scope remains current.
    static func validate<Candidate>(
        stillCurrent: @MainActor () -> Bool,
        inspect: @MainActor () throws -> Candidate,
        verify: @MainActor (Candidate) async throws -> Void,
        recheck: @MainActor (Candidate) throws -> Void
    ) async throws -> Candidate {
        try requireCurrent(stillCurrent)
        do {
            let candidate = try inspect()
            try requireCurrent(stillCurrent)
            try await verify(candidate)
            try requireCurrent(stillCurrent)
            try recheck(candidate)
            try requireCurrent(stillCurrent)
            return candidate
        } catch {
            try requireCurrent(stillCurrent)
            throw error
        }
    }

    /// Synchronously commit one approved window. Nothing can suspend between the final recheck and
    /// retention. `link` changes the scope itself, so the scope is not checked after it succeeds.
    static func commit<Window>(
        stillCurrent: @MainActor () -> Bool,
        confirmCatalogue: @MainActor () throws -> Void,
        recheck: @MainActor () throws -> Window,
        link: @MainActor (Window) throws -> Void,
        retain: @MainActor (Window) -> Void
    ) throws {
        try requireCurrent(stillCurrent)
        let window: Window
        do {
            try confirmCatalogue()
            try requireCurrent(stillCurrent)
            window = try recheck()
            try requireCurrent(stillCurrent)
        } catch {
            try requireCurrent(stillCurrent)
            throw error
        }
        try link(window)
        retain(window)
    }

    /// `all` holds the linked windows. True only when none of them is the selected window or
    /// belongs to its process.
    package static func isUnclaimed<Window: AnyObject>(
        _ selected: Window,
        among all: [Window],
        sameApplication: (Window, Window) -> Bool
    ) -> Bool {
        !all.contains { $0 === selected || sameApplication(selected, $0) }
    }
}
