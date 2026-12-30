import ApplicationServices
import Foundation
import RepriseCore

/// A timed-out AX request may already have reached the Dock. Issue it only once.
/// Poll the original handle instead of looking for a new focused window.
enum DockConfirmation {
    enum Failure: Error, Equatable, LocalizedError {
        case write(Int32), read(Int32), timeout, invalidValue
        /// A window in native full screen has a Space of its own and cannot go to the Dock. Found before any write.
        case fullScreen

        var errorDescription: String? {
            "Fönstrets läge i Dock kunde inte bekräftas. Kontrollera fönstret innan du försöker igen."
        }
    }

    /// Confirmation state for one issued write. Success takes two consecutive
    /// matching samples before the deadline. Callers pause between samples.
    fileprivate struct Progress {
        private let target: Bool
        private let writtenAt: ContinuousClock.Instant
        private var deadline: ContinuousClock.Instant
        private var matched = false

        init(target: Bool, writtenAt: ContinuousClock.Instant, outstanding: Int = 0) {
            self.target = target
            self.writtenAt = writtenAt
            // Dock can serialize animations even after accepting all the setters.
            // Later tickets may need one animation interval per preceding ticket.
            // This changes only the failure deadline. Polling still returns immediately.
            deadline = writtenAt + .milliseconds(900 + min(5, outstanding) * 650)
        }

        mutating func accountForBatch(_ count: Int, at now: ContinuousClock.Instant) {
            // Dock chooses animation order. The first request can finish last.
            guard now - writtenAt < .milliseconds(100), count > 1 else { return }
            deadline = max(deadline, writtenAt + .milliseconds(900 + min(5, count - 1) * 650))
        }

        /// Takes one sample. Returns true once the target state is confirmed.
        mutating func step(
            verifyOwner: () throws -> Void,
            read: () throws -> Bool?,
            now: () -> ContinuousClock.Instant
        ) throws -> Bool {
            guard now() < deadline else { throw Failure.timeout }
            try verifyOwner()
            let observed = try read()
            try verifyOwner()
            guard now() < deadline else { throw Failure.timeout }
            guard observed == target else {
                matched = false
                return false
            }
            if matched { return true }
            matched = true
            return false
        }
    }

    static func change(
        to target: Bool,
        verifyOwner: () throws -> Void,
        write: () -> AXError,
        read: () throws -> Bool?,
        now: () -> ContinuousClock.Instant = { .now },
        pause: () -> Void = { Thread.sleep(forTimeInterval: 0.006) }
    ) throws {
        try verifyOwner()
        try issue(write)
        var progress = Progress(target: target, writtenAt: now())
        while try !progress.step(verifyOwner: verifyOwner, read: read, now: now) {
            pause()
        }
    }

