import Darwin
import Foundation
import Testing
@testable import RepriseApp

/// Which of several started copies keeps running. Only invented process numbers, and the test process itself.
struct SingleInstanceTests {
    private func copy(_ pid: pid_t, _ started: Int64) -> RunningCopy { RunningCopy(pid: pid, started: started) }

    @Test func theCopyThatStartedFirstKeepsRunning() {
        let me = copy(500, 2_000_000)
        #expect(SingleInstance.decide(me: me, others: []) == .run)
        #expect(SingleInstance.decide(me: me, others: [copy(400, 2_000_001), copy(900, 3_000_000)]) == .run)
        #expect(SingleInstance.decide(me: me, others: [copy(900, 1_999_999)]) == .yield(to: 900))
        // The earliest of several, also when it has the highest number.
        #expect(SingleInstance.decide(me: me, others: [copy(300, 1_500_000), copy(700, 1_000_000)]) == .yield(to: 700))
    }

    @Test func aTieGoesToTheLowerProcessNumber() {
        let me = copy(500, 2_000_000)
        #expect(SingleInstance.decide(me: me, others: [copy(499, 2_000_000)]) == .yield(to: 499))
        #expect(SingleInstance.decide(me: me, others: [copy(501, 2_000_000)]) == .run)
        #expect(SingleInstance.decide(me: me, others: [copy(501, 2_000_000), copy(20, 2_000_000), copy(30, 2_000_000)])
                == .yield(to: 20))
    }

    /// Both copies reach the same answer whichever of them looks first, so exactly one keeps running.
    @Test func twoCopiesAlwaysAgree() {
        let cases = [(copy(10, 5), copy(11, 5)), (copy(11, 4), copy(10, 5)), (copy(10, 4), copy(11, 5)), (copy(7, 9), copy(3, 9))]
        for (a, b) in cases {
            let first = SingleInstance.decide(me: a, others: [b]), second = SingleInstance.decide(me: b, others: [a])
            #expect((first == .run) != (second == .run))
            if first != .run { #expect(first == .yield(to: b.pid)) }
            if second != .run { #expect(second == .yield(to: a.pid)) }
        }
    }

    @Test func offlineCommandsAndDiagnosticModesAreNotSessions() {
        #expect(SingleInstance.session(arguments: []))
        #expect(SingleInstance.session(arguments: ["--quiet"]))
        // LaunchServices and debuggers may add arguments of their own.
        #expect(SingleInstance.session(arguments: ["-NSDocumentRevisionsDebugMode", "YES"]))
        let modes = ["windows", "switch", "fast-switch", "access", "shortcuts", "dial", "drag"].map { "--check-" + $0 }
            + ["window", "drag"].map { "--fixture-" + $0 } + ["--preview-layout", "--configuration-schema"]
        for mode in modes {
            #expect(!SingleInstance.session(arguments: [mode]))
            #expect(!SingleInstance.session(arguments: [mode, "extra"]))
        }
    }

    @Test func onlyOtherSessionsOfTheSameProgramCount() {
        let paths: [pid_t: String] = [
            1: "/Applications/Reprise.app/Contents/MacOS/Reprise", 2: "/opt/build/debug/Reprise",
            3: "/Applications/Other.app/Contents/MacOS/Other", 4: "/Applications/Reprise.app/Contents/MacOS/Reprise",
            5: "/Applications/Reprise.app/Contents/MacOS/Reprise", 6: "/Applications/Reprise.app/Contents/MacOS/Reprise",
            7: "/Applications/Reprise.app/Contents/Helpers/reprise-mcp", 9: "/Applications/Reprise.app/Contents/MacOS/Reprise"
        ]
        let arguments: [pid_t: [String]] = [
            1: ["/Applications/Reprise.app/Contents/MacOS/Reprise"], 2: ["Reprise", "--quiet"], 3: ["Other"],
            4: ["Reprise", "--check-" + "access"], 5: ["Reprise"], 7: ["reprise-mcp"], 9: ["Reprise"]
        ]
        let starts: [pid_t: Int64] = [1: 100, 2: 200, 3: 300, 4: 400, 6: 600, 7: 700, 9: 900]
        let found = SingleInstance.copies(besides: 9, named: "Reprise", among: [1, 2, 3, 4, 5, 6, 7, 8, 9],
                                          executable: { paths[$0] }, arguments: { arguments[$0] }, started: { starts[$0] })
        // 3 and 7 are other programs, 4 is a diagnostic run, 5 ended before its start time was read, 8 is gone and
        // 9 is the copy that asks. 6 does not show its arguments and counts, since it may be working.
        #expect(found == [copy(1, 100), copy(2, 200), copy(6, 600)])
    }

    @Test func theKernelKnowsThisProcess() throws {
        let pid = getpid()
        let started = try #require(ProcessFacts.started(pid))
        let now = Int64(Date().timeIntervalSince1970 * 1_000_000)
        #expect(started > now - 86_400_000_000 && started <= now)
        #expect(ProcessFacts.started(pid) == started)
        let path = try #require(ProcessFacts.executable(pid))
        #expect(path.hasPrefix("/"))
        #expect(ProcessFacts.arguments(pid) == CommandLine.arguments)
        #expect(ProcessFacts.own().contains(pid))
        // A number that no process has.
        #expect(ProcessFacts.started(-1) == nil && ProcessFacts.arguments(-1) == nil)
    }
}
