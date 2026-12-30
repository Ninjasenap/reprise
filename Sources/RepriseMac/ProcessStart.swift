import AppKit
import Darwin

/// When a process started, as the proof of one process lifetime. macOS gives the number of a process that has ended
/// to a new one, but never with the same start.
///
/// The kernel is the source. It knows the start of every process from its first moment and never changes it.
/// `NSRunningApplication.launchDate` is missing for every process that LaunchServices did not start, such as Finder
/// and an app run from a shell, and where it exists it is taken a few milliseconds, at most a quarter of a second
/// as measured, before the kernel's time. It stands in only where the kernel refuses to say, as for another user's
/// process. Compare a start only with another value from here.
///
/// Reads the process table and changes nothing. Keeps nothing either: one question to the kernel takes less than a
/// microsecond, which is less than the launch date took.
package enum ProcessStart {
    /// What the kernel says about a process number.
    enum Answer: Equatable, Sendable {
        case started(Date)
        /// No such process, or one that has ended and only waits to be collected.
        case gone
        /// The kernel keeps it to itself.
        case refused
    }

    /// The start of the process that has this number now.
    package static func of(pid: pid_t) -> Date? {
        choose(ask(pid)) { NSRunningApplication(processIdentifier: pid)?.launchDate }
    }

    /// The start of the application's process. Nil once the application has ended.
    ///
    /// Asks by the application's process number without matching the two again, since LaunchServices takes about a
    /// hundred times longer to compare two applications than the kernel takes to answer. A number that has gone to
    /// another process gives another start, so a comparison with a start from before still fails. A caller that
    /// takes the answer as proof on its own must first find this very application at its number.
    package static func of(_ app: NSRunningApplication) -> Date? {
        guard !app.isTerminated else { return nil }
        return choose(ask(app.processIdentifier)) { app.launchDate }
    }

    /// The kernel's time, and the launch date only where the kernel refuses to say.
    static func choose(_ answer: Answer, launched: () -> Date?) -> Date? {
        switch answer {
        case .started(let date): date
        case .gone: nil
        case .refused: launched()
        }
    }

    static func ask(_ pid: pid_t) -> Answer {
        guard pid > 0 else { return .gone }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        errno = 0
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            return errno == ESRCH ? .gone : .refused
        }
        guard info.pbi_pid == UInt32(pid), info.pbi_status != UInt32(SZOMB) else { return .gone }
        return date(seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec).map { .started($0) } ?? .refused
    }

    /// Whole microseconds since 1970, as the kernel counts them. The same time always gives the same date, and the
    /// seconds are counted from the reference date first, so that a microsecond is never lost in rounding.
    static func date(seconds: UInt64, microseconds: UInt64) -> Date? {
        guard seconds > 0, seconds < 1 << 36, microseconds < 1_000_000 else { return nil }
        let whole = Int64(seconds) - Int64(Date.timeIntervalBetween1970AndReferenceDate)
        return Date(timeIntervalSinceReferenceDate: Double(whole) + Double(microseconds) / 1_000_000)
    }
}
