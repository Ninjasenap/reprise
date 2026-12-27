import CoreGraphics
import Foundation
import Testing
@testable import RepriseCore

struct RecallUndoTests {
    private typealias Window = WorkspaceModel.WindowID
    private struct Editor {
        var frame: CGRect
        var draft = ""
    }

    enum Correction: CaseIterable { case manual, manualRoundTrip, unobserved, movedToAnotherProject }

    @Test("A6. Failed placement reports incomplete recovery and preserves pending focus")
    func failedPlacement() {
        let lifetime = UUID()
        func window(_ number: Int) -> Window {
            Window(app: "fixture.editor", processLifetime: lifetime, number: number)
        }
        let (original, pending, first, second) = (window(1), window(2), window(3), window(4))
        var model = WorkspaceModel(named: "A")
        let a = model.active
        let b = model.create("B")
        model.attach(original)
        model.switchTo(b)
        model.attach(first)
        model.attach(second)
        model.switchTo(a)
        guard case let .request(ticket) = model.open(pending.app, newWindow: true) else {
            Issue.record("Expected an outstanding launch")
            return
        }
        let screen = CGRect(x: 0, y: 0, width: 900, height: 600)
        let start = CGRect(x: 100, y: 80, width: 250, height: 250)
        let target = start.offsetBy(dx: 30, dy: 0)
        var frames = [first: start, second: start]
        var history = Recall.History()
        do {
            _ = try RecallUndo(
                switching: &model, to: b, moves: [.init(first, to: target), .init(second, to: target)],
                within: screen, history: &history, read: { frames[$0] }
            ) { id, frame in
                if id == first && frame == start { return false }
                frames[id] = frame
                return !(id == second && frame == target)
            }
            Issue.record("Expected the placement failure to reach the caller")
        } catch let .placement(failed, restored, remaining, unreachable) {
            #expect(failed == second)
            #expect(restored == [second])
            #expect(remaining == [first])
            #expect(unreachable.isEmpty)
        } catch {
            Issue.record("Unexpected preflight failure")
        }
        #expect(frames == [first: target, second: start])
        #expect(model.active == a && model.focus == original)
        #expect(model.resolve(ticket, candidates: [pending]) == .attached)
        #expect(model.focus == pending)
    }

    @Test("A6. Undo only the surviving automatic placement", arguments: Correction.allCases)
    func undo(_ correction: Correction) throws {
        let lifetime = UUID()
        let windows = (1...3).map { Window(app: "fixture.editor", processLifetime: lifetime, number: $0) }
        let (original, edited, other) = (windows[0], windows[1], windows[2])
        var model = WorkspaceModel(named: "A")
        let a = model.active
        let b = model.create("B")
        model.attach(original)
        model.switchTo(b)
        model.attach(edited)
        model.attach(other)
        model.switchTo(a)
        let screen = CGRect(x: 0, y: 0, width: 900, height: 600)
        let start = CGRect(x: 100, y: 80, width: 250, height: 250)
        let left = CGRect(x: 0, y: 0, width: 450, height: 600)
        let right = left.offsetBy(dx: 450, dy: 0)
        let drag = right.insetBy(dx: 40, dy: 25)
        var editors = [edited: Editor(frame: start), other: Editor(frame: start)]
        var writes: [Window] = []
        func read(_ id: Window) -> CGRect? { editors[id]?.frame }
        func write(_ id: Window, _ frame: CGRect) -> Bool {
            writes.append(id)
            editors[id]?.frame = frame
            return editors[id]?.frame == frame
        }

        var history = Recall.History()
        history.record(.learning(true))
        let transaction = try RecallUndo(
            switching: &model, to: b, moves: [.init(edited, to: left), .init(other, to: right)],
            within: screen, history: &history, read: read, write: write
        )
        #expect(model.active == b && model.focus == other)
        #expect(read(edited) == left && read(other) == right)
        #expect(history.observationCount == 0)

        editors[edited]?.draft.append("unsaved change")
        switch correction {
        case .manual, .manualRoundTrip:
            editors[other]?.frame = drag
            transaction.completedDrag(other, layout: .halfMiddle, visit: 1, history: &history)
            if correction == .manualRoundTrip {
                editors[other]?.frame = right
                transaction.completedDrag(other, layout: .wideMiddle, visit: 1, history: &history)
            }
        case .unobserved:
            editors[other]?.frame = drag
        case .movedToAnotherProject:
            model.move(other, to: a)
        }
        let expected = read(other)
        writes.removeAll()
        let skipped = transaction.undo(in: &model, history: &history, read: read, write: write)
        #expect(skipped == [other])
        #expect(writes == [edited])
        #expect(read(edited) == start && read(other) == expected)
        #expect(editors[edited]?.draft == "unsaved change")
        #expect(model.active == a && model.focus == original)
        let manual = correction == .manual || correction == .manualRoundTrip
        #expect(history.observationCount == (manual ? 1 : 0))
        #expect(history.choose(fallback: .thirds).source == (manual ? .manual : .fallback))

        model.switchTo(b)
        let replay = transaction.undo(in: &model, history: &history, read: read, write: write)
        #expect(replay == nil && model.active == b && writes == [edited])
    }
}
