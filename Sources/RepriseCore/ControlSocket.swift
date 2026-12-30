import Darwin
import Foundation

package enum ControlSocketError: Error, Equatable {
    /// Reprise is not running or does not allow assistants.
    case unreachable
    /// Another copy of the app already answers.
    case inUse
    case unsafe
    /// The request may have been carried out even though no answer arrived.
    case noReply
    case tooLarge
}

/// One line of JSON each way over a private Unix socket. Only processes of the same user can connect: the folder
/// and the socket are private, and the kernel's record of the peer is checked as well.
package enum ControlSocket {
    package static let folder = "Control"
    package static let name = "control.sock"
    /// Locked by the copy of the app that listens, in the same folder as the socket.
    package static let lockName = "control.lock"
    package static let requestLimit = 64 * 1024
    package static let replyLimit = 512 * 1024
    /// Checking an app's signature can take several seconds.
    package static let replySeconds = 45
    /// For a whole request line, and for writing a whole reply. Each is at most half a megabyte, written in one go
    /// by a process on this Mac, which takes milliseconds. A peer that needs seconds is stuck or holds a slot on
    /// purpose, and three seconds still leave room for a Mac under load.
    package static let requestSeconds = 3
    /// What a client is told when every slot is taken.
    package static let busyText = "Reprise har för många samtidiga förfrågningar. Inget har ändrats."

    package static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Reprise", isDirectory: true)
    }

    package static func path(in directory: URL) -> String {
        directory.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(name).path
    }

    // MARK: - Client

    package static func send(_ request: Data, directory: URL = defaultDirectory) throws -> Data {
        guard request.count < requestLimit, !request.contains(0x0A) else { throw ControlSocketError.tooLarge }
        let fd = try connect(path(in: directory))
        defer { close(fd) }
        guard isSameUser(fd) else { throw ControlSocketError.unsafe }
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw ControlSocketError.unreachable }
        guard write(request + [0x0A], to: fd, by: Deadline(seconds: Double(requestSeconds))) else {
            // A server with every slot taken answers and closes without reading the request, so the answer can
            // be waiting even though the request could not be written.
            if let reply = readLine(fd, limit: replyLimit, by: Deadline(seconds: Double(requestSeconds))) {
                return reply
            }
            throw ControlSocketError.unreachable
        }
        guard let reply = readLine(fd, limit: replyLimit, by: Deadline(seconds: Double(replySeconds)))
        else { throw ControlSocketError.noReply }
        return reply
    }

    // MARK: - Shared

    fileprivate static func address(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard !bytes.contains(0), bytes.count < MemoryLayout.size(ofValue: address.sun_path)
        else { throw ControlSocketError.unsafe }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }

    fileprivate static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        var address = try address(path)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    fileprivate static func open() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlSocketError.unreachable }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        prepare(fd)
        return fd
    }

    fileprivate static func connect(_ path: String) throws -> Int32 {
        let fd = try open()
        do {
            guard try withAddress(path, { Darwin.connect(fd, $0, $1) }) == 0 else { throw ControlSocketError.unreachable }
        } catch {
            close(fd)
            throw error
        }
        return fd
    }

    /// A peer that leaves early must fail the write, not end this process.
    fileprivate static func prepare(_ fd: Int32) {
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// The time by which a whole line must have been read or written, however slowly the peer goes. A time limit
    /// on each read or write would start again at every byte.
    fileprivate struct Deadline {
        private let end: UInt64

        init(seconds: Double) { end = DispatchTime.now().uptimeNanoseconds + UInt64(seconds * 1_000_000_000) }

        /// True when the descriptor can be read or written, or has failed, which the next call then reports.
        /// False when the time is up.
        func wait(_ fd: Int32, for events: Int32) -> Bool {
            while true {
                let now = DispatchTime.now().uptimeNanoseconds
                guard now < end else { return false }
                // Rounded up, so that the last part of a millisecond is not spent in a busy loop.
                let milliseconds = Int32(min((end - now + 999_999) / 1_000_000, UInt64(Int32.max)))
                var state = pollfd(fd: fd, events: Int16(events), revents: 0)
                let ready = poll(&state, 1, milliseconds)
                if ready > 0 { return true }
                if ready < 0, errno != EINTR { return false }
            }
        }
    }

    fileprivate static func isSameUser(_ fd: Int32) -> Bool {
        var user = uid_t(), group = gid_t()
        return getpeereid(fd, &user, &group) == 0 && user == geteuid()
    }

    /// Nil if the line is too long, incomplete or late. The descriptor must not block.
    fileprivate static func readLine(_ fd: Int32, limit: Int, by deadline: Deadline) -> Data? {
        var line = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while deadline.wait(fd, for: POLLIN) {
            let count = read(fd, &chunk, chunk.count)
            if count < 0, errno == EINTR || errno == EAGAIN { continue }
            guard count > 0 else { return nil }
            if let end = chunk[..<count].firstIndex(of: 0x0A) {
                line.append(contentsOf: chunk[..<end])
                return line.count <= limit ? line : nil
            }
            line.append(contentsOf: chunk[..<count])
            guard line.count <= limit else { return nil }
        }
        return nil
    }

    /// False if the peer is gone or does not take it all in time. The descriptor must not block.
    fileprivate static func write(_ data: Data, to fd: Int32, by deadline: Deadline) -> Bool {
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return false }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(fd, base + offset, buffer.count - offset)
                if count > 0 {
                    offset += count
                } else if count < 0, errno == EAGAIN {
                    guard deadline.wait(fd, for: POLLOUT) else { return false }
                } else if count == 0 || errno != EINTR {
                    return false
                }
            }
            return true
        }
    }

    /// For a client that finds every slot taken. Short enough for the buffer of a new connection, so one call
    /// that never waits is enough, and the queue that takes new connections is not held up.
    fileprivate static func refuse(_ fd: Int32) {
        guard let reply = try? JSONEncoder().encode(ControlReply(ok: false, text: busyText)) else { return }
        _ = (reply + [0x0A]).withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
    }
}

