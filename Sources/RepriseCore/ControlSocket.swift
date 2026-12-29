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
    package static let requestLimit = 64 * 1024
    package static let replyLimit = 512 * 1024
    /// Checking an app's signature can take several seconds.
    package static let replySeconds = 45
    fileprivate static let requestSeconds = 3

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
        limit(fd, receive: replySeconds, send: requestSeconds)
        guard write(request + [0x0A], to: fd) else { throw ControlSocketError.unreachable }
        guard let reply = readLine(fd, limit: replyLimit) else { throw ControlSocketError.noReply }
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

    fileprivate static func limit(_ fd: Int32, receive: Int, send: Int) {
        for (option, seconds) in [(SO_RCVTIMEO, receive), (SO_SNDTIMEO, send)] {
            var time = timeval(tv_sec: seconds, tv_usec: 0)
            _ = setsockopt(fd, SOL_SOCKET, option, &time, socklen_t(MemoryLayout<timeval>.size))
        }
    }

    fileprivate static func isSameUser(_ fd: Int32) -> Bool {
        var user = uid_t(), group = gid_t()
        return getpeereid(fd, &user, &group) == 0 && user == geteuid()
    }

    /// Nil if the line is too long, incomplete or late.
    fileprivate static func readLine(_ fd: Int32, limit: Int) -> Data? {
        var line = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            if let end = chunk[..<count].firstIndex(of: 0x0A) {
                line.append(contentsOf: chunk[..<end])
                return line.count <= limit ? line : nil
            }
            line.append(contentsOf: chunk[..<count])
            guard line.count <= limit else { return nil }
        }
    }

    fileprivate static func write(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return false }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(fd, base + offset, buffer.count - offset)
                if count > 0 { offset += count } else if count == 0 || errno != EINTR { return false }
            }
            return true
        }
    }
}

/// The app's end. Accepts nothing until `init` has returned, and nothing after `stop`.
package final class ControlServer: @unchecked Sendable {
    /// Requests that wait at the same time. More than this is a client gone wrong.
    private static let maximumPending = 8

    private let descriptor: Int32
    private let path: String
    private let inode: ino_t
    private let source: any DispatchSourceRead
    private let work = DispatchQueue(label: "se.ninjasenap.Reprise.control", attributes: .concurrent)
    private let lock = NSLock()
    private var pending = 0
    private var stopped = false

    package init(directory: URL = ControlSocket.defaultDirectory,
                 handle: @escaping @Sendable (Data) async -> Data) throws {
        let folder = directory.appendingPathComponent(ControlSocket.folder, isDirectory: true).path
        path = ControlSocket.path(in: directory)
        guard mkdir(folder, 0o700) == 0 || errno == EEXIST else { throw ControlSocketError.unsafe }
        var info = stat()
        guard lstat(folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(),
              info.st_mode & 0o7777 == 0o700 else { throw ControlSocketError.unsafe }
        if lstat(path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else { throw ControlSocketError.unsafe }
            if let other = try? ControlSocket.connect(path) {
                close(other)
                throw ControlSocketError.inUse
            }
            // Left behind by a crash.
            guard unlink(path) == 0 else { throw ControlSocketError.unsafe }
        }
        descriptor = try ControlSocket.open()
        let socketPath = path, fd = descriptor
        do {
            guard try ControlSocket.withAddress(socketPath, { bind(fd, $0, $1) }) == 0,
                  chmod(socketPath, 0o600) == 0, lstat(socketPath, &info) == 0, listen(fd, 8) == 0,
                  fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw ControlSocketError.unsafe }
        } catch {
            close(fd)
            throw error
        }
        inode = info.st_ino
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "se.ninjasenap.Reprise.control.accept"))
        source.setEventHandler { [weak self] in self?.accept(handle) }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { stop() }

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
    }

    private func accept(_ handle: @escaping @Sendable (Data) async -> Data) {
        while true {
            let fd = Darwin.accept(descriptor, nil, nil)
            guard fd >= 0 else { return }
            let admitted = lock.withLock {
                guard !stopped, pending < Self.maximumPending else { return false }
                pending += 1
                return true
            }
            guard admitted, ControlSocket.isSameUser(fd), fcntl(fd, F_SETFL, 0) == 0 else {
                close(fd)
                if admitted { finish() }
                continue
            }
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            ControlSocket.prepare(fd)
            ControlSocket.limit(fd, receive: ControlSocket.requestSeconds, send: ControlSocket.requestSeconds)
            work.async { [self] in
                guard let request = ControlSocket.readLine(fd, limit: ControlSocket.requestLimit) else {
                    close(fd)
                    finish()
                    return
                }
                Task {
                    let reply = await handle(request)
                    self.work.async {
                        _ = ControlSocket.write(reply + [0x0A], to: fd)
                        close(fd)
                        self.finish()
                    }
                }
            }
        }
    }

    private func finish() { lock.withLock { pending -= 1 } }
}
