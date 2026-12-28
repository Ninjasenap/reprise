import Foundation
import RepriseCore
import Testing

@MainActor
struct WindowGroupBatchTests {
    /// Doubles as the injected failure point and the error thrown there.
    enum Stage: Error, CaseIterable { case begin, finish, commit }

    private final class Window {
        let name: String
        var minimized: Bool

        init(_ name: String, minimized: Bool) {
            self.name = name
            self.minimized = minimized
        }
    }

    /// Records every callback and advances a synthetic millisecond clock.
    @MainActor
    private final class Rig {
        let group = WindowGroup<Window>()
        let a = UUID()
        let b = UUID()
        var windows: [Window] = []
        var trace: [String] = []
        var now = 0
        var fault: (stage: Stage, name: String)?
        var faultMutates = true

        var minimized: [String] { windows.filter(\.minimized).map(\.name).sorted() }

        @discardableResult
        func add(_ name: String, to workspace: UUID, minimized: Bool = false) -> Window {
            let window = Window(name, minimized: minimized)
            windows.append(window)
            group.bind(window, to: workspace)
            return window
        }

        /// Leaves A active with visible outgoing windows and B's windows owned.
        func prepare(incoming: [String], outgoing: [String]) throws {
            for name in incoming { add(name, to: b) }
            for name in outgoing.reversed() { add(name, to: a) }
            try transition(to: a)
            reset()
        }

        func reset() {
            trace = []
            now = 0
            fault = nil
            faultMutates = true
        }

        func events(_ verb: String) -> [String] {
            trace.filter { $0.hasPrefix(verb) }
        }

        func fails(_ stage: Stage, _ name: String) -> Bool {
            fault?.stage == stage && fault?.name == name
        }

        func read(_ window: Window) -> Bool {
            trace.append("read \(window.name)")
            return window.minimized
        }

        func write(_ window: Window, _ hide: Bool) {
            trace.append("write \(window.name) \(hide ? "hide" : "show")")
            window.minimized = hide
        }

        func begin(_ window: Window, _ hide: Bool) throws -> (@MainActor () throws -> Void) {
            trace.append("begin \(window.name) \(hide ? "hide" : "show")")
            if fails(.begin, window.name) {
                if faultMutates { window.minimized = hide }
                throw Stage.begin
            }
            let deadline = now + 250
            return {
                self.trace.append("finish \(window.name)")
                self.now = max(self.now, deadline)
                let failed = self.fails(.finish, window.name)
                if !failed || self.faultMutates { window.minimized = hide }
                if failed { throw Stage.finish }
            }
        }

        func commit() throws {
            trace.append("commit")
            if fault?.stage == .commit { throw Stage.commit }
        }

        func transition(to id: UUID, excluding: [Window] = []) throws {
            try group.transitionBatched(
                to: id, excluding: Set(excluding.map { ObjectIdentifier($0) }),
                read: { read($0) }, begin: { try begin($0, $1) },
                write: { write($0, $1) }, commit: { try commit() }
            )
        }

        func release() -> Int {
            group.releaseAll(read: { read($0) }, write: { write($0, $1) })
        }
    }

