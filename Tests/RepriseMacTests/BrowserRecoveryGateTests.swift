import Testing
@testable import RepriseMac

@MainActor
@Suite("Browser recovery gate")
struct BrowserRecoveryGateTests {
    enum Step: Int, Sendable, CaseIterable { case start, inspect, verify, recheck }
    enum Interruption: Sendable, CaseIterable { case changed, cancelled }
    enum Mismatch: Error, Sendable { case process, project, handle }
    struct StepError: Error { let step: Step }

    struct Capture: Equatable, Sendable {
        var process = 41
        var launch = 1
        var project = "synthetic-a"
        var handle = 7
    }

    enum Outcome: Equatable, Sendable {
        case validated(Capture), changed, cancelled, failed(Step), mismatch(Mismatch), other
    }

    /// Synthetic window state driving the gate as the app does for each approval.
    @MainActor
    final class Probe {
        var live = Capture()
        var current = true
        var events: [Step] = []
        var interruption: (step: Step, kind: Interruption)?
        var failure: Step?
        var driftAfterVerify: Capture?

        func run(reviewed: Capture? = nil) async -> Outcome {
            events = []
            // A separate task keeps cancellation away from the test's own task.
            let result = await Task { @MainActor in
                self.interrupt(at: .start)
                return try await BrowserRecoveryGate.validate(
                    stillCurrent: { self.current },
                    inspect: {
                        try self.enter(.inspect)
                        return reviewed ?? self.live
                    },
                    verify: { candidate in
                        await Task.yield()
                        try self.enter(.verify)
                        try self.matchProcess(candidate)
                        if let drift = self.driftAfterVerify { self.live = drift }
                    },
                    recheck: { candidate in
                        try self.enter(.recheck)
                        try self.matchProcess(candidate)
                        guard candidate.project == self.live.project else { throw Mismatch.project }
                        guard candidate.handle == self.live.handle else { throw Mismatch.handle }
                    }
                )
            }.result
            switch result {
            case .success(let capture): return .validated(capture)
            case .failure(let error):
                if error is CancellationError { return .cancelled }
                if let error = error as? StepError { return .failed(error.step) }
                if let error = error as? Mismatch { return .mismatch(error) }
                if case ProjectBrowser.Failure.changed = error { return .changed }
                return .other
            }
        }

        private func matchProcess(_ candidate: Capture) throws {
            guard candidate.process == live.process, candidate.launch == live.launch else {
                throw Mismatch.process
            }
        }

        private func enter(_ step: Step) throws {
            events.append(step)
            interrupt(at: step)
            if failure == step { throw StepError(step: step) }
        }

        private func interrupt(at step: Step) {
            guard let interruption, interruption.step == step else { return }
            switch interruption.kind {
            case .changed: current = false
            case .cancelled: withUnsafeCurrentTask { (task) -> Void in task?.cancel() }
            }
        }
    }

    private func steps(through last: Step) -> [Step] {
        [.inspect, .verify, .recheck].filter { $0.rawValue <= last.rawValue }
    }

    @Test func bothApprovalsReturnTheSameCandidate() async {
        let probe = Probe()
        let reviewed = probe.live
        #expect(await probe.run() == .validated(reviewed))
        #expect(probe.events == [.inspect, .verify, .recheck])
        #expect(await probe.run(reviewed: reviewed) == .validated(reviewed))
        #expect(probe.events == [.inspect, .verify, .recheck])
    }

    @Test(arguments: Step.allCases, Interruption.allCases)
    func interruptionStopsBeforeTheNextStep(step: Step, kind: Interruption) async {
        let probe = Probe()
        probe.interruption = (step, kind)
        #expect(await probe.run(reviewed: probe.live) == (kind == .changed ? .changed : .cancelled))
        #expect(probe.events == steps(through: step))
    }

    @Test(arguments: [Step.inspect, .verify, .recheck])
    func lostScopeTakesPrecedenceOverAnObsoleteError(step: Step) async {
        let probe = Probe()
        probe.failure = step
        probe.interruption = (step, .changed)
        #expect(await probe.run() == .changed)
        #expect(probe.events == steps(through: step))
    }

    @Test(arguments: [Step.inspect, .verify, .recheck])
    func stepErrorsPropagateUnchanged(step: Step) async {
        let probe = Probe()
        probe.failure = step
        #expect(await probe.run() == .failed(step))
        #expect(probe.events == steps(through: step))
    }

    @Test(arguments: [
        (Capture(process: 42), Mismatch.process),
        (Capture(launch: 2), .process),
        (Capture(project: "synthetic-b"), .project),
        (Capture(handle: 8), .handle),
    ])
    func driftFromTheReviewedCaptureIsRejected(drift: Capture, expected: Mismatch) async {
        let between = Probe()
        let reviewed = between.live
        #expect(await between.run() == .validated(reviewed))
        between.live = drift
        #expect(await between.run(reviewed: reviewed) == .mismatch(expected))
        #expect(between.events == steps(through: expected == .process ? .verify : .recheck))

        let during = Probe()
        during.driftAfterVerify = drift
        #expect(await during.run(reviewed: reviewed) == .mismatch(expected))
        #expect(during.events == [.inspect, .verify, .recheck])
    }

