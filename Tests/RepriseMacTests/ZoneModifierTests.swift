import AppKit
import RepriseCore
import Testing
@testable import RepriseMac

private typealias Flags = NSEvent.ModifierFlags

private struct ModifierCase: Sendable {
    let modifier: ZoneModifier
    let exact: Flags?
    let excluding: Flags
}

private let table: [ModifierCase] = [
    .init(modifier: .shift, exact: .shift, excluding: .shift),
    .init(modifier: .option, exact: .option, excluding: [.shift, .option]),
    .init(modifier: .shiftOption, exact: [.shift, .option], excluding: [.shift, .option]),
    .init(modifier: .controlOption, exact: [.control, .option], excluding: [.shift, .control, .option]),
    .init(modifier: .disabled, exact: nil, excluding: .shift)
]

/// Exercise every combination of six physical keys with all four lock and keypad states.
private func combinations() -> [(keys: Flags, flags: Flags)] {
    let keys: [Flags] = [.shift, .control, .option, .command, .function, .help]
    let ignored: [Flags] = [[], .capsLock, .numericPad, [.capsLock, .numericPad]]
    var combinations: [Flags] = [[]]
    for key in keys {
        combinations += combinations.map { $0.union(key) }
    }
    return combinations.flatMap { held in ignored.map { (held, held.union($0)) } }
}

struct ZoneModifierTests {
    @Test func tableCoversEveryModifierAndFlagCombination() {
        #expect(table.count == ZoneModifier.allCases.count)
        #expect(Set(table.map(\.modifier)) == Set(ZoneModifier.allCases))
        #expect(Set(combinations().map { $0.flags.rawValue }).count == 256)
    }

    @Test(arguments: table) private func matchesOnlyExactCombination(_ row: ModifierCase) {
        for (keys, flags) in combinations() {
            #expect(DragSafety.matches(flags, modifier: row.modifier) == (keys == row.exact),
                    "flags \(flags.rawValue)")
        }
    }

    @Test(arguments: table) private func shiftEscapeOrAnySelectedKeyPreventsLearning(_ row: ModifierCase) {
        for (keys, flags) in combinations() {
            let held = !keys.isDisjoint(with: row.excluding)
            #expect(DragSafety.excludesAdjustment(flags, escape: false, modifier: row.modifier) == held,
                    "flags \(flags.rawValue)")
            #expect(DragSafety.excludesAdjustment(flags, escape: true, modifier: row.modifier))
        }
    }

    @Test(arguments: table) private func completionPrecedence(_ row: ModifierCase) {
        for (keys, flags) in combinations() {
            for latched in [false, true] {
                for excluded in [false, true] {
                    let expected: DragSafety.Completion =
                        latched || keys == row.exact ? .snap
                        : excluded || !keys.isDisjoint(with: row.excluding) ? .ignore : .adjustment
                    #expect(DragSafety.completion(flags: flags, latched: latched, excluded: excluded,
                                                  modifier: row.modifier) == expected,
                            "flags \(flags.rawValue), latched \(latched), excluded \(excluded)")
                }
            }
        }
    }

    @Test(arguments: table) private func releasedFlags(_ row: ModifierCase) {
        func finish(latched: Bool, excluded: Bool) -> DragSafety.Completion {
            DragSafety.completion(flags: [], latched: latched, excluded: excluded, modifier: row.modifier)
        }
        let cancelled = DragSafety.excludesAdjustment([], escape: true, modifier: row.modifier)
        #expect(finish(latched: false, excluded: false) == .adjustment)
        #expect(finish(latched: false, excluded: cancelled) == .ignore)
        #expect(finish(latched: true, excluded: true) == .snap)
        if let keys = row.exact {
            let attempted = DragSafety.excludesAdjustment(keys, escape: false, modifier: row.modifier)
            #expect(finish(latched: false, excluded: attempted) == .ignore)
        }
    }

    @Test func defaultModifierIsShift() {
        #expect(ProjectOptions.empty.dragModifier == .shift)
        #expect(DragSafety.excludesAdjustment(.shift, escape: false))
        #expect(!DragSafety.excludesAdjustment(.option, escape: false))
        #expect(DragSafety.completion(flags: .shift, latched: false, excluded: true) == .snap)
        #expect(DragSafety.completion(flags: .option, latched: false, excluded: false) == .adjustment)
    }

    @Test func disabledGestureAllowsOneLatchedDropButEscapeCancelsIt() {
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let point = CGPoint(x: 400, y: 100)
        let held = DragSafety.matches([], modifier: .disabled)
        var drag = ZoneDrag(originalFrame: CGRect(x: 20, y: 50, width: 220, height: 180))
        #expect(drag.preview(at: point, in: area, modifierOnly: held) == nil)
        drag.latch(.halves)
        var cancelled = drag
        let placement = drag.drop(at: point, in: area, modifierOnly: held)
        #expect(placement?.destination == CGRect(x: 0, y: 0, width: 500, height: 800))
        #expect(drag.drop(at: point, in: area, modifierOnly: held) == nil)

        #expect(!DragSafety.canFinish(escape: true, leftDown: false, press: 2, current: 2))
        cancelled.cancel()
        #expect(cancelled.drop(at: point, in: area, modifierOnly: held) == nil)
    }
}