    @Test func startsEverythingBeforeConfirmingAnything() throws {
        let rig = Rig()
        try rig.prepare(incoming: ["in1", "in2"], outgoing: ["out1", "out2"])
        try rig.transition(to: rig.b)
        #expect(rig.trace == [
            "read out1", "begin out1 hide", "read out2", "begin out2 hide",
            "read in1", "begin in1 show", "read in2", "begin in2 show",
            "finish out1", "read out1", "finish out2", "read out2",
            "finish in1", "read in1", "finish in2", "read in2",
            "commit",
        ])
        #expect(rig.minimized == ["out1", "out2"])
    }

    @Test(arguments: Stage.allCases)
    func failureDrainsThenRestores(stage: Stage) throws {
        let rig = Rig()
        try rig.prepare(incoming: ["in1", "in2"], outgoing: ["out1", "out2"])
        // The failing begin or finish mutates its window before throwing.
        rig.fault = (stage, stage == .begin ? "in1" : "out2")
        #expect(throws: stage) { try rig.transition(to: rig.b) }

        // Exact lists prove that each started completion ran only once.
        let started = stage == .begin ? ["out1", "out2"] : ["out1", "out2", "in1", "in2"]
        #expect(rig.events("finish") == started.map { "finish \($0)" })
        let restored = stage == .begin
            ? ["write in1 hide", "write out2 show", "write out1 show"]
            : ["write in2 hide", "write in1 hide", "write out2 show", "write out1 show"]
        #expect(rig.events("write") == restored)
        let lastFinish = try #require(rig.trace.lastIndex(where: { $0.hasPrefix("finish") }))
        let firstWrite = try #require(rig.trace.firstIndex(where: { $0.hasPrefix("write") }))
        #expect(lastFinish < firstWrite)
        #expect(rig.events("commit").count == (stage == .commit ? 1 : 0))

        #expect(rig.minimized == ["in1", "in2"])
        #expect(rig.release() == 0)
        #expect(rig.minimized.isEmpty)
    }

    @Test func excludingOwnedWindowThrowsBeforeAnyCallback() throws {
        let rig = Rig()
        try rig.prepare(incoming: ["in1"], outgoing: ["out1"])
        let owned = try #require(rig.windows.first)
        #expect(owned.minimized)
        #expect(!rig.group.unowned(owned))
        #expect(throws: WindowGroup<Window>.Failure.invalidExclusion) {
            try rig.transition(to: rig.b, excluding: [owned])
        }
        #expect(rig.trace.isEmpty)
        #expect(rig.release() == 0)
    }

    @Test func missedReadbackDrainsOtherActionsBeforeRollback() throws {
        let rig = Rig()
        try rig.prepare(incoming: ["in"], outgoing: ["ignored", "later"])
        #expect(throws: WindowGroup<Window>.Failure.unconfirmedWrite) {
            try rig.group.transitionBatched(
                to: rig.b, read: { rig.read($0) },
                begin: { window, hide in
                    if window.name == "ignored" { return { rig.trace.append("finish ignored") } }
                    return try rig.begin(window, hide)
                },
                write: { rig.write($0, $1) }, commit: { try rig.commit() }
            )
        }
        let actions = rig.trace.filter { !$0.hasPrefix("read") }
        #expect(actions == [
            "begin later hide", "begin in show", "finish ignored", "finish later", "finish in",
            "write in hide", "write later show"
        ])
        #expect(rig.minimized == ["in"])
        #expect(rig.release() == 0 && rig.minimized.isEmpty)
    }

    @Test func excludingUncertainWindowThrowsBeforeAnyCallback() throws {
        let rig = Rig()
        let window = rig.add("late", to: rig.a)
        // A failed hide that still reads visible may finish later.
        rig.fault = (.finish, "late")
        rig.faultMutates = false
        #expect(throws: Stage.finish) { try rig.transition(to: rig.b) }
        #expect(!window.minimized)
        #expect(!rig.group.unowned(window))

        rig.reset()
        #expect(throws: WindowGroup<Window>.Failure.invalidExclusion) {
            try rig.transition(to: rig.b, excluding: [window])
        }
        #expect(rig.trace.isEmpty)
        window.minimized = true // The earlier timeout lands after the failed switch.
        #expect(rig.release() == 0)
        #expect(!window.minimized && rig.events("write") == ["write late show"])
    }

    @Test func excludedAndPinnedWindowsAreNeverTouched() throws {
        let rig = Rig()
        rig.add("plain", to: rig.a)
        let excluded = rig.add("excluded", to: rig.a)
        let pinned = rig.add("pinned", to: rig.a)
        try rig.group.setPinned(pinned, true, in: rig.a)
        try rig.transition(to: rig.b, excluding: [excluded])
        #expect(rig.trace == [
            "read plain", "begin plain hide", "finish plain", "read plain", "commit",
        ])
        #expect(rig.minimized == ["plain"])
        #expect(rig.group.isPinned(pinned) && rig.group.owner(of: pinned) == rig.a)
        try rig.transition(to: rig.a, excluding: [excluded])
        #expect(rig.release() == 0)
        #expect(!rig.trace.contains { $0.contains("pinned") || $0.contains("excluded") })
    }

    @Test func manuallyMinimizedWindowStaysMinimized() throws {
        let rig = Rig()
        let manual = rig.add("manual", to: rig.a, minimized: true)
        rig.add("normal", to: rig.a)
        try rig.transition(to: rig.b)
        #expect(rig.minimized == ["manual", "normal"])
        #expect(rig.group.unowned(manual))
        try rig.transition(to: rig.a)
        #expect(rig.minimized == ["manual"])

        // Release from the other workspace restores only the owned window.
        try rig.transition(to: rig.b)
        #expect(rig.release() == 0)
        #expect(rig.minimized == ["manual"])
        let actions = rig.trace.filter { $0.contains("manual") && !$0.hasPrefix("read") }
        #expect(actions.isEmpty)
    }

    @Test func overlappingActionsTakeOneSyntheticInterval() throws {
        let incoming = ["in1", "in2", "in3"]
        let outgoing = ["out1", "out2", "out3"]

        let serial = Rig()
        try serial.prepare(incoming: incoming, outgoing: outgoing)
        try serial.group.transition(
            to: serial.b, read: { serial.read($0) },
            // The same action model, completed before the next one starts.
            write: { window, hide in
                let finish = try serial.begin(window, hide)
                try finish()
            },
            commit: { try serial.commit() }
        )

        let batched = Rig()
        try batched.prepare(incoming: incoming, outgoing: outgoing)
        try batched.transition(to: batched.b)

        #expect(serial.events("begin").count == 6)
        #expect(batched.events("begin") == serial.events("begin"))
        #expect(batched.minimized == serial.minimized && batched.minimized == outgoing)
        #expect(batched.events("finish").count == 6)
        #expect(batched.trace.last == "commit" && serial.trace.last == "commit")
        #expect(serial.now == 1500)
        #expect(batched.now == 250)
    }
}

extension WindowGroupBatchTests {
    @Test func userMinimizingBetweenReadAndWriteKeepsOwnership() throws {
        let group = WindowGroup<Window>()
        let a = UUID(), b = UUID()
        let window = Window("One", minimized: false)
        group.bind(window, to: a)
        try group.transitionBatched(to: b, read: { $0.minimized }, begin: { handle, _ in
            handle.minimized = true
            return nil
        }, write: { _, _ in Issue.record("Unexpected compensation") }, commit: {})
        try group.transition(to: a, read: { $0.minimized }, write: { _, _ in
            Issue.record("Manual minimization belongs to the user")
        }, commit: {})
        #expect(window.minimized && group.unowned(window))
    }
}
