import Darwin
import Foundation
import Testing
@testable import RepriseCore

/// Uses a private folder of its own. Never the running app's socket.
struct ControlSocketTests {
    private func withFolder(_ body: (URL) throws -> Void) throws {
        // The path of a socket must be short, which the usual temporary folder is not.
        let url = URL(fileURLWithPath: "/private/tmp/rc-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: url) }
        try body(url)
    }

    private func mode(_ path: String) -> mode_t {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mode & 0o7777 : 0
    }

    @Test func answersManyRequestsAndStaysPrivate() throws {
        try withFolder { folder in
            let server = try ControlServer(directory: folder) { Data("svar ".utf8) + $0 }
            defer { server.stop() }
            for text in ["ett", "två", String(repeating: "x", count: 20_000)] {
                #expect(try ControlSocket.send(Data(text.utf8), directory: folder) == Data("svar \(text)".utf8))
            }
            let path = ControlSocket.path(in: folder)
            #expect(mode(path) == 0o600 && mode((path as NSString).deletingLastPathComponent) == 0o700)
        }
    }

    @Test func nothingAnswersBeforeOrAfter() throws {
        try withFolder { folder in
            #expect(throws: ControlSocketError.unreachable) { try ControlSocket.send(Data("a".utf8), directory: folder) }
            let server = try ControlServer(directory: folder) { $0 }
            server.stop()
            #expect(mode(ControlSocket.path(in: folder)) == 0)
            #expect(throws: ControlSocketError.unreachable) { try ControlSocket.send(Data("a".utf8), directory: folder) }
        }
    }

    @Test func aSecondCopyNeverTakesOver() throws {
        try withFolder { folder in
            let first = try ControlServer(directory: folder) { _ in Data("first".utf8) }
            defer { first.stop() }
            #expect(throws: ControlSocketError.inUse) { try ControlServer(directory: folder) { $0 } }
            #expect(try ControlSocket.send(Data("a".utf8), directory: folder) == Data("first".utf8))
        }
    }

    @Test func replacesASocketLeftByACrash() throws {
        try withFolder { folder in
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
            #expect(bound == 0)
            let server = try ControlServer(directory: folder) { $0 }
            defer { server.stop() }
            #expect(try ControlSocket.send(Data("a".utf8), directory: folder) == Data("a".utf8))
        }
    }

    @Test func refusesAnUnsafePlace() throws {
        try withFolder { folder in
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

    @Test func refusesTooLongRequests() throws {
        try withFolder { folder in
            let long = Data(repeating: 0x61, count: ControlSocket.requestLimit)
            #expect(throws: ControlSocketError.tooLarge) { try ControlSocket.send(long, directory: folder) }
            #expect(throws: ControlSocketError.tooLarge) { try ControlSocket.send(Data("a\nb".utf8), directory: folder) }
        }
    }
}
