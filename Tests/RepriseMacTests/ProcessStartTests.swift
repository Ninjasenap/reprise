import AppKit
import Darwin
import Testing
@testable import RepriseMac

/// The kernel's start time as the proof of one process lifetime. Reads only this test process, children that the
/// tests start themselves and the first process of the system.
struct ProcessStartTests {
    private func bootTime() throws -> Date {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        var name: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        try #require(sysctl(&name, 2, &boot, &size, nil, 0) == 0)
        return Date(timeIntervalSince1970: Double(boot.tv_sec) + Double(boot.tv_usec) / 1_000_000)
    }

    @Test func thisProcessHasOneStartInThePastAfterBoot() throws {
        let pid = getpid()
        let first = try #require(ProcessStart.of(pid: pid))
        let second = try #require(ProcessStart.of(pid: pid))
        #expect(first.timeIntervalSinceReferenceDate.bitPattern == second.timeIntervalSinceReferenceDate.bitPattern)
        #expect(ProcessStart.ask(pid) == .started(first))
        #expect(first < Date())
        #expect(first > (try bootTime()))
    }

    @Test func anImpossibleProcessNumberHasNoStart() {
        for pid: pid_t in [0, -1, .min, .max] {
            #expect(ProcessStart.ask(pid) == .gone)
            #expect(ProcessStart.of(pid: pid) == nil)
        }
    }

    @Test func aProcessThatHasEndedHasNoStart() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try child.run()
        let pid = child.processIdentifier
        child.waitUntilExit()
        #expect(ProcessStart.ask(pid) == .gone)
        #expect(ProcessStart.of(pid: pid) == nil)
    }

    /// Its number stays taken until the parent has collected it, but it is no longer running.
    @Test func aProcessThatHasEndedButIsNotCollectedHasNoStart() throws {
        let path = "/usr/bin/true"
        var pid: pid_t = 0
        var arguments: [UnsafeMutablePointer<CChar>?] = [strdup(path), nil]
        defer { free(arguments[0]) }
        try #require(posix_spawn(&pid, path, nil, nil, &arguments, nil) == 0)
        var info = siginfo_t()
        try #require(waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) == 0)
        #expect(ProcessStart.ask(pid) == .gone)
        #expect(ProcessStart.of(pid: pid) == nil)
        var status: Int32 = 0
        try #require(waitpid(pid, &status, 0) == pid)
        #expect(ProcessStart.ask(pid) == .gone)
    }

    /// LaunchServices starts neither Finder nor an app that is run from a shell, so it has no launch date for them.
    @Test func aChildStartedDirectlyHasAStartThatLaunchServicesDoesNotKnow() throws {
        let requested = Date()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer {
            child.terminate()
            child.waitUntilExit()
        }
        let pid = child.processIdentifier
        let start = try #require(ProcessStart.of(pid: pid))
        #expect(NSRunningApplication(processIdentifier: pid) == nil)
        #expect(ProcessStart.of(pid: pid) == start)
        #expect(start >= requested && start <= Date())
        #expect(start != ProcessStart.of(pid: getpid()))
    }

    /// The kernel keeps the start of another user's process to itself. The first process always runs.
    @Test func theFirstProcessIsNeverGone() {
        #expect(ProcessStart.ask(1) != .gone)
        // It is no application, so no launch date stands in where the kernel refuses.
        if ProcessStart.ask(1) == .refused { #expect(ProcessStart.of(pid: 1) == nil) }
    }

    @Test func theLaunchDateStandsInOnlyWhereTheKernelRefuses() {
        let kernel = Date(timeIntervalSinceReferenceDate: 820_000_000.123456)
        let launched = kernel.addingTimeInterval(0.009)
        var asked = 0
        func choose(_ answer: ProcessStart.Answer, _ date: Date?) -> Date? {
            ProcessStart.choose(answer) {
                asked += 1
                return date
            }
        }
        #expect(choose(.started(kernel), launched) == kernel)
        #expect(choose(.gone, launched) == nil)
        #expect(asked == 0)
        #expect(choose(.refused, launched) == launched)
        #expect(choose(.refused, nil) == nil)
        #expect(asked == 2)
    }

    @Test func theSameKernelTimeAlwaysGivesTheSameDate() throws {
        let seconds: UInt64 = 1_798_000_000
        let first = try #require(ProcessStart.date(seconds: seconds, microseconds: 123_456))
        let again = try #require(ProcessStart.date(seconds: seconds, microseconds: 123_456))
        #expect(first.timeIntervalSinceReferenceDate.bitPattern == again.timeIntervalSinceReferenceDate.bitPattern)
        #expect(abs(first.timeIntervalSince1970 - 1_798_000_000.123456) < 0.000_001)
        // One microsecond apart is another process lifetime.
        #expect(first != ProcessStart.date(seconds: seconds, microseconds: 123_457))
        #expect(first != ProcessStart.date(seconds: seconds + 1, microseconds: 123_456))
        #expect(ProcessStart.date(seconds: 0, microseconds: 0) == nil)
        #expect(ProcessStart.date(seconds: seconds, microseconds: 1_000_000) == nil)
        #expect(ProcessStart.date(seconds: .max, microseconds: 0) == nil)
    }

    /// A test process is no application to LaunchServices, which then reports it as ended and without a number.
    @Test func anApplicationHasTheStartOfItsProcessWhileItRuns() {
        let own = NSRunningApplication.current
        let running = !own.isTerminated && own.processIdentifier == getpid()
        #expect(ProcessStart.of(own) == (running ? ProcessStart.of(pid: getpid()) : nil))
    }
}
