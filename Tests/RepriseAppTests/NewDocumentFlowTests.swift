import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

private enum Event: Equatable { case validate, open, verify, bind, bindReturn, save }
private enum BindMode { case once, absent, swallowed, repeatedSwallowed }
private struct SyntheticFailure: Error {}
@MainActor private final class SyntheticWindow {}

/// Full event order when a reference is supplied and every step succeeds.
private let fullPath: [Event] = [
    .validate, .open, .validate, .verify, .validate,        // 0...4
    .bind, .validate, .verify, .validate, .bindReturn,      // 5...9
    .validate, .verify, .validate, .save,                   // 10...13
]

/// Records each step and injects one fault at a chosen event index.
@MainActor private final class Probe {
    let window = SyntheticWindow()
    let reference: NewDocumentReference
    var mode = BindMode.once
    var failAt: Int?
    var staleAt: Int?
    var cancelAt: Int?
    private(set) var events: [Event] = []
    private(set) var saved: [NewDocumentReference] = []
    private var isStale = false

    init() throws {
        let book = try ProjectBook(names: ["Test", "Other"])
        let file = URL(fileURLWithPath: "/Synthetic/Blank.docx", isDirectory: false)
        reference = try #require(NewDocumentReference(
            file: file, book: book, revision: 1, visit: UUID(), generation: 1))
    }

    func finish(remember: Bool = true) async -> NewDocumentFlow.Outcome {
        await NewDocumentFlow.finish(
            reference: remember ? reference : nil,
            validate: { try self.record(.validate) },
            open: {
                try self.record(.open)
                await Task.yield()
                return self.window
            },
            verify: { window in
                #expect(window === self.window)
                try self.record(.verify)
            },
            bind: { window, confirm in
                #expect(window === self.window)
                try self.bind(confirm)
            },
            save: { reference in
                self.saved.append(reference)
                try self.record(.save)
            })
    }

    private func bind(_ confirm: () throws -> Void) throws {
        try record(.bind)
        switch mode {
        case .once: try confirm()
        case .absent: break
        case .swallowed: try? confirm()
        case .repeatedSwallowed:
            try confirm()
            try? confirm()
        }
        try record(.bindReturn)
    }

    private func record(_ event: Event) throws {
        let index = events.count
        events.append(event)
        if event == .validate && isStale { throw SyntheticFailure() }
        if index == staleAt { isStale = true }
        if index == cancelAt { withUnsafeCurrentTask { $0?.cancel() } }
        if index == failAt { throw SyntheticFailure() }
    }
}

@MainActor struct NewDocumentFlowTests {
    @Test func savesExactReferenceOnceInOrder() async throws {
        let probe = try Probe()
        #expect(await probe.finish() == .remembered)
        #expect(probe.events == fullPath)
        #expect(probe.saved == [probe.reference])
    }

    @Test func optOutBindsWithoutSaving() async throws {
        let probe = try Probe()
        #expect(await probe.finish(remember: false) == .bound)
        #expect(probe.events == Array(fullPath.prefix(10)))
        #expect(probe.saved.isEmpty)
    }

    /// Covers every throwing step, including bind failing after a good check (9)
    /// and an uncertain save (13), which must not be retried.
    @Test(arguments: 0...13)
    func thrownFailureStopsImmediately(step: Int) async throws {
        let probe = try Probe()
        probe.failAt = step
        #expect(await probe.finish() == (step < 10 ? .unconfirmed : .referenceUnconfirmed))
        #expect(probe.events == Array(fullPath.prefix(step + 1)))
        #expect(probe.saved == (step == 13 ? [probe.reference] : []))
    }

    /// The step itself succeeds, but the next validation must notice stale state.
    @Test(arguments: [1, 3, 5, 7, 9, 11])
    func staleStateStopsAtNextValidation(step: Int) async throws {
        let probe = try Probe()
        probe.staleAt = step
        let stop = try #require(fullPath.indices.first {
            $0 > step && fullPath[$0] == .validate
        })
        #expect(await probe.finish() == (stop < 10 ? .unconfirmed : .referenceUnconfirmed))
        #expect(probe.events == Array(fullPath.prefix(stop + 1)))
        #expect(probe.saved.isEmpty)
    }

    @Test func absentCallbackRefuses() async throws {
        let probe = try Probe()
        probe.mode = .absent
        #expect(await probe.finish() == .unconfirmed)
        #expect(probe.events == Array(fullPath.prefix(6)) + [.bindReturn])
        #expect(probe.saved.isEmpty)
    }

    @Test func swallowedCallbackFailureRefuses() async throws {
        let probe = try Probe()
        probe.mode = .swallowed
        probe.failAt = 7
        #expect(await probe.finish() == .unconfirmed)
        #expect(probe.events == Array(fullPath.prefix(8)) + [.bindReturn])
        #expect(probe.saved.isEmpty)
    }

    @Test func repeatedCallbackWithLastFailureSwallowedRefuses() async throws {
        let probe = try Probe()
        probe.mode = .repeatedSwallowed
        probe.failAt = 10 // Verify inside the second callback.
        #expect(await probe.finish() == .unconfirmed)
        #expect(probe.events == Array(fullPath.prefix(9)) + [.validate, .verify, .bindReturn])
        #expect(probe.saved.isEmpty)
    }

    /// Each operation before save may return normally after cancellation,
    /// including validation itself. Only cancel a child, never the test task.
    @Test(arguments: 0...12)
    func cancellationStopsBeforeTheNextStep(step: Int) async throws {
        let probe = try Probe()
        probe.cancelAt = step
        let child = Task { @MainActor in await probe.finish() }
        // At step 9 the caller already finished linking the window.
        #expect(await child.value == (step < 9 ? .unconfirmed : .referenceUnconfirmed))
        #expect(probe.events == Array(fullPath.prefix(step + 1)))
        #expect(probe.saved.isEmpty)
        #expect(!Task.isCancelled)
    }
}
