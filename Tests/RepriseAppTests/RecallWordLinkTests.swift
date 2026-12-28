import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
@Suite("Reusing a linked Word window")
struct RecallWordLinkTests {
    enum Failure: Error, Equatable { case stale, ambiguous, unverified, focus, extraLookup }
    enum Step: Equatable, Sendable { case start, lookup, verify, relookup, focus }

    @MainActor final class Window {
        let document = "synthetic-document"
        let isWord: Bool
        init(isWord: Bool = true) { self.isWord = isWord }
    }

    @MainActor final class Harness {
        var lookups: [Result<Window?, Failure>]
        var staleDuring: Step?
        var focusFails = false
        private(set) var steps: [Step] = []
        private(set) var verified: [Window] = []
        private(set) var focused: [Window] = []

        init(_ lookups: Result<Window?, Failure>...) { self.lookups = lookups }

        func run() async throws -> Bool {
            try await ResourceRecall.reuseWord(
                check: { try self.check() }, lookup: { try self.lookup() },
                verify: { try await self.verify($0) }, focus: { try self.focus($0) })
        }
        private func check() throws {
            try Task.checkCancellation()
            guard let staleDuring else { return }
            if staleDuring == .start || steps.contains(staleDuring) { throw Failure.stale }
        }
        private func lookup() throws -> Window? {
            steps.append(steps.contains(.lookup) ? .relookup : .lookup)
            guard !lookups.isEmpty else { throw Failure.extraLookup }
            return try lookups.removeFirst().get()
        }
        private func verify(_ window: Window) async throws {
            steps.append(.verify)
            verified.append(window)
            await Task.yield()
            guard window.isWord else { throw Failure.unverified }
        }
        private func focus(_ window: Window) throws {
            steps.append(.focus)
            focused.append(window)
            if focusFails { throw Failure.focus }
        }
    }

    @Test func focusesTheVerifiedHandleOnce() async throws {
        let window = Window()
        let h = Harness(.success(window), .success(window))
        #expect(try await h.run())
        #expect(h.steps == [.lookup, .verify, .relookup, .focus])
        #expect(h.verified.first === window && h.focused.first === window)
    }

    @Test func initialAbsenceAllowsOrdinaryOpening() async throws {
        let h = Harness(.success(nil))
        #expect(try await h.run() == false)
        #expect(h.steps == [.lookup])
    }

    @Test func staleScopeOverridesInitialAbsence() async {
        let h = Harness(.success(nil))
        h.staleDuring = .lookup
        await #expect(throws: Failure.stale) { _ = try await h.run() }
        #expect(h.steps == [.lookup])
    }

    @Test(arguments: [Step.start, .lookup, .verify, .relookup])
    func staleScopeStopsBeforeTheNextStep(stage: Step) async {
        let window = Window(), order: [Step] = [.lookup, .verify, .relookup]
        let h = Harness(.success(window), .success(window))
        h.staleDuring = stage
        await #expect(throws: Failure.stale) { _ = try await h.run() }
        let count = stage == .start ? 0 : (order.firstIndex(of: stage) ?? order.count) + 1
        let expected = Array(order.prefix(count))
        #expect(h.steps == expected)
    }

    @Test func cancellationHasNoEffects() async {
        let h = Harness(.success(nil))
        let task = Task { try await h.run() }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(h.steps.isEmpty)
    }

    @Test func ambiguityThrowsAtEitherLookup() async {
        let first = Harness(.failure(.ambiguous))
        await #expect(throws: Failure.ambiguous) { _ = try await first.run() }
        #expect(first.steps == [.lookup])
        let second = Harness(.success(Window()), .failure(.ambiguous))
        await #expect(throws: Failure.ambiguous) { _ = try await second.run() }
        #expect(second.steps == [.lookup, .verify, .relookup])
    }

    @Test func alternateEditorWithSameDocumentIsRejected() async {
        let editor = Window(isWord: false), word = Window()
        #expect(editor.document == word.document)
        let h = Harness(.success(editor), .success(word))
        await #expect(throws: Failure.unverified) { _ = try await h.run() }
        #expect(h.steps == [.lookup, .verify] && h.verified.first === editor)
    }

    @Test(arguments: [true, false])
    func missingOrReplacedLinkThrows(replaced: Bool) async {
        let h = Harness(.success(Window()), .success(replaced ? Window() : nil))
        await #expect(throws: (any Error).self) { _ = try await h.run() }
        #expect(h.steps == [.lookup, .verify, .relookup])
    }

    @Test func anUnverifiedLinkCannotRequestWordOrDeliverEdgeLinks() async throws {
        let resources = try ProjectResources(
            tabs: ["https://example.test/one"], chat: nil,
            document: URL(fileURLWithPath: "/synthetic/Sample.docx", isDirectory: false))
        let alternate = Window(isWord: false)
        let h = Harness(.success(alternate))
        var opens = 0, deliveries = 0
        await #expect(throws: ResourceRecall.Failure.word) {
            _ = try await ResourceRecall.sequence(
                resources, mode: .send, check: {}, validateBrowser: {},
                showWord: { if try await h.run() == false { opens += 1 } },
                showBrowser: {
                    opens += 1
                    return 7
                },
                sendLinks: { _ in
                    deliveries += 1
                    return true
                })
        }
        #expect(h.steps == [.lookup, .verify])
        #expect(h.focused.isEmpty && opens == 0 && deliveries == 0)
    }

    @Test func failedFocusThrowsWithoutRetry() async {
        let window = Window()
        let h = Harness(.success(window), .success(window))
        h.focusFails = true
        await #expect(throws: Failure.focus) { _ = try await h.run() }
        #expect(h.steps == [.lookup, .verify, .relookup, .focus])
    }
}
