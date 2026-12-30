import Foundation
import RepriseMac
import Testing
@testable import RepriseApp

/// A switch that a click in the dial or a menu started. The click itself must not stop focus, and a later one
/// must. Synthetic counts and times only.
@MainActor
struct ClickStartedSwitchTests {
    @MainActor private final class Mouse {
        var count: UInt32 = 40
        var down: Bool
        var now: TimeInterval = 0.004

        init(down: Bool) { self.down = down }

        func unchanged(_ input: PlacementInput) -> Bool {
            input.uninterrupted(leftDown: down, current: count, now: now)
        }
    }

    private static var numbers = 5000
    private func event(isPress: Bool) -> StartingClick.Event {
        Self.numbers += 1
        return StartingClick.Event(isPress: isPress, number: Self.numbers, time: 0)
    }

    /// Focuses one window. `during` stands for what the user and macOS do while the app is asked.
    private func focus(_ input: PlacementInput, _ mouse: Mouse, during: () -> Void) -> (focused: Bool, asked: Bool) {
        var asked = false
        let focused = SwitchFocus.restore(
            [0], uninterrupted: { mouse.unchanged(input) },
            attempt: { _ in
                asked = true
                during()
                return .activated
            }, confirmed: { _ in .confirmed })
        return (focused.settled, asked)
    }

    @Test func withoutTheClickAPressOnTheDialStopsFocusBeforeItStarts() {
        let mouse = Mouse(down: true)
        let input = PlacementInput.capture(press: mouse.count, leftDown: mouse.down, event: nil, now: mouse.now)
        let result = focus(input, mouse) { mouse.down = false }
        #expect(!result.focused && !result.asked)
    }

    @Test func aPressOnTheDialIsLetGoAndCountedDuringTheSwitch() {
        let mouse = Mouse(down: true)
        let input = PlacementInput.capture(press: mouse.count, leftDown: mouse.down, event: event(isPress: true),
                                           now: mouse.now)
        let result = focus(input, mouse) {
            mouse.down = false
            mouse.count += 1
            mouse.now = 0.3
        }
        #expect(result.focused && result.asked)
    }

    @Test func aClickInAMenuIsCountedDuringTheSwitch() {
        let mouse = Mouse(down: false)
        mouse.now = 0.25
        let input = PlacementInput.capture(press: mouse.count, leftDown: mouse.down, event: event(isPress: false),
                                           now: mouse.now)
        let result = focus(input, mouse) {
            mouse.count += 1
            mouse.now = 0.4
        }
        #expect(result.focused && result.asked)
    }

    @Test func aNewPressDuringTheSwitchStillStopsFocus() {
        for held in [true, false] {
            let mouse = Mouse(down: held)
            let input = PlacementInput.capture(press: mouse.count, leftDown: mouse.down, event: event(isPress: held),
                                               now: mouse.now)
            // The starting press and one more.
            let counted = focus(input, mouse) {
                mouse.down = false
                mouse.count += 2
                mouse.now = 0.3
            }
            #expect(!counted.focused && counted.asked)
        }
        let mouse = Mouse(down: true)
        let input = PlacementInput.capture(press: mouse.count, leftDown: mouse.down, event: event(isPress: true),
                                           now: mouse.now)
        #expect(focus(input, mouse) { mouse.down = false }.focused)
        // Down again, before macOS has counted anything.
        let pressed = focus(input, mouse) { mouse.down = true }
        #expect(!pressed.focused && pressed.asked)
    }
}
