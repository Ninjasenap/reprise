import CoreGraphics
import Foundation
import RepriseCore
import Testing

struct WorkspaceModelTests {
    typealias Window = WorkspaceModel.WindowID
    private let app = "fixture.editor"
    private let lifetime = UUID()

    private func window(_ number: Int, process: UUID? = nil) -> Window {
        Window(app: app, processLifetime: process ?? lifetime, number: number)
    }

    @Test func W1_sameTitlesAndBundleIdentifiersNeverIdentifyWindows() {
        let other = UUID()
        var observations = [window(1), window(2), window(1, process: other), window(2, process: other)]
            .map { (window: $0, title: "Repeated") }
        var model = WorkspaceModel(named: "A")
        let a = model.active
        let b = model.create("B")
        for (index, item) in observations.enumerated() {
            model.switchTo(index.isMultiple(of: 2) ? a : b)
            model.attach(item.window)
        }
        observations.reverse()
        observations[1].title = "Renamed"
        for item in observations {
            #expect(model.owners[item.window] == (item.window.number == 1 ? a : b))
        }
        #expect(model.owners.count == 4)
        #expect(model.owners[window(1, process: UUID())] == nil)
        model.detach(window(2))
        #expect(model.owners[window(2, process: other)] == b)
    }

    @Test func openIsLocalAndCoalescedWhileNewIsExplicit() {
        var model = WorkspaceModel(named: "A")
        model.attach(window(1))
        let a = model.active
        let b = model.create("B")
        model.switchTo(b)
        guard case let .request(ticket) = model.open(app) else {
            Issue.record("Expected B launch")
            return
        }
        #expect(model.open(app) == .pending(ticket))
        #expect(model.resolve(ticket, candidates: [window(2)]) == .attached)
        #expect(model.open(app) == .focus(window(2)))
        guard case let .request(extra) = model.open(app, newWindow: true) else {
            Issue.record("Expected new")
            return
        }
        #expect(model.resolve(extra, candidates: [window(3)]) == .attached)
        #expect(model.visible == Set([window(2), window(3)]))
        model.switchTo(a)
        #expect(model.focus == window(1))
        #expect(model.visible == Set([window(1)]))
    }

    @Test func W4_delayedResultsPreserveCurrentFocusAndAmbiguityStaysUnclaimed() {
        var model = WorkspaceModel(named: "A")
        let a = model.active
        let b = model.create("B")
        model.attach(window(1))
        model.switchTo(b)
        guard case let .request(ticket) = model.open(app) else {
            Issue.record("Expected B launch")
            return
        }
        model.switchTo(a)
        let lookalikes = [window(2), window(3)]
        #expect(model.resolve(ticket, candidates: Set(lookalikes)) == .needsChoice)
        #expect(lookalikes.allSatisfy { model.owners[$0] == nil })
        #expect(model.resolve(ticket, candidates: [window(2)]) == .expired)
        model.switchTo(b)
        guard case let .request(next) = model.open(app) else {
            Issue.record("Expected retry")
            return
        }
        model.switchTo(a)
        #expect(model.resolve(next, candidates: [window(4)]) == .attached)
        #expect(model.focus == window(1))
        #expect(model.owners[window(4)] == b)
    }

    @Test func repeatOpenRefreshesFocusOnlyOnExplicitRequest() {
        var model = WorkspaceModel(named: "A")
        let a = model.active
        let b = model.create("B")
        model.attach(.init(app: "fixture.other", processLifetime: UUID(), number: 10))
        guard case let .request(ticket) = model.open(app) else {
            Issue.record("Expected launch")
            return
        }
        model.switchTo(b)
        model.switchTo(a)
        #expect(model.open(app) == .pending(ticket))
        #expect(model.resolve(ticket, candidates: [window(1)]) == .attached)
        #expect(model.focus == window(1))
    }

    @Test func localCloseFinishesAfterSwitchWithoutLeavingStaleOwner() throws {
        var model = WorkspaceModel(named: "A")
        let a = model.active
        let b = model.create("B")
        model.attach(window(1))
        model.pin(window(1), alsoIn: [b])
        #expect(model.requestClose(window(1)) == nil)
        model.switchTo(b)
        model.attach(window(2))
        #expect(model.requestClose(window(1)) == nil)
        let firstRequest = model.requestClose(window(2))
        let cancelled = try #require(firstRequest)
        model.finishClose(cancelled, closed: false)
        #expect(model.focus == window(2))
        let secondRequest = model.requestClose(window(2))
        let retry = try #require(secondRequest)
        model.switchTo(a)
        model.finishClose(cancelled, closed: true)
        #expect(model.owners[window(2)] == b)
        model.finishClose(retry, closed: true)
        #expect(model.owners[window(2)] == nil)
        #expect(model.focus == window(1))
    }

    @Test func switchMovePinRenameRetireAndRestart() {
        var model = WorkspaceModel(named: "A")
        let a = model.active
        let b = model.create("B")
        model.attach(window(1))
        model.attach(window(2))
        let original = model.owners
        model.switchTo(b)
        #expect(model.owners == original)
        model.switchTo(a)
        model.move(window(2), to: b)
        #expect(model.active == a)
        #expect(model.owners == [window(1): a, window(2): b])
        model.pin(window(1), alsoIn: [b])
        model.rename(b, to: "C")
        model.switchTo(b)
        #expect(model.restart(verified: [window(1), window(2)]).isEmpty)
        #expect(model.visible == Set([window(1), window(2)]))
        #expect(model.names[b] == "C")
        model.retire(b)
        #expect(model.active == a)
        #expect(model.owners == [window(1): a])
        #expect(model.pins.isEmpty)
        #expect(model.restart(verified: []) == Set([window(1)]))
        #expect(model.focus == nil)
    }

    @Test(arguments: [false, true])
    func W2_moveFailureReadbackAndRecovery(rollbackFails: Bool) {
        var model = WorkspaceModel(named: "A")
        let ids = (1...3).map { window($0) }
        for id in ids { model.attach(id) }
        let screen = CGRect(x: 0, y: 0, width: 900, height: 600)
        let before = CGRect(x: 0, y: 0, width: 300, height: 200)
        let after = before.offsetBy(dx: 50, dy: 100)
        var frames = Dictionary(uniqueKeysWithValues: ids.map { ($0, before) })
        var writes: [Window] = []
        let result = model.place(ids.map { WorkspaceModel.Move($0, to: after) }, within: screen) { frames[$0] } write: { id, frame in
            writes.append(id)
            if rollbackFails && id == ids[0] && frame == before { return false }
            frames[id] = frame
            return !(id == ids[1] && frame == after)
        }
        #expect(result.failed == ids[1])
        #expect(result.unreachable.isEmpty)
        #expect(writes == [ids[0], ids[1], ids[1], ids[0]])
        #expect(result.restored == (rollbackFails ? [ids[1]] : [ids[0], ids[1]]))
        #expect(result.remaining == (rollbackFails ? [ids[0]] : []))
        #expect(frames[ids[0]] == (rollbackFails ? after : before))
        #expect(frames[ids[1]] == before)
        #expect(frames[ids[2]] == before)
    }
}
