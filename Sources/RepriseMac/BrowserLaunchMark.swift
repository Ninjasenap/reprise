import CryptoKit
import Darwin
import Foundation

/// Continuity hint only. A mark grants no authentication or authority.
extension ProjectBrowser.Profile {
    private static let launchMark = "app.reprise.edge-launch.v1"

    /// The caller holds the profile lock and has independently verified the process.
    func recordLaunch(pid: pid_t, launched: Date) throws {
        guard let digest = launchDigest(pid: pid, launched: launched),
              fsetxattr(fd, Self.launchMark, digest, digest.count, 0, 0) == 0,
              readLaunchMark() == digest,
              launchDigest(pid: pid, launched: launched) == digest
        else { throw ProjectBrowser.Failure.uncertain }
    }

    func matchesLaunch(pid: pid_t, launched: Date) -> Bool {
        guard let digest = launchDigest(pid: pid, launched: launched),
              readLaunchMark() == digest
        else { return false }
        // Check the pinned identities again after reading the mark.
        return launchDigest(pid: pid, launched: launched) == digest && readLaunchMark() == digest
    }

    /// A browser that a build before this one opened is marked with its launch date, which was the proof of a
    /// process lifetime then. `earlier` is the launch date of the same, already verified process.
    func matchesLaunch(pid: pid_t, launched: Date, earlier: Date?) -> Bool {
        if matchesLaunch(pid: pid, launched: launched) { return true }
        guard let earlier, earlier != launched else { return false }
        return matchesLaunch(pid: pid, launched: earlier)
    }

    private func readLaunchMark() -> [UInt8]? {
        // An oversized mark returns an extra byte or ERANGE.
        var bytes = [UInt8](repeating: 0, count: SHA256.Digest.byteCount + 1)
        let count = fgetxattr(fd, Self.launchMark, &bytes, bytes.count, 0, 0)
        return count == SHA256.Digest.byteCount ? Array(bytes.prefix(count)) : nil
    }

    private func launchDigest(pid: pid_t, launched: Date) -> [UInt8]? {
        let launch = launched.timeIntervalSinceReferenceDate
        let project = url.lastPathComponent
        guard pid > 0, launch.isFinite, launched.timeIntervalSince1970 > 0,
              UUID(uuidString: project)?.uuidString == project,
              let lock = try? readLock(), lock.pid == pid
        else { return nil }

        let now = Date().timeIntervalSinceReferenceDate
        let times = lock.times.map {
            Double($0.tv_sec) - Date.timeIntervalBetween1970AndReferenceDate + Double($0.tv_nsec) / 1e9
        }
        guard launch <= now, times.allSatisfy({ $0 >= launch && $0 <= now }) else { return nil }

        // Prefix variable fields with their length. Encode every integer as 64-bit big-endian.
        var message = [UInt8]()
        func append(_ value: UInt64) {
            message += withUnsafeBytes(of: value.bigEndian) { Array($0) }
        }
        func append(_ bytes: [UInt8]) {
            append(UInt64(bytes.count))
            message += bytes
        }
        append(Array(Self.launchMark.utf8))
        append(Array(project.utf8))
        append(UInt64(pid))
        append(launch.bitPattern)
        for field in lock.directory + lock.fields { append(field) }
        append(lock.target)
        return Array(SHA256.hash(data: message))
    }
}
