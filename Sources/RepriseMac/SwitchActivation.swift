import ApplicationServices
import Foundation

package enum SwitchAttempt: Equatable { case minimized, activated }

/// What an app answers about focus after it has been sent an activation.
package enum SwitchReading: Equatable, Sendable {
    /// The app is frontmost and the retained window is its focused one.
    case confirmed
    /// The app answered, but it is not frontmost yet or has another focused window. A later read can differ.
    case pending
    /// No complete answer. The read can have taken as long as the app's timeout, so it is not repeated.
    case unavailable
}

/// Stateless sequencing and confirmation of focus for a retained window.
@MainActor
enum SwitchActivation {
    /// Batch order required by `matches(status:values:isWindow:)`.
    static let attributes: [String] = [
        kAXFrontmostAttribute, kAXFocusedWindowAttribute
    ]

    private enum Failure: Error { case inputChanged, unsuitableWindow, batchUnavailable }

    /// Strictly validate visible candidates. Minimized windows need only role and minimized.
    static func candidate(copy: ([String]) -> (AXError, CFArray?)) throws -> Bool {
        guard let minimized = try DockReadback.read(
            restoring: true, copy: copy,
            legacy: { _ in throw Failure.batchUnavailable }
        ) else { throw Failure.unsuitableWindow }
        return minimized
    }

    /// Issues each effect at most once. The first problem aborts the sequence.
    static func perform(
        verify: () throws -> Void,
        unchanged: () -> Bool,
        candidate: () throws -> Bool,
        legacyMinimized: () throws -> Bool,
        observe: (Bool) -> Void,
        sample: () throws -> VisibilitySample,
        raise: () throws -> Void,
        activate: () throws -> Void
    ) throws -> SwitchAttempt {
        // Input is checked last so that it is the closest check to each effect.
        func check() throws {
            try verify()
            guard unchanged() else { throw Failure.inputChanged }
        }

        func prepare() throws {
            try check()
            let visibility = try sample()
            guard visibility.standard, !visibility.minimized, !visibility.fullScreen else {
                throw Failure.unsuitableWindow
            }
            try check()
        }

        try check()
        let initial = Result { try candidate() }
        try check()
        do {
            let minimized = try initial.get()
            observe(minimized)
            if minimized { return .minimized }
        } catch Failure.batchUnavailable {
            // Only a bufferless unimplemented batch allows the ordinary observation.
            // It already updates Dock policy, but cannot authorize a raise.
            let minimized = try legacyMinimized()
            try check()
            if minimized { return .minimized }
            try prepare()
        }
        try raise()

        try prepare()
        try activate()

        try check()
        return .activated
    }

    /// Confirms focus only from a complete batch read from the retained owner's AX application.
    /// `isWindow` must verify both the type and the identity of the focused window.
    static func matches(
        status: AXError,
        values: CFArray?,
        isWindow: (CFTypeRef) -> Bool
    ) -> Bool {
        reading(status: status, values: values, isWindow: isWindow) == .confirmed
    }

    /// The same read in three parts. Only a complete batch whose first field is a boolean counts as an answer.
    /// An activation is a request that the app acts on later, so an answered "not frontmost" or another focused
    /// window is `pending` and may be read again. Anything else is `unavailable`.
    static func reading(
        status: AXError,
        values: CFArray?,
        isWindow: (CFTypeRef) -> Bool
    ) -> SwitchReading {
        guard status == .success, let values,
              CFArrayGetCount(values) == attributes.count,
              CFArrayGetValueAtIndex(values, 0) != nil,
              CFArrayGetValueAtIndex(values, 1) != nil
        else { return .unavailable }
        let fields = values as NSArray
        let frontmost = fields[0] as AnyObject
        let window = fields[1] as AnyObject
        guard CFGetTypeID(frontmost) == CFBooleanGetTypeID() else { return .unavailable }
        guard (frontmost as? Bool) == true, CFGetTypeID(window) != CFNullGetTypeID() else { return .pending }
        return isWindow(window) ? .confirmed : .pending
    }
}