/// The app's end. Accepts nothing until `init` has returned, and nothing after `stop`.
package final class ControlServer: @unchecked Sendable {
    /// Requests that wait at the same time. More than this is a client gone wrong.
    package static let maximumPending = 8
    /// Connections that may wait to be taken, the most the system allows. It refuses the next one, and that
    /// client learns only that nothing answered. Taking a connection never waits for a peer, so this is room for
    /// a burst. The limit on requests is `maximumPending`, and a client beyond it is told why.
    private static let backlog = SOMAXCONN

    private enum Admission { case admitted, busy, stopped }

    private let descriptor: Int32
    /// Holds the lock for as long as this copy may own the socket.
    private let lockDescriptor: Int32
    private let requestSeconds: Double
    private let path: String
    private let inode: ino_t
    private let source: any DispatchSourceRead
    private let work = DispatchQueue(label: "se.ninjasenap.Reprise.control", attributes: .concurrent)
    private let lock = NSLock()
    private var pending = 0
    private var stopped = false

    package convenience init(directory: URL = ControlSocket.defaultDirectory,
                             handle: @escaping @Sendable (Data) async -> Data) throws {
        try self.init(directory: directory, requestSeconds: Double(ControlSocket.requestSeconds), handle: handle)
    }

    /// For tests, which cannot wait for the real time limit. `pause` runs between finding an old socket dead and
    /// removing it, which is where a second copy starting at the same time could get in.
    init(directory: URL, requestSeconds: Double, beforeReplacing pause: () -> Void = {},
         handle: @escaping @Sendable (Data) async -> Data) throws {
        self.requestSeconds = requestSeconds
        let folder = directory.appendingPathComponent(ControlSocket.folder, isDirectory: true).path
        path = ControlSocket.path(in: directory)
        guard mkdir(folder, 0o700) == 0 || errno == EEXIST else { throw ControlSocketError.unsafe }
        var info = stat()
        guard lstat(folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(),
              info.st_mode & 0o7777 == 0o700 else { throw ControlSocketError.unsafe }
        // Taken before the look at an old socket and held until `stop`. Two copies that start at once would
        // otherwise both find the old socket dead, and the slower one would remove the faster one's new socket.
        let held = try Self.takeLock(folder + "/" + ControlSocket.lockName)
        let socketPath = path, fd: Int32
        do {
            if lstat(socketPath, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else { throw ControlSocketError.unsafe }
                // A copy from before the lock existed can still be listening.
                if let other = try? ControlSocket.connect(socketPath) {
                    close(other)
                    throw ControlSocketError.inUse
                }
                // Left behind by a crash.
                pause()
                guard unlink(socketPath) == 0 else { throw ControlSocketError.unsafe }
            }
            fd = try ControlSocket.open()
            do {
                guard try ControlSocket.withAddress(socketPath, { bind(fd, $0, $1) }) == 0,
                      chmod(socketPath, 0o600) == 0, lstat(socketPath, &info) == 0, listen(fd, Self.backlog) == 0,
                      fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw ControlSocketError.unsafe }
            } catch {
                close(fd)
                throw error
            }
        } catch {
            close(held)
            throw error
        }
        lockDescriptor = held
        descriptor = fd
        inode = info.st_ino
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "se.ninjasenap.Reprise.control.accept"))
        source.setEventHandler { [weak self] in self?.accept(handle) }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { stop() }

    /// Throws `inUse` while another copy holds the lock. The system releases it if this copy ends in any way. The
    /// file is never removed, since two copies could then each lock a file of their own under the same name.
    private static func takeLock(_ path: String) throws -> Int32 {
        let fd = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ControlSocketError.unsafe }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              fchmod(fd, 0o600) == 0 else {
            close(fd)
            throw ControlSocketError.unsafe
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let taken = errno == EWOULDBLOCK
            close(fd)
            throw taken ? ControlSocketError.inUse : ControlSocketError.unsafe
        }
        return fd
    }

    package func stop() {
        let first = lock.withLock {
            defer { stopped = true }
            return !stopped
        }
        guard first else { return }
        source.cancel()
        // Never remove a socket that another copy has created meanwhile.
        var info = stat()
        if lstat(path, &info) == 0, info.st_ino == inode { unlink(path) }
        // Last, so that the next copy finds no socket of this one.
        close(lockDescriptor)
    }

    private func accept(_ handle: @escaping @Sendable (Data) async -> Data) {
        while true {
            let fd = Darwin.accept(descriptor, nil, nil)
            guard fd >= 0 else { return }
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            ControlSocket.prepare(fd)
            // Nothing on this queue may wait for a peer, since it takes every new connection.
            guard ControlSocket.isSameUser(fd), fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
                close(fd)
                continue
            }
            let admission: Admission = lock.withLock {
                if stopped { return .stopped }
                guard pending < Self.maximumPending else { return .busy }
                pending += 1
                return .admitted
            }
            guard admission == .admitted else {
                if admission == .busy { ControlSocket.refuse(fd) }
                close(fd)
                continue
            }
            // Counted from here, so that waiting for a thread is no way to stretch it.
            let deadline = ControlSocket.Deadline(seconds: requestSeconds)
            work.async { [self] in
                guard let request = ControlSocket.readLine(fd, limit: ControlSocket.requestLimit, by: deadline) else {
                    close(fd)
                    finish()
                    return
                }
                Task {
                    let reply = await handle(request)
                    self.work.async {
                        // A peer that takes its answer a byte at a time holds the slot no longer than a slow sender.
                        let deadline = ControlSocket.Deadline(seconds: self.requestSeconds)
                        _ = ControlSocket.write(reply + [0x0A], to: fd, by: deadline)
                        close(fd)
                        self.finish()
                    }
                }
            }
        }
    }

    private func finish() { lock.withLock { pending -= 1 } }
}
