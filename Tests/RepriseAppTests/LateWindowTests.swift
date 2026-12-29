import Testing
@testable import RepriseApp

@MainActor
struct LateWindowTests {
    @MainActor private final class Scene {
        var linkedStill = true
        var ready = true
        /// The look at which the window is there.
        var arrives = 0
        var looks = 0, pauses = 0
        var linked = 0
        var duringReady: () -> Void = {}
        var duringPause: () throws -> Void = {}

        func run() async -> String? {
            await LateWindow.wait(valid: { self.linkedStill }, ready: {
                await Task.yield()
                self.duringReady()
                return self.ready
            }, link: {
                self.looks += 1
                guard self.looks > self.arrives else { return nil }
                self.linked += 1
                return "window"
            }, pause: {
                self.pauses += 1
                try self.duringPause()
            })
        }
    }

    @Test func aWindowThatComesLateIsLinkedOnce() async {
        let scene = Scene()
        scene.arrives = 6
        #expect(await scene.run() == "window")
        #expect(scene.linked == 1 && scene.pauses == 6)
    }

    @Test func anUndoDuringTheWaitLinksNothing() async {
        let scene = Scene()
        scene.arrives = 3
        scene.duringPause = { if scene.pauses == 2 { scene.linkedStill = false } }
        #expect(await scene.run() == nil)
        #expect(scene.linked == 0 && scene.looks == 2)
    }

    @Test func anUndoWhileReadinessIsCheckedLinksNothing() async {
        let scene = Scene()
        scene.duringReady = { scene.linkedStill = false }
        #expect(await scene.run() == nil)
        #expect(scene.looks == 0)
    }

    @Test func aBusyUserIsNotInterrupted() async {
        let scene = Scene()
        scene.ready = false
        scene.duringPause = { if scene.pauses == 4 { scene.ready = true } }
        #expect(await scene.run() == "window")
        #expect(scene.looks == 1 && scene.pauses == 4)
    }

    @Test func theWaitEnds() async {
        let scene = Scene()
        scene.arrives = .max
        #expect(await scene.run() == nil)
        #expect(scene.looks == LateWindow.looks)
        let cancelled = Scene()
        cancelled.arrives = .max
        cancelled.duringPause = { throw CancellationError() }
        #expect(await cancelled.run() == nil)
        #expect(cancelled.looks == 1)
    }
}