    @Test func onlyAProcessWithoutLinkedWindowsIsUnclaimed() {
        final class Window {
            let process: Int
            let launch: Int
            init(_ process: Int, launch: Int = 1) { self.process = process; self.launch = launch }
        }
        let selected = Window(1)
        let same: (Window, Window) -> Bool = { $0.process == $1.process && $0.launch == $1.launch }
        #expect(BrowserRecoveryGate.isUnclaimed(selected, among: [], sameApplication: same))
        #expect(BrowserRecoveryGate.isUnclaimed(selected, among: [Window(2), Window(1, launch: 2)], sameApplication: same))
        #expect(!BrowserRecoveryGate.isUnclaimed(selected, among: [Window(2), Window(1)], sameApplication: same))
        #expect(!BrowserRecoveryGate.isUnclaimed(selected, among: [selected], sameApplication: { _, _ in false }))
    }

    enum CommitStep: Int, Sendable { case start, catalogue, recheck, link, retain }
    enum WindowState: Sendable { case open, minimized, closed }
    struct CommitError: Error { let step: CommitStep }
    struct UnavailableWindow: Error { let state: WindowState }

    @MainActor
    final class CommitWindow {
        var state = WindowState.open
    }

    @MainActor
    final class CommitProbe {
        let window = CommitWindow()
        let reviewedGeneration = 1
        var generation = 1
        var events: [CommitStep] = []
        var linked: CommitWindow?
        var retained: CommitWindow?
        var failure: CommitStep?
        var hooks: [CommitStep: @MainActor (CommitProbe) -> Void] = [:]

        func run() async -> (any Error)? {
            // A separate task keeps cancellation away from the test's own task.
            let result = await Task { @MainActor in
                self.hooks[.start]?(self)
                try BrowserRecoveryGate.commit(
                    stillCurrent: { self.generation == self.reviewedGeneration },
                    confirmCatalogue: { try self.enter(.catalogue) },
                    recheck: {
                        try self.enter(.recheck)
                        guard self.window.state == .open else {
                            throw UnavailableWindow(state: self.window.state)
                        }
                        return self.window
                    },
                    link: { window in
                        try self.enter(.link)
                        self.linked = window
                    },
                    retain: { window in
                        self.events.append(.retain)
                        self.retained = window
                    }
                )
            }.result
            if case .failure(let error) = result { return error }
            return nil
        }

        private func enter(_ step: CommitStep) throws {
            events.append(step)
            hooks[step]?(self)
            if failure == step { throw CommitError(step: step) }
        }
    }

    @Test func commitRetainsTheLinkedHandleWhenLinkingChangesTheScope() async {
        let probe = CommitProbe()
        probe.hooks[.link] = { $0.generation += 1 }
        #expect(await probe.run() == nil)
        #expect(probe.generation != probe.reviewedGeneration)
        #expect(probe.events == [.catalogue, .recheck, .link, .retain])
        #expect(probe.linked === probe.window)
        #expect(probe.retained === probe.window)
    }

    @Test(arguments: [CommitStep.start, .catalogue, .recheck], Interruption.allCases)
    func interruptedCommitNeverLinks(step: CommitStep, kind: Interruption) async {
        for alsoFails in step == .start ? [false] : [false, true] {
            let probe = CommitProbe()
            probe.failure = alsoFails ? step : nil
            probe.hooks[step] = { current in
                switch kind {
                case .changed: current.generation += 1
                case .cancelled: withUnsafeCurrentTask { (task) -> Void in task?.cancel() }
                }
            }
            let error = await probe.run()
            switch kind {
            case .changed: #expect((error as? ProjectBrowser.Failure) == .changed)
            case .cancelled: #expect(error is CancellationError)
            }
            let expected = [CommitStep.catalogue, .recheck].prefix(step.rawValue)
            #expect(probe.events == Array(expected))
            #expect(probe.linked == nil)
            #expect(probe.retained == nil)
        }
    }

    @Test(arguments: [WindowState.minimized, .closed])
    func windowLostDuringSlowReloadIsNotLinked(state: WindowState) async {
        let probe = CommitProbe()
        probe.hooks[.catalogue] = { $0.window.state = state }
        let error = await probe.run()
        #expect((error as? UnavailableWindow)?.state == state)
        #expect(probe.events == [.catalogue, .recheck])
        #expect(probe.retained == nil)
    }

    @Test(arguments: [CommitStep.catalogue, .recheck, .link])
    func failedCommitPropagatesWithoutRetaining(step: CommitStep) async {
        let probe = CommitProbe()
        probe.failure = step
        probe.hooks[.link] = { $0.generation += 1 }
        let error = await probe.run()
        #expect((error as? CommitError)?.step == step)
        #expect(probe.events == Array([CommitStep.catalogue, .recheck, .link].prefix(step.rawValue)))
        #expect(probe.retained == nil)
    }
}