    /// Performs the write exactly once. A busy reply is inconclusive, not a rejection.
    fileprivate static func issue(_ write: () -> AXError) throws {
        let status = write()
        guard status == .success || status == .cannotComplete else { throw Failure.write(status.rawValue) }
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

/// One issued write awaiting confirmation. Only the finish closure owns the ticket.
@MainActor
private final class DockTicket {
    private var progress: DockConfirmation.Progress
    let verifyOwner: @MainActor () throws -> Void
    private let read: @MainActor () throws -> Bool?
    private(set) var outcome: Result<Void, any Error>?
    private(set) var sampled = false

    fileprivate init(progress: DockConfirmation.Progress,
                     verifyOwner: @escaping @MainActor () throws -> Void,
                     read: @escaping @MainActor () throws -> Bool?) {
        self.progress = progress
        self.verifyOwner = verifyOwner
        self.read = read
    }

    fileprivate func joinBatch(_ count: Int, at now: ContinuousClock.Instant) {
        guard outcome == nil, !sampled else { return }
        progress.accountForBatch(count, at: now)
    }

    fileprivate func poll(batchSize: Int, now: () -> ContinuousClock.Instant) {
        guard outcome == nil else { return }
        if !sampled { progress.accountForBatch(batchSize, at: now()) }
        sampled = true
        do {
            if try progress.step(verifyOwner: { try self.verifyOwner() },
                                 read: { try self.read() }, now: now) {
                outcome = .success(())
            }
        } catch {
            outcome = .failure(error)
        }
    }
}

/// Lets the first waiter sample every outstanding ticket, so that animations
/// overlap. Weak entries let the caller abandon a confirmation without orphaned polling.
@MainActor
final class DockConfirmationQueue {
    static let shared = DockConfirmationQueue()

    private struct Entry {
        weak var ticket: DockTicket?
    }

    private var entries: [Entry] = []
    private let now: @MainActor () -> ContinuousClock.Instant
    private let pause: @MainActor () -> Void

    init(now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
         pause: @escaping @MainActor () -> Void = { Thread.sleep(forTimeInterval: 0.006) }) {
        self.now = now
        self.pause = pause
    }

    /// Writes once and returns without reading or waiting.
    func begin(to target: Bool,
               verifyOwner: @escaping @MainActor () throws -> Void,
               write: () -> AXError,
               read: @escaping @MainActor () throws -> Bool?) throws -> DockFinish {
        try verifyOwner()
        try DockConfirmation.issue(write)
        prune()
        let ticket = DockTicket(progress: .init(target: target, writtenAt: now(), outstanding: entries.count),
                                verifyOwner: verifyOwner, read: read)
        entries.append(Entry(ticket: ticket))
        // Requests issued together share the longer deadline, even if the first sample comes late.
        for entry in entries { entry.ticket?.joinBatch(entries.count, at: now()) }
        return DockFinish {
            try self.wait(for: ticket)
            // A previous waiter may already have sampled this ticket twice.
            try ticket.verifyOwner()
        }
    }

    /// Starts one change, or refuses it before anything is asked of the window. `preflight` returns false for a
    /// window that is already in the requested state, and then nothing is written.
    ///
    /// Whatever fails before the setter is called proves that the window is as it was, and is thrown as an
    /// `UnissuedChange`. From the setter on, the outcome is unknown and the error is thrown as it is.
    func begin(to target: Bool,
               preflight: () throws -> Bool,
               verifyOwner: @escaping @MainActor () throws -> Void,
               write: () -> AXError,
               read: @escaping @MainActor () throws -> Bool?) throws -> DockFinish? {
        let needed: Bool
        do { needed = try preflight() } catch {
            throw UnissuedChange(cause: error, outOfTheWay: error as? DockConfirmation.Failure == .fullScreen)
        }
        guard needed else { return nil }
        var issued = false
        do {
            return try begin(to: target, verifyOwner: verifyOwner, write: {
                issued = true
                return write()
            }, read: read)
        } catch {
            guard issued else { throw UnissuedChange(cause: error) }
            throw error
        }
    }

    /// Runs a check that only reads. An app that is animating one window into the Dock may not answer
    /// questions about its other windows. If it was busy, let the changes already issued finish, then
    /// ask once more. Their outcomes stay with their own waiters.
    func retryingWhileBusy<T>(busy: () -> Bool, _ check: () throws -> T) throws -> T {
        do { return try check() } catch {
            prune()
            let pending = entries.compactMap(\.ticket)
            guard busy(), !pending.isEmpty else { throw error }
            for ticket in pending { try? wait(for: ticket) }
            return try check()
        }
    }

    /// Waits for a ticket begun on this queue. Failures of other tickets are
    /// kept for their own waiters.
    private func wait(for ticket: DockTicket) throws {
        while ticket.outcome == nil {
            prune()
            // Pausing before any repeated sample keeps the two matches distinct,
            // even when they are taken by different waiters.
            if entries.contains(where: { $0.ticket?.sampled == true }) { pause() }
            for entry in entries {
                entry.ticket?.poll(batchSize: entries.count, now: { self.now() })
            }
        }
        try ticket.outcome?.get()
    }

    private func prune() {
        entries.removeAll { entry in
            guard let ticket = entry.ticket else { return true }
            return ticket.outcome != nil
        }
    }
}

/// A completion that can run once. It releases everything it captured when run.
@MainActor
final class DockFinish {
    private var body: (@MainActor () throws -> Void)?

    init(_ body: @escaping @MainActor () throws -> Void) {
        self.body = body
    }

    private(set) var isPending = true

    func run() throws {
        guard let body else { throw DockConfirmation.Failure.invalidValue }
        self.body = nil
        defer { isPending = false }
        try body()
    }
}
