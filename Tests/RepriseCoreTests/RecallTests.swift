import Testing
@testable import RepriseCore

struct RecallTests {
    private let a = Recall.Project(context: 1, id: 7)
    private let b = Recall.Project(context: 2, id: 7)
    private let question = "Ta fram fönster för att jag ska kunna jobba med projekt A"
    private let cli = 1
    private let mcp = 2

    private func fixture(other: String = "projekt B") -> Recall {
        let items: [Recall.Reference] = [
            .init(id: 1, role: .browser), .init(id: 2, role: .document),
            .init(id: 3, role: .conversation, available: false)
        ]
        var desk = Recall(aliases: [a: "projekt A", b: other], references: [a: items, b: items])
        desk.grant([.open, .reuse], to: cli, for: a)
        return desk
    }

    @Test("A1. Filter grants before resolving aliases and preview without effects")
    func resolve() throws {
        var desk = fixture(other: "projekt A")
        let plan = try #require(desk.preview(question, as: cli, display: 1))
        #expect(plan == desk.preview(question, as: cli, display: 1))
        #expect(plan == fixture().preview(question, as: cli, display: 1))
        #expect(plan.scope.project == a)
        #expect(plan.steps.map(\.action) == [.open, .open, .skipMissing])
        #expect(desk.preview(question, as: mcp, display: 1) == nil)
        #expect(fixture().preview("projekt B", as: cli, display: 1) == nil)
        desk.grant([], to: cli, for: b)
        #expect(desk.preview(question, as: cli, display: 1) == nil)
        #expect(desk.effects.isEmpty)
    }

    @Test("A2. Approval and manual placement compete by recency within one scope")
    func precedence() throws {
        var desk = fixture()
        let scope = try #require(desk.preview(question, as: cli, display: 1)).scope
        desk.record(.learning(true), in: scope)
        for visit in 1...3 { desk.record(.completedDrag(.halfMiddle, visit: visit), in: scope) }
        desk.record(.completedDrag(.wideMiddle, visit: 4), in: scope)
        desk.record(.approve, in: scope)
        let approved = desk.preview(question, as: cli, display: 1)
        #expect(approved?.choice == Recall.Choice(layout: .halfMiddle, source: .approval))
        desk.record(.completedDrag(.broadMiddle, visit: 5), in: scope)
        desk.record(.shortcut, in: scope)
        #expect(desk.preview(question, as: cli, display: 1)?.choice == .init(layout: .broadMiddle, source: .manual))
        desk.record(.pin(.halfMiddle), in: scope)
        desk.record(.completedDrag(.broadMiddle, visit: 6), in: scope)
        #expect(desk.preview(question, as: cli, display: 1, explicit: .thirds)?.choice.source == .explicit)
        #expect(desk.preview(question, as: cli, display: 1)?.choice == .init(layout: .halfMiddle, source: .pin))
        desk.grant([], to: cli, for: b)
        #expect(desk.preview("projekt B", as: cli, display: 1)?.choice.source == .fallback)
        #expect(desk.preview(question, as: cli, display: 2)?.choice.source == .fallback)
        #expect(desk.history(.init(project: a, display: 1, roles: [.browser])).observationCount == 0)
    }

    @Test("A3. A receipt survives manual changes but pending work becomes stale")
    func staleAndCancelled() throws {
        var desk = fixture()
        let plan = try #require(desk.preview(question, as: cli, display: 1))
        let first = desk.apply(plan, as: cli, requestID: 1, index: 0)
        #expect(first == .applied(plan.steps[0]))
        desk.record(.completedDrag(.thirds, visit: 1), in: plan.scope)
        #expect(desk.apply(plan, as: cli, requestID: 1, index: 0) == first)
        #expect(desk.apply(plan, as: cli, requestID: 1, index: 1) == .stale)
        #expect(desk.apply(plan, as: cli, requestID: 2, index: 0) == .stale)
        #expect(desk.effects == [plan.steps[0]])
        let fresh = try #require(desk.preview(question, as: cli, display: 1))
        #expect(fresh.steps[0].action == .reuse)
        #expect(desk.apply(fresh, as: cli, requestID: 3, index: 0) == .applied(fresh.steps[0]))
        desk.cancel(3, as: cli)
        #expect(desk.apply(fresh, as: cli, requestID: 3, index: 0) == .applied(fresh.steps[0]))
        #expect(desk.apply(fresh, as: cli, requestID: 3, index: 1) == .cancelled)
        #expect(desk.effects.count == 2)
    }

    @Test("A3. Cancellation before step zero belongs only to that caller and request")
    func cancelBeforeFirstStep() throws {
        var desk = fixture()
        desk.grant([.open, .reuse], to: mcp, for: a)
        let delayed = try #require(desk.preview(question, as: cli, display: 1))
        desk.cancel(11, as: cli)
        for _ in 0..<2 {
            #expect(desk.apply(delayed, as: cli, requestID: 11, index: 0) == .cancelled)
        }
        #expect(desk.effects.isEmpty)
        #expect(!desk.isOpen(1, in: a))

        let otherCaller = try #require(desk.preview(question, as: mcp, display: 1))
        #expect(desk.apply(otherCaller, as: mcp, requestID: 11, index: 0) == .applied(otherCaller.steps[0]))
        let otherRequest = try #require(desk.preview(question, as: cli, display: 1))
        #expect(desk.apply(otherRequest, as: cli, requestID: 12, index: 0) == .applied(otherRequest.steps[0]))
        #expect(desk.effects.count == 2)
    }

