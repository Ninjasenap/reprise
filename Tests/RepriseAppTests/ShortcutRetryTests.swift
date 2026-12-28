import Testing
@testable import RepriseApp

struct ShortcutRetryTests {
    // IDs deliberately differ from registration order.
    private static let first = HotKeys.Binding(id: 30, name: "First", keyCode: 0, modifiers: HotKeys.hyper)
    private static let second = HotKeys.Binding(id: 10, name: "Second", keyCode: 1, modifiers: HotKeys.hyper)
    private static let third = HotKeys.Binding(id: 20, name: "Third", keyCode: 2, modifiers: HotKeys.hyper)
    private static let bindings = [first, second, third]

    @Test func retriesOnlyMissingHandlesInOrderAndKeepsEarlierTokens() {
        var installed: [UInt32: Int] = [:]
        var calls: [HotKeys.Binding] = []
        func attempt(failing: Set<UInt32>) -> [UInt32] {
            HotKeys.registerMissing(Self.bindings, installed: &installed) { binding in
                calls.append(binding)
                // A fresh serial per call makes accidental replacement visible.
                return failing.contains(binding.id) ? nil : calls.count
            }
        }

        #expect(attempt(failing: [30, 20]) == [30, 20])
        #expect(calls == Self.bindings)
        #expect(installed == [10: 2])

        #expect(attempt(failing: [20]) == [20])
        #expect(calls.dropFirst(3) == [Self.first, Self.third])
        #expect(installed == [10: 2, 30: 4])

        #expect(attempt(failing: [20]) == [20])
        #expect(calls.dropFirst(5) == [Self.third])
        #expect(installed == [10: 2, 30: 4])

        #expect(attempt(failing: []).isEmpty)
        #expect(calls.dropFirst(6) == [Self.third])
        #expect(installed == [10: 2, 30: 4, 20: 7])

        #expect(attempt(failing: [30, 10, 20]).isEmpty)
        #expect(calls.count == 7)
        #expect(installed == [10: 2, 30: 4, 20: 7])
    }

    @Test func recoversAfterEveryRegistrationFails() {
        var installed: [UInt32: String] = [:]
        var calls: [HotKeys.Binding] = []
        let failed = HotKeys.registerMissing(Self.bindings, installed: &installed) {
            calls.append($0)
            return nil
        }
        #expect(failed == [30, 10, 20])
        #expect(calls == Self.bindings)
        #expect(installed.isEmpty)

        let retry = HotKeys.registerMissing(Self.bindings, installed: &installed) {
            calls.append($0)
            return $0.name
        }
        #expect(retry.isEmpty)
        #expect(calls == Self.bindings + Self.bindings)
        #expect(installed == [30: "First", 10: "Second", 20: "Third"])
    }

    @Test func invalidLastBindingRejectsTheWholeListBeforeAnyCall() {
        let invalid: [HotKeys.Binding] = [
            .init(id: 10, name: "Duplicate installed ID", keyCode: 3, modifiers: HotKeys.hyper),
            .init(id: 30, name: "Duplicate missing ID", keyCode: 3, modifiers: HotKeys.hyper),
            .init(id: 40, name: "Duplicate installed chord", keyCode: 1, modifiers: HotKeys.hyper),
            .init(id: 50, name: "Reserved Hyper + V", keyCode: 0x09, modifiers: HotKeys.hyper),
        ]
        for last in invalid {
            let original: [UInt32: Int] = [10: 101]
            var installed = original
            var calls = 0
            let failed = HotKeys.registerMissing(Self.bindings + [last], installed: &installed) { _ in
                calls += 1
                return 102
            }
            #expect(calls == 0)
            #expect(installed == original)
            #expect(failed == (last.id == 10 ? [30, 20] : [30, 20, last.id]))
        }
    }
}
