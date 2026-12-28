import Testing
@testable import RepriseMac

@MainActor
@Suite("Browser scope")
struct BrowserScopeTests {
    enum Step: Sendable {
        case start, verifyInstall, prepare, handoff, retain, verifyRunning, poll, wait, adopt
    }

    enum Interruption: Sendable, CaseIterable {
        case changed, cancelled
    }

    enum Outcome: Equatable, Sendable {
        case opened(String), changed, cancelled, other
    }

    struct Scenario: Sendable {
        let step: Step
        var cached = false
        var emptyPolls = 0
        let expected: [Step]
        let retained: Bool
    }

    /// Synthetic state driving the same helpers, in the same order, as `open`.
    @MainActor
    final class Probe {
        var current = true
        var events: [Step] = []
        var session: String?
        var window: String?
        var emptyPolls = 0
        var interruption: (step: Step, kind: Interruption)?

        func run() async -> Outcome {
            // A separate task keeps cancellation away from the test's own task.
            let result = await Task { @MainActor in
                self.interrupt(at: .start)
                return try await self.open()
            }.result
            switch result {
            case .success(let window):
                return .opened(window)
            case .failure(let error):
                if error is CancellationError { return .cancelled }
                return (error as? ProjectBrowser.Failure) == .changed ? .changed : .other
            }
        }

        private func open() async throws -> String {
            let reserved = try await ProjectBrowser.reserve(
                stillCurrent: { self.current },
                cached: { self.session },
                verify: {
                    await Task.yield()
                    self.record(.verifyInstall)
                },
                prepare: {
                    self.record(.prepare)
                    return "profile"
                },
                handoff: { profile in
                    await Task.yield()
                    self.record(.handoff)
                    return profile + "-app"
                },
                retain: { app in
                    self.record(.retain)
                    self.session = app
                }
            )
            return try await ProjectBrowser.awaitWindow(
                stillCurrent: { self.current },
                verify: {
                    await Task.yield()
                    self.record(.verifyRunning)
                },
                poll: { () throws -> String? in
                    self.record(.poll)
                    guard self.emptyPolls == 0 else {
                        self.emptyPolls -= 1
                        return nil
                    }
                    return reserved + "-window"
                },
                wait: {
                    await Task.yield()
                    self.record(.wait)
                },
                adopt: { window in
                    self.record(.adopt)
                    self.window = window
                }
            )
        }

        private func record(_ step: Step) {
            events.append(step)
            interrupt(at: step)
        }

        private func interrupt(at step: Step) {
            guard let interruption, interruption.step == step else { return }
            switch interruption.kind {
            case .changed:
                current = false
            case .cancelled:
                withUnsafeCurrentTask { (task) -> Void in task?.cancel() }
            }
        }
    }

    nonisolated static let launchSteps: [Step] = [.verifyInstall, .prepare, .handoff, .retain]

    nonisolated static let scenarios: [Scenario] = [
        // Before any effects, with and without a cached session.
        Scenario(step: .start, expected: [], retained: false),
        Scenario(step: .start, cached: true, expected: [], retained: true),
        // During installation verification: no profile is created.
        Scenario(step: .verifyInstall, expected: [.verifyInstall], retained: false),
        // After preparation: nothing reaches LaunchServices.
        Scenario(step: .prepare, expected: [.verifyInstall, .prepare], retained: false),
        // During launch: the session is retained, but not resolved.
        Scenario(step: .handoff, expected: launchSteps, retained: true),
        // During runtime verification, for new and cached sessions.
        Scenario(step: .verifyRunning, expected: launchSteps + [.verifyRunning], retained: true),
        Scenario(step: .verifyRunning, cached: true, expected: [.verifyRunning], retained: true),
        // During window polling.
        Scenario(step: .poll, cached: true, emptyPolls: 1, expected: [.verifyRunning, .poll], retained: true),
        Scenario(step: .wait, cached: true, emptyPolls: 1, expected: [.verifyRunning, .poll, .wait], retained: true),
        // Window found, but the scope ends before adoption.
        Scenario(step: .poll, cached: true, expected: [.verifyRunning, .poll], retained: true)
    ]

    @Test("An ended scope stops before the next effect", arguments: scenarios, Interruption.allCases)
    func stops(scenario: Scenario, kind: Interruption) async {
        let probe = Probe()
        probe.session = scenario.cached ? "cached" : nil
        probe.emptyPolls = scenario.emptyPolls
        probe.interruption = (step: scenario.step, kind: kind)

        let outcome = await probe.run()

        #expect(outcome == (kind == .changed ? .changed : .cancelled))
        #expect(probe.events == scenario.expected)
        #expect((probe.session != nil) == scenario.retained)
        #expect(probe.window == nil)
    }

    @Test("A launch that outlives its caller is reused", arguments: Interruption.allCases)
    func reusesReservation(kind: Interruption) async {
        let probe = Probe()
        probe.interruption = (step: .handoff, kind: kind)

        let first = await probe.run()
        #expect(first == (kind == .changed ? .changed : .cancelled))
        #expect(probe.session == "profile-app")
        #expect(probe.window == nil)

        probe.interruption = nil
        probe.current = true
        probe.events = []

        let second = await probe.run()
        #expect(second == .opened("profile-app-window"))
        #expect(probe.events == [.verifyRunning, .poll, .adopt])
        #expect(probe.window == "profile-app-window")
    }

    @Test("A current caller launches, polls and adopts once")
    func opens() async {
        let probe = Probe()
        probe.emptyPolls = 1

        let outcome = await probe.run()

        #expect(outcome == .opened("profile-app-window"))
        #expect(probe.events == Self.launchSteps + [.verifyRunning, .poll, .wait, .poll, .adopt])
        #expect(probe.window == "profile-app-window")
    }
}
