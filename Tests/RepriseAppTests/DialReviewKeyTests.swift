#if DEBUG
import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

/// The controller stays hidden. Key codes and pointer coordinates are synthetic.
@Suite(.serialized)
@MainActor
struct DialReviewKeyTests {
    init() { _ = NSApplication.shared }

    private enum Key {
        static let r: UInt16 = 15
        static let returnKey: UInt16 = 36
        static let escape: UInt16 = 53
        static let right: UInt16 = 124
    }

    /// Retain the callback history independently of the dial session.
    @MainActor
    private final class Log {
        var recalls: [UUID] = []
        var selections: [UUID] = []
    }

    @MainActor
    private final class Harness {
        let ids: [UUID]
        let log = Log()
        let dial = DialController(pointer: { .zero })

        init(
            names: [String] = ["Studio", "Beta", "Gamma"],
            mode: DialMode = .switchProject,
            held: Bool = false,
            hasRecall: Bool = true
        ) throws {
            let book = try ProjectBook(names: names)
            let items = book.projects.map { DialItem(project: $0, apps: []) }
            ids = book.projects.map(\.id)

            let log = self.log
            let onRecall: ((UUID) -> Void)? = hasRecall ? { [weak dial] id in
                log.recalls.append(id)
                // A nested event during review must never also switch the workspace.
                dial?.key(Key.returnKey)
            } : nil
            dial.prepareForTesting(
                items, active: ids[0], held: held, mode: mode,
                onRecall: onRecall, onSelect: { log.selections.append($0) }
            )
        }

        func press(_ codes: UInt16...) {
            for code in codes { dial.key(code) }
        }

        /// R must have been ignored, leaving the dial open for a normal Return.
        func expectReturnSelects(_ index: Int, _ comment: Comment? = nil) {
            #expect(log.recalls.isEmpty, comment)
            #expect(log.selections.isEmpty, comment)
            press(Key.returnKey)
            #expect(log.selections == [ids[index]], comment)
            press(Key.right, Key.returnKey, Key.r)
            #expect(log.recalls.isEmpty, comment)
            #expect(log.selections == [ids[index]], comment)
        }
    }

    @Test func recallsOnce() throws {
        for flags: NSEvent.ModifierFlags in [[], .capsLock] {
            for index in 0...1 { // Index 0 is the active project.
                let h = try Harness()
                for _ in 0...index { h.press(Key.right) }
                h.dial.key(Key.r, modifiers: flags)
                #expect(h.log.recalls == [h.ids[index]])
                h.press(Key.r, Key.right, Key.r, Key.returnKey)
                h.dial.release()
                #expect(h.log.recalls == [h.ids[index]])
                #expect(h.log.selections.isEmpty)
            }
        }
    }

    @Test func recallsFromOverflow() throws {
        let h = try Harness(names: (0..<10).map { "Project \($0)" })
        for _ in 0..<7 { h.press(Key.right) }
        h.press(Key.r, Key.returnKey)
        #expect(h.log.recalls == [h.ids[6]])
        #expect(h.log.selections.isEmpty)
    }

    @Test func ignoresMissingCandidate() throws {
        let h = try Harness()
        h.press(Key.r, Key.right)
        h.expectReturnSelects(0)
    }

    @Test func ignoresMissingCallback() throws {
        let h = try Harness(hasRecall: false)
        h.press(Key.right, Key.r)
        h.expectReturnSelects(0)
    }

    @Test func ignoresRepeat() throws {
        let h = try Harness()
        h.press(Key.right)
        h.dial.key(Key.r, isRepeat: true)
        h.expectReturnSelects(0)
    }

    @Test func ignoresModifiers() throws {
        let rejected: [NSEvent.ModifierFlags] = [
            .shift, .control, .option, .command, .function, .numericPad, .help,
            [.capsLock, .shift], [.command, .option],
        ]
        for flags in rejected {
            let h = try Harness()
            h.press(Key.right)
            h.dial.key(Key.r, modifiers: flags)
            h.expectReturnSelects(0, "flags \(flags.rawValue)")
        }
    }

    @Test func ignoresBusy() throws {
        let h = try Harness()
        h.press(Key.right)
        h.dial.isBusy = { true }
        h.press(Key.r)
        h.dial.isBusy = { false }
        h.expectReturnSelects(0)
    }

    @Test func reviewUsesCurrentBusyState() throws {
        let h = try Harness()
        h.press(Key.right)
        h.dial.isBusy = { true }
        h.press(Key.r)
        #expect(h.log.recalls.isEmpty)
        h.dial.isBusy = { false }
        h.press(Key.right, Key.r)
        #expect(h.log.recalls == [h.ids[1]])
        #expect(h.log.selections.isEmpty)
    }

    @Test func ignoresHeld() throws {
        let h = try Harness(held: true)
        h.press(Key.right, Key.r)
        h.expectReturnSelects(0)
    }

    @Test func ignoresOtherModes() throws {
        // Moving a window skips the active project, so its first candidate is index 1.
        let cases: [(mode: DialMode, index: Int)] = [(.moveWindow, 1), (.recallProject, 0)]
        for (mode, index) in cases {
            let h = try Harness(mode: mode)
            h.press(Key.right, Key.r)
            h.expectReturnSelects(index, "mode \(mode)")
        }
    }

    @Test(arguments: [DialMode.switchProject, .moveWindow, .recallProject])
    func closingSilencesLateInput(mode: DialMode) throws {
        for held in [false, true] {
            for usesEscape in [false, true] {
                let h = try Harness(mode: mode, held: held)
                h.press(Key.right)
                if usesEscape { h.press(Key.escape) } else { h.dial.cancel() }
                h.press(Key.r, Key.returnKey)
                h.dial.release()
                #expect(h.log.recalls.isEmpty, "held \(held), escape \(usesEscape)")
                #expect(h.log.selections.isEmpty, "held \(held), escape \(usesEscape)")
            }
        }
    }
}
#endif
