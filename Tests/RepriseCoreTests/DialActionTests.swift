import Foundation
import RepriseCore
import Testing

struct DialActionTests {
    @Test(arguments: [false, true])
    func I3_confirmDispatchesOnceAndCancelSendsNothing(cancel: Bool) {
        var fixture = WorkspaceModel(named: "A")
        let a = fixture.active
        let b = fixture.create("B")
        let lifetime = UUID()
        let first = WorkspaceModel.WindowID(app: "fixture", processLifetime: lifetime, number: 1)
        let second = WorkspaceModel.WindowID(app: "fixture", processLifetime: lifetime, number: 2)
        fixture.attach(first)
        fixture.attach(second)

        let actions: [DialAction] = [.switchTo(b), .move(first, to: b), .layout(.focus)]
        for (index, action) in actions.enumerated() {
            var model = fixture
            var dial = DialSelection(actions: actions)
            for _ in 0...index { dial.step() }
            if cancel { dial.cancel() }

            var layouts: [ZoneLayout] = []
            var recorded: [DialAction] = []
            for _ in 0..<2 {
                let sent = dial.dispatch(from: a, in: &model) { layouts.append($0) }
                if let sent { recorded.append(sent) }
            }
            #expect(recorded == (cancel ? [] : [action]))
            #expect(layouts == (!cancel && action == .layout(.focus) ? [.focus] : []))
            #expect(model.active == (!cancel && action == .switchTo(b) ? b : a))
            let moved = !cancel && action == .move(first, to: b)
            #expect(model.owners == [first: moved ? b : a, second: a])
        }
    }

    @Test func I3_rejectedSelectionCannotReplayAfterSwitchingBack() {
        var model = WorkspaceModel(named: "A")
        let a = model.active
        let b = model.create("B")
        var dial = DialSelection<DialAction>(actions: [.layout(.thirds)])
        dial.step()
        for destination in [b, a] {
            model.switchTo(destination)
            let result = dial.dispatch(from: a, in: &model) { _ in Issue.record("Stale layout") }
            #expect(result == nil)
        }
    }

    @Test func I3_retiredDestinationRejectsSwitchAndMove() {
        var model = WorkspaceModel(named: "A")
        let a = model.active
        let b = model.create("B")
        let window = WorkspaceModel.WindowID(app: "fixture", processLifetime: UUID(), number: 1)
        model.attach(window)
        let actions: [DialAction] = [.switchTo(b), .move(window, to: b)]
        model.retire(b)
        for action in actions {
            var dial = DialSelection(actions: [action])
            dial.step()
            let result = dial.dispatch(from: a, in: &model) { _ in Issue.record("Unexpected layout") }
            #expect(result == nil)
            #expect(model.owners == [window: a])
            #expect(model.active == a)
        }
    }
}
