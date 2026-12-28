import Foundation

/// Opens, binds and optionally remembers a newly created document.
/// Call only after the file has been created. Every step runs at most once.
@MainActor
enum NewDocumentFlow {
    enum Outcome: Equatable {
        /// The binding was not confirmed.
        case unconfirmed
        /// The binding was confirmed and no reference was requested.
        case bound
        /// The binding was confirmed, but saving the reference was not.
        case referenceUnconfirmed
        /// Both the binding and the saved reference were confirmed.
        case remembered
    }

    static func finish<Window>(
        reference: NewDocumentReference?,
        validate: @MainActor () throws -> Void,
        open: @MainActor () async throws -> Window,
        verify: @MainActor (Window) throws -> Void,
        bind: @MainActor (Window, () throws -> Void) throws -> Void,
        save: @MainActor (NewDocumentReference) throws -> Void
    ) async -> Outcome {
        func checkState() throws {
            try Task.checkCancellation()
            try validate()
            try Task.checkCancellation()
        }

        // Verification may block, so the state is checked again afterwards.
        func check(_ window: Window) throws {
            try checkState()
            try verify(window)
            try checkState()
        }

        let window: Window
        do {
            try checkState()
            window = try await open()
            try check(window)

            // Stays false if bind skips the callback or swallows its error.
            var checked = false
            // The synchronous callback borrows the two non-escaping checks.
            try withoutActuallyEscaping(bind) { performBinding in
                try performBinding(window) {
                    checked = false
                    try check(window)
                    checked = true
                }
            }
            guard checked else { return .unconfirmed }
        } catch {
            return .unconfirmed
        }

        // From here on the binding is confirmed, whatever happens to the reference.
        guard let reference else { return .bound }
        do {
            try check(window)
            try save(reference)
            return .remembered
        } catch {
            return .referenceUnconfirmed
        }
    }
}
