import ApplicationServices
import Foundation

/// A timed-out AX request may already have reached the Dock. Issue it only once.
/// Poll the original handle instead of looking for a new focused window.
enum DockConfirmation {
    enum Failure: Error, Equatable, LocalizedError {
        case write(Int32), read(Int32), timeout, invalidValue

        var errorDescription: String? {
            "Fönstrets läge i Dock kunde inte bekräftas. Kontrollera fönstret innan du försöker igen."
        }
    }

    static func change(
        to target: Bool,
        verifyOwner: () throws -> Void,
        write: () -> AXError,
        read: () throws -> Bool?,
        now: () -> ContinuousClock.Instant = { .now },
        pause: () -> Void = { Thread.sleep(forTimeInterval: 0.02) }
    ) throws {
        try verifyOwner()
        let status = write()
        guard status == .success || status == .cannotComplete else { throw Failure.write(status.rawValue) }
        let deadline = now() + .milliseconds(900)
        var matched = false
        while now() < deadline {
            try verifyOwner()
            let observed = try read()
            try verifyOwner()
            guard now() < deadline else { break }
            if observed == target {
                if matched { return }
                matched = true
            } else {
                matched = false
            }
            pause()
        }
        throw Failure.timeout
    }

    /// Missing values and timeouts are inconclusive during an animation. Invalid
    /// handles and unsupported attributes are terminal, even just after a write.
    static func sample(_ status: AXError, _ raw: CFTypeRef?) throws -> CFTypeRef? {
        if status == .cannotComplete || status == .noValue { return nil }
        guard status == .success else { throw Failure.read(status.rawValue) }
        guard let raw else { throw Failure.invalidValue }
        return raw
    }
}
