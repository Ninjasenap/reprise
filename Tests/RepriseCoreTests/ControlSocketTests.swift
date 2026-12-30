import Darwin
import Foundation
import Testing
@testable import RepriseCore

/// Uses a private folder of its own. Never the running app's socket.
struct ControlSocketTests {
    /// The client blocks its thread, and the server's answer needs one of Swift's few shared threads. In the app
    /// they are different processes, so the client gets a thread of its own here too.
    private func send(_ request: Data, directory: URL) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue(label: "test.control.client").async {
                continuation.resume(with: Result { try ControlSocket.send(request, directory: directory) })
            }
        }
    }

    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        // The path of a socket must be short, which the usual temporary folder is not.
        let url = URL(fileURLWithPath: "/private/tmp/rc-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: url) }
        try await body(url)
    }

    /// For blocking calls, so that they never take one of the shared threads that the server answers on.
    private func apart<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue(label: "test.control.apart").async { continuation.resume(with: Result { try body() }) }
        }
    }

    /// A client of the test's own, for what the helper never does. The caller closes it.
    private func connect(_ folder: URL) throws -> Int32 {
        let path = ControlSocket.path(in: folder)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            close(fd)
            throw ControlSocketError.unreachable
        }
        return fd
    }

    /// Lets requests wait inside the server, and tells how many have come that far.
    private actor Gate {
        private var arrived = 0, isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func pass() async {
            arrived += 1
            if !isOpen { await withCheckedContinuation { waiting.append($0) } }
        }

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }

        func wait(for count: Int) async throws {
            let end = ContinuousClock.now + .seconds(10)
            while arrived < count, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(5)) }
            try #require(arrived == count)
        }
    }

    private func mode(_ path: String) -> mode_t {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mode & 0o7777 : 0
    }

    @Test func answersManyRequestsAndStaysPrivate() async throws {
        try await withFolder { folder in
            let server = try ControlServer(directory: folder) { Data("svar ".utf8) + $0 }
            defer { server.stop() }
            for text in ["ett", "två", String(repeating: "x", count: 20_000)] {
                #expect(try await send(Data(text.utf8), directory: folder) == Data("svar \(text)".utf8))
            }
            let path = ControlSocket.path(in: folder)
            #expect(mode(path) == 0o600 && mode((path as NSString).deletingLastPathComponent) == 0o700)
        }
    }

    @Test func nothingAnswersBeforeOrAfter() async throws {
        try await withFolder { folder in
            await #expect(throws: ControlSocketError.unreachable) { try await send(Data("a".utf8), directory: folder) }
            let server = try ControlServer(directory: folder) { $0 }
            server.stop()
            #expect(mode(ControlSocket.path(in: folder)) == 0)
            await #expect(throws: ControlSocketError.unreachable) { try await send(Data("a".utf8), directory: folder) }
        }
    }

    @Test func aSecondCopyNeverTakesOver() async throws {
        try await withFolder { folder in
            let first = try ControlServer(directory: folder) { _ in Data("first".utf8) }
            defer { first.stop() }
            #expect(throws: ControlSocketError.inUse) { try ControlServer(directory: folder) { $0 } }
            #expect(try await send(Data("a".utf8), directory: folder) == Data("first".utf8))
        }
    }

    /// A socket that nothing listens on, as a crash leaves it.
    private func leaveSocket(in folder: URL) throws {
        let path = ControlSocket.path(in: folder)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        close(fd)
        try #require(bound == 0)
    }

    private func inode(_ path: String) -> ino_t {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_ino : 0
    }

    @Test func replacesASocketLeftByACrash() async throws {
        try await withFolder { folder in
            try leaveSocket(in: folder)
            let server = try ControlServer(directory: folder) { $0 }
            defer { server.stop() }
            #expect(try await send(Data("a".utf8), directory: folder) == Data("a".utf8))
        }
    }

    /// Both copies find the old socket dead. The second then removes it, binds its own and listens, all before the
    /// first goes on. Without a lock, the first would remove the second's live socket and bind another, and each
    /// would believe that it was the one listening.
    @Test func twoCopiesStartingAtOnceNeverRemoveEachOthersSocket() async throws {
        try await withFolder { folder in
            try leaveSocket(in: folder)
            var second: Result<ControlServer, any Error>?
            let first = try ControlServer(directory: folder, requestSeconds: 3, beforeReplacing: {
                second = Result { try ControlServer(directory: folder) { _ in Data("second".utf8) } }
            }) { _ in Data("first".utf8) }
            defer {
                first.stop()
                (try? second?.get())?.stop()
            }
            #expect(throws: ControlSocketError.inUse) { _ = try #require(second).get() }
            #expect(try await send(Data("a".utf8), directory: folder) == Data("first".utf8))
        }
    }

    /// The lock is what tells a live copy from a socket that a crash left behind, at every moment of its life.
    @Test func holdsTheLockFromStartToStop() async throws {
        try await withFolder { folder in
            let socket = ControlSocket.path(in: folder)
            let lock = ((socket as NSString).deletingLastPathComponent as NSString).appendingPathComponent("control.lock")
            #expect(ControlSocket.lockName == "control.lock")
            let first = try ControlServer(directory: folder) { _ in Data("first".utf8) }
            #expect(mode(lock) == 0o600)
            let fd = open(lock, O_RDWR)
            defer { close(fd) }
            #expect(flock(fd, LOCK_EX | LOCK_NB) == -1 && errno == EWOULDBLOCK)
            first.stop()
            #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)

            // Held by someone else, the lock stops a new copy before it touches a socket that looks dead.
            try FileManager.default.removeItem(atPath: (socket as NSString).deletingLastPathComponent)
            try leaveSocket(in: folder)
            let other = open(lock, O_RDWR | O_CREAT, 0o600)
            defer { close(other) }
            #expect(flock(other, LOCK_EX | LOCK_NB) == 0)
            let left = inode(socket)
            #expect(throws: ControlSocketError.inUse) { try ControlServer(directory: folder) { $0 } }
            #expect(left != 0 && inode(socket) == left)

            #expect(flock(other, LOCK_UN) == 0)
            let next = try ControlServer(directory: folder) { _ in Data("next".utf8) }
            defer { next.stop() }
            #expect(try await send(Data("a".utf8), directory: folder) == Data("next".utf8))
        }
    }

    @Test func refusesALockThatIsNotAPlainFile() async throws {
        try await withFolder { folder in
            let inner = (ControlSocket.path(in: folder) as NSString).deletingLastPathComponent
            let lock = (inner as NSString).appendingPathComponent(ControlSocket.lockName)
            let target = folder.appendingPathComponent("elsewhere").path
            try FileManager.default.createDirectory(atPath: inner, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            try Data("keep".utf8).write(to: URL(fileURLWithPath: target))
            #expect(symlink(target, lock) == 0)
            #expect(throws: ControlSocketError.unsafe) { try ControlServer(directory: folder) { $0 } }
            #expect(unlink(lock) == 0 && mkdir(lock, 0o700) == 0)
            #expect(throws: ControlSocketError.unsafe) { try ControlServer(directory: folder) { $0 } }
            #expect(try Data(contentsOf: URL(fileURLWithPath: target)) == Data("keep".utf8))
            #expect(mode(ControlSocket.path(in: folder)) == 0)
        }
    }

    @Test func refusesAnUnsafePlace() async throws {
        try await withFolder { folder in
            let path = ControlSocket.path(in: folder), inner = (path as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(atPath: inner, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o755])
            #expect(throws: ControlSocketError.unsafe) { try ControlServer(directory: folder) { $0 } }
            #expect(chmod(inner, 0o700) == 0)
            try Data("keep".utf8).write(to: URL(fileURLWithPath: path))
            #expect(throws: ControlSocketError.unsafe) { try ControlServer(directory: folder) { $0 } }
            #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Data("keep".utf8))
        }
    }

    /// A byte now and then would otherwise keep a slot for hours, and eight such senders would shut out everyone.
    @Test func aSlowSenderIsCutOffAtTheDeadline() async throws {
        #expect(ControlSocket.requestSeconds == 3)
        try await withFolder { folder in
            let limit = Duration.milliseconds(400)
            let server = try ControlServer(directory: folder, requestSeconds: 0.4) { $0 }
            defer { server.stop() }
            // The limit runs from when the server takes the connection, which is never before this.
            let start = ContinuousClock.now
            let fd = try connect(folder)
            defer { close(fd) }
            let lasted = try await apart {
                // Always sooner than the limit, and never a line ending. The write fails once the server has let go.
                while ContinuousClock.now - start < .seconds(20), write(fd, "a", 1) == 1 { usleep(20_000) }
                return ContinuousClock.now - start
            }
            // Not before the limit, which would say nothing about it, and not much later.
            #expect(lasted >= limit && lasted < limit + .seconds(5))
            #expect(try await send(Data("a".utf8), directory: folder) == Data("a".utf8))
        }
    }

    /// The same for a peer that takes its answer a byte at a time.
    @Test func aSlowReaderIsCutOffAtTheDeadline() async throws {
        try await withFolder { folder in
            let limit = Duration.milliseconds(400)
            let server = try ControlServer(directory: folder, requestSeconds: 0.4) { _ in
                Data(repeating: 0x61, count: 400_000)
            }
            defer { server.stop() }
            let start = ContinuousClock.now
            let fd = try connect(folder)
            defer { close(fd) }
            #expect(write(fd, "a\n", 2) == 2)
            let (lasted, taken) = try await apart {
                var byte: UInt8 = 0, taken = 0
                // A further write fails once the server has let go, while reading would go on from the buffer.
                while ContinuousClock.now - start < .seconds(20), write(fd, "a", 1) == 1 {
                    if read(fd, &byte, 1) == 1 { taken += 1 }
                    usleep(20_000)
                }
                return (ContinuousClock.now - start, taken)
            }
            #expect(taken > 0 && lasted >= limit && lasted < limit + .seconds(5))
        }
    }

    @Test func aClientOverCapacityIsToldSo() async throws {
        try await withFolder { folder in
            let gate = Gate()
            let server = try ControlServer(directory: folder) { request in
                await gate.pass()
                return request
            }
            defer { server.stop() }
            let held = (0..<8).map { number in Task { try await send(Data("held \(number)".utf8), directory: folder) } }
            try await gate.wait(for: 8)

            let busy = ControlReply(ok: false, text: "Reprise har för många samtidiga förfrågningar. Inget har ändrats.")
            // A long request cannot be written before the server has closed, and a short one usually can.
            for size in [1, 60_000, 1, 60_000, 1, 60_000] {
                let reply = try await send(Data(repeating: 0x61, count: size), directory: folder)
                #expect(try JSONDecoder().decode(ControlReply.self, from: reply) == busy)
            }
            await gate.open()
            for (number, task) in held.enumerated() { #expect(try await task.value == Data("held \(number)".utf8)) }
            #expect(try await send(Data("after".utf8), directory: folder) == Data("after".utf8))
        }
    }

    /// The system itself refuses a connection when as many as the listener asked room for wait to be taken. The
    /// client then learns nothing, and the helper can only guess that Reprise is closed. With room for a burst,
    /// every connection is taken, and the ones beyond the slots are told why.
    @Test func aBurstIsAnsweredAndNeverRefused() async throws {
        try await withFolder { folder in
            // The slots are held by silent connections until the time limit, which is set long after this test.
            let server = try ControlServer(directory: folder, requestSeconds: 600) { $0 }
            defer { server.stop() }
            // Fewer than the 128 that the system lets wait, and many more than the eight that used to.
            let total = 100
            var clients: [Int32] = []
            defer { clients.forEach { close($0) } }
            // As fast as one thread can, so that many wait at the same time.
            for _ in 0..<total { if let fd = try? connect(folder) { clients.append(fd) } }
            #expect(clients.count == total)

            let fds = clients
            let answers = try await apart {
                var answers = [Data](repeating: Data(), count: fds.count)
                let start = ContinuousClock.now
                var chunk = [UInt8](repeating: 0, count: 512)
                // Until all but the ones that got a slot have a whole line, or far longer than that can take.
                while answers.count(where: { $0.last == 0x0A }) < fds.count - ControlServer.maximumPending,
                      ContinuousClock.now - start < .seconds(20) {
                    var states = fds.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
                    guard poll(&states, nfds_t(states.count), 100) > 0 else { continue }
                    for (index, state) in states.enumerated() where state.revents != 0 && answers[index].last != 0x0A {
                        let count = recv(fds[index], &chunk, chunk.count, MSG_DONTWAIT)
                        if count > 0 { answers[index].append(contentsOf: chunk[..<count]) }
                    }
                }
                return answers
            }
            // Compared as values, since the order of the members of the line is not fixed.
            let busy = ControlReply(ok: false, text: ControlSocket.busyText)
            let told = answers.count { $0.last == 0x0A && (try? JSONDecoder().decode(ControlReply.self, from: $0.dropLast())) == busy }
            #expect(told == clients.count - ControlServer.maximumPending)
            #expect(answers.count(where: \.isEmpty) == ControlServer.maximumPending)
        }
    }

    @Test func refusesTooLongRequests() async throws {
        try await withFolder { folder in
            let long = Data(repeating: 0x61, count: ControlSocket.requestLimit)
            await #expect(throws: ControlSocketError.tooLarge) { try await send(long, directory: folder) }
            await #expect(throws: ControlSocketError.tooLarge) { try await send(Data("a\nb".utf8), directory: folder) }
        }
    }
}