    @Test("A3. Bind a request to one caller, display, layout and ordered plan")
    func bind() throws {
        var desk = fixture()
        desk.grant([.open, .reuse], to: mcp, for: a)
        let plan = try #require(desk.preview(question, as: cli, display: 1))
        let otherDisplay = try #require(desk.preview(question, as: cli, display: 2))
        let otherLayout = try #require(desk.preview(question, as: cli, display: 1, explicit: .thirds))
        #expect(desk.apply(plan, as: mcp, requestID: 1, index: 0) == .denied)
        #expect(desk.apply(plan, as: cli, requestID: 1, index: 1) == .denied)
        #expect(desk.apply(plan, as: cli, requestID: 1, index: 0) == .applied(plan.steps[0]))
        for altered in [otherDisplay, otherLayout] {
            #expect(desk.apply(altered, as: cli, requestID: 1, index: 1) == .denied)
        }
        desk.cancel(1, as: mcp)
        #expect(desk.apply(plan, as: cli, requestID: 1, index: 1) == .applied(plan.steps[1]))
        #expect(desk.apply(plan, as: cli, requestID: 1, index: 2) == .skipped)
        for index in 0...1 {
            #expect(desk.apply(plan, as: cli, requestID: 1, index: index) == .applied(plan.steps[index]))
        }
        #expect(desk.effects == Array(plan.steps.prefix(2)))
    }

    @Test("A4. Preview grants never authorise execution through either synthetic caller")
    func previewAccess() throws {
        var desk = fixture()
        for caller in [cli, mcp] {
            desk.grant([], to: caller, for: a)
            let plan = try #require(desk.preview(question, as: caller, display: 1))
            #expect(desk.apply(plan, as: caller, requestID: 1, index: 0) == .denied)
        }
        #expect(desk.effects.isEmpty)
    }

    @Test("A4. Reject a mixed plan before even the permitted step runs")
    func partialGrant() throws {
        var desk = fixture()
        let plan = try #require(desk.preview(question, as: cli, display: 1))
        #expect(desk.apply(plan, as: cli, requestID: 1, index: 0) == .applied(plan.steps[0]))
        desk.grant([.reuse], to: mcp, for: a)
        let mixed = try #require(desk.preview(question, as: mcp, display: 1))
        #expect(mixed.steps.map(\.action) == [.reuse, .open, .skipMissing])
        #expect(desk.apply(mixed, as: mcp, requestID: 2, index: 0) == .denied)
        #expect(desk.effects.count == 1)
    }

    @Test("A5. Forget a missing reference and a live document without closing the document")
    func forget() throws {
        var desk = fixture()
        let inventory = try #require(desk.preview(question, as: cli, display: 1))
        desk.forget(3, in: a)
        let current = try #require(desk.preview(question, as: cli, display: 1))
        #expect(current.steps.map(\.reference) == [1, 2])
        #expect(inventory.steps.last == .init(reference: 3, action: .skipMissing))
        #expect(desk.apply(inventory, as: cli, requestID: 1, index: 0) == .stale)
        #expect(desk.effects.isEmpty)
        for index in current.steps.indices {
            #expect(desk.apply(current, as: cli, requestID: 2, index: index) == .applied(current.steps[index]))
        }
        desk.forget(2, in: a)
        #expect(desk.preview(question, as: cli, display: 1)?.steps.map(\.reference) == [1])
        #expect(desk.isOpen(2, in: a))
        #expect(!desk.isOpen(2, in: b))
    }

    @Test("A7. Revocation suppresses both delayed effects and cached results")
    func revoke() throws {
        var desk = fixture()
        let plan = try #require(desk.preview(question, as: cli, display: 1))
        #expect(desk.apply(plan, as: cli, requestID: 1, index: 0) == .applied(plan.steps[0]))
        desk.grant(nil, to: cli, for: a)
        #expect(desk.apply(plan, as: cli, requestID: 1, index: 1) == .denied)
        #expect(desk.apply(plan, as: cli, requestID: 1, index: 0) == .denied)
        desk.grant([.open, .reuse], to: cli, for: a)
        #expect(desk.apply(plan, as: cli, requestID: 1, index: 1) == .denied)
        #expect(desk.effects.count == 1)
    }

    @Test("A8. Only comparable deliberate adjustments on distinct visits contribute")
    func learning() {
        var history = Recall.History()
        history.record(.completedDrag(.halfMiddle, visit: 0))
        history.record(.learning(true))
        for visit in [1, 1, 2] { history.record(.completedDrag(.halfMiddle, visit: visit)) }
        for event in [Recall.Event.automatic, .undo, .uncertain, .shortcut] { history.record(event) }
        #expect(history.observationCount == 2)
        #expect(history.suggestion == nil)
        history.record(.completedDrag(.thirds, visit: 3))
        #expect(history.suggestion == nil)
        history.record(.completedDrag(.halfMiddle, visit: 3))
        #expect(history.suggestion == .halfMiddle)
        let before = history.choose(fallback: .wideMiddle)
        history.record(.dismiss)
        #expect(history.suggestion == nil)
        #expect(history.choose(fallback: .wideMiddle) == before)
        history.record(.completedDrag(.halfMiddle, visit: 4))
        #expect(history.suggestion == nil)
        #expect(history.observationCount == 1)
        history.record(.reset)
        #expect(history.observationCount == 0)
        #expect(history.suggestion == nil)
    }
}
