import Darwin
import Foundation
import RepriseCore

extension ProjectBrowser.Profile {
    /// One consistent observation of a profile's SingletonLock.
    struct LockEvidence {
        let pid: pid_t
        let target: [UInt8]
        let directory: [UInt64]
        let fields: [UInt64]
        let times: [timespec]
    }

    /// False only when every catalogue profile is absent, unlocked or strictly owned by another PID.
    /// Any doubt returns true. Needs no launch mark, so it also holds after a restart.
    static func mayBeDedicated(pid: pid_t, projects: [UUID], root: URL) -> Bool {
        guard pid > 0, root.isFileURL, (root.host ?? "").isEmpty, root.path.hasPrefix("/"),
              !projects.isEmpty, projects.count <= ProjectBook.maximumProjects,
              Set(projects).count == projects.count
        else { return true }

        var owners = Set<pid_t>()
        for project in projects {
            let profile: Self
            do {
                profile = try Self(root: root, project: project, create: false)
            } catch ProjectBrowser.Failure.absent {
                continue
            } catch {
                return true
            }
            do {
                guard let lock = try profile.readLock() else { continue }
                guard lock.pid != pid, owners.insert(lock.pid).inserted else { return true }
            } catch {
                return true
            }
        }
        return false
    }

    /// Processes that certainly hold a project's profile, also those from before a restart. A doubtful profile adds
    /// nothing, so its process still counts as an ordinary Edge and prevents a second one from opening.
    static func dedicated(projects: [UUID], root: URL) -> Set<pid_t> {
        Set(projects.compactMap { try? Self(root: root, project: $0, create: false).readLock()?.pid })
    }

    /// Returns nil only when the lock is absent at the first look. All other doubt throws `uncertain`.
    func readLock() throws -> LockEvidence? {
        try requireCurrent()
        let directory = try directoryFields()
        guard let before = try lockInfo() else {
            try requireCurrent()
            guard try directoryFields() == directory, try lockInfo() == nil
            else { throw ProjectBrowser.Failure.uncertain }
            return nil
        }
        let (pid, target) = try lockTarget()
        guard Int64(target.count) == before.st_size,
              let after = try lockInfo(),
              Self.lockFields(before) == Self.lockFields(after),
              before.st_size == after.st_size
        else { throw ProjectBrowser.Failure.uncertain }
        try requireCurrent()
        guard try directoryFields() == directory else { throw ProjectBrowser.Failure.uncertain }
        return LockEvidence(
            pid: pid, target: target, directory: directory,
            fields: Self.lockFields(after), times: Self.lockTimes(after)
        )
    }

    /// A pinned profile that has since vanished is an error, never an absent profile.
    private func requireCurrent() throws {
        do { try validate() } catch { throw ProjectBrowser.Failure.uncertain }
    }

    private func directoryFields() throws -> [UInt64] {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, Self.privateMode(info)
        else { throw ProjectBrowser.Failure.uncertain }
        return [UInt64(bitPattern: Int64(info.st_dev)), UInt64(info.st_ino)]
    }

    private func lockInfo() throws -> stat? {
        var info = stat()
        guard fstatat(fd, "SingletonLock", &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return nil }
            throw ProjectBrowser.Failure.uncertain
        }
        guard info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFLNK, info.st_nlink == 1
        else { throw ProjectBrowser.Failure.uncertain }
        return info
    }

    private static func lockTimes(_ info: stat) -> [timespec] {
        [info.st_birthtimespec, info.st_mtimespec, info.st_ctimespec]
    }

    private static func lockFields(_ info: stat) -> [UInt64] {
        [UInt64(bitPattern: Int64(info.st_dev)), UInt64(info.st_ino)]
            + lockTimes(info).flatMap {
                [UInt64(bitPattern: Int64($0.tv_sec)), UInt64(bitPattern: Int64($0.tv_nsec))]
            }
    }

    private func lockTarget() throws -> (pid_t, [UInt8]) {
        var bytes = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let count = readlinkat(fd, "SingletonLock", &bytes, bytes.count)
        guard count > 0, count < bytes.count else { throw ProjectBrowser.Failure.uncertain }
        let target = Array(bytes.prefix(count))
        guard let pid = Self.lockOwner(target) else { throw ProjectBrowser.Failure.uncertain }
        return (pid, target)
    }

    /// Accept a hostname and canonical PID, never a path, a signed PID or an invisible prefix.
    private static func lockOwner(_ target: [UInt8]) -> pid_t? {
        guard let dash = target.lastIndex(of: UInt8(ascii: "-")) else { return nil }
        let digits = target[(dash + 1)...]
        guard (1...10).contains(digits.count),
              let pid = pid_t(String(decoding: digits, as: UTF8.self)), pid > 0,
              String(pid).utf8.elementsEqual(digits)
        else { return nil }

        let host = target[..<dash]
        func alphanumeric(_ byte: UInt8) -> Bool {
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
        }
        guard let first = host.first, let last = host.last, alphanumeric(first), alphanumeric(last),
              host.allSatisfy({ alphanumeric($0) || ".-_".utf8.contains($0) }) else { return nil }
        return pid
    }
}
