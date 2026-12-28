import Darwin
import Foundation
import Testing
@testable import RepriseMCP

@Suite struct MessageLinesTests {
    private struct Rejected: Error {}

    private func transcript(
        _ bytes: Data, reply: (Data) throws -> Data? = { $0 }
    ) throws -> (status: Int32, output: Data, consumed: UInt64) {
        try transcript(bytes, finished: { false }, reply: reply)
    }

    private func transcript(
        _ bytes: Data, finished: () -> Bool, reply: (Data) throws -> Data?
    ) throws -> (status: Int32, output: Data, consumed: UInt64) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("input")
        let sink = folder.appendingPathComponent("output")
        try bytes.write(to: source)
        try Data().write(to: sink)
        let input = try FileHandle(forReadingFrom: source)
        let output = try FileHandle(forWritingTo: sink)
        defer {
            try? input.close()
            try? output.close()
        }
        let status = MessageLines.run(input: input, output: output, finished: finished, reply: reply)
        return (status, try Data(contentsOf: sink), try input.offset())
    }

    @Test func repliesBeforeEndOfInput() throws {
        let input = Pipe(), output = Pipe()
        let writer = input.fileHandleForWriting
        let reader = output.fileHandleForReading
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let code = MessageLines.run(input: input.fileHandleForReading,
                                        output: output.fileHandleForWriting) { $0 }
            if code == 0 { done.signal() }
        }
        // Release a blocked worker even when a poll or assertion fails.
        defer { try? writer.close() }

        for id in 1...2 {
            try writer.write(contentsOf: Data(#"{"id""#.utf8))
            try writer.write(contentsOf: Data(":\(id)}\r\n".utf8))
            var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            try #require(poll(&descriptor, 1, 5000) == 1)
            try #require(descriptor.revents & Int16(POLLIN) != 0)
            #expect(reader.availableData == Data("{\"id\":\(id)}\n".utf8))
        }
        try writer.close()
        #expect(done.wait(timeout: .now() + 5) == .success)
    }

    @Test func flushesLastReplyAndClosesEvenWhenMoreInputIsBuffered() throws {
        var received = 0
        let result = try transcript(Data("1\n2\n3\n".utf8), finished: { received == 2 }) { message in
            received += 1
            return message
        }
        #expect(result.status == 0)
        #expect(received == 2)
        #expect(result.output == Data("1\n2\n".utf8))
    }

    @Test func acceptsEmptyStreamAndBothLineEndings() throws {
        let empty = try transcript(Data())
        #expect(empty.status == 0)
        #expect(empty.output.isEmpty)

        let lines = try transcript(Data("{\t}\r\n\"å\"\n".utf8))
        #expect(lines.status == 0)
        #expect(lines.output == Data("{\t}\n\"å\"\n".utf8))
    }

    @Test func separatesCRLFSpanningTwoReads() throws {
        let line = Data("{}".utf8) + Data(repeating: 32, count: 4093)
        let result = try transcript(line + Data("\r\n{}\n".utf8))
        #expect(result.status == 0)
        #expect(result.output == line + Data("\n{}\n".utf8))
    }

    @Test(arguments: ["\n", "\r\n"])
    func acceptsExactByteLimit(ending: String) throws {
        #expect(MessageLines.limit == 32768)
        // The leading quote places one UTF-8 sequence across every 4 KiB boundary.
        let message = Data(("\"" + String(repeating: "é", count: MessageLines.limit / 2 - 1) + "\"").utf8)
        let result = try transcript(message + Data(ending.utf8))
        #expect(result.status == 0)
        #expect(result.output == message + Data("\n".utf8))
    }

    @Test func stopsReadingOversizeInput() throws {
        var calls = 0
        let bytes = Data(repeating: 0x61, count: MessageLines.limit * 4) + Data("\n{}\n".utf8)
        let result = try transcript(bytes) { message in
            calls += 1
            return message
        }
        #expect(result.status == 65)
        #expect(calls == 0)
        #expect(result.output.isEmpty)
        #expect(result.consumed <= UInt64(MessageLines.limit * 2))

        let oneOver = Data(repeating: 0x61, count: MessageLines.limit + 1) + Data("\n".utf8)
        #expect(try transcript(oneOver).status == 65)
    }

    @Test(arguments: [
        Array("\n{}\n".utf8), Array("\r\n{}\n".utf8), Array(" \t\n{}\n".utf8),
        Array("a\rb\n{}\n".utf8), Array("a\r\r\n{}\n".utf8),
        Array("a\u{0}\n{}\n".utf8), Array("a\u{1B}\n{}\n".utf8),
        [0xFF, 0x0A, 0x7B, 0x7D, 0x0A], [0xC3, 0x0A, 0x7B, 0x7D, 0x0A],
        Array("{}".utf8), Array("{}\r".utf8),
    ] as [[UInt8]])
    func stopsAtMalformedInput(bytes: [UInt8]) throws {
        var calls = 0
        let result = try transcript(Data("{}\n".utf8) + Data(bytes)) { message in
            calls += 1
            return message
        }
        #expect(result.status == 65)
        #expect(calls == 1)
        #expect(result.output == Data("{}\n".utf8))
    }

    @Test func handlesSilentLargeAndThrownReplies() throws {
        let large = Data([34]) + Data(repeating: 0x61, count: MessageLines.limit * 3) + [34]
        let result = try transcript(Data("{}\n[]\n".utf8)) { message in
            message == Data("{}".utf8) ? nil : large
        }
        #expect(result.status == 0)
        #expect(result.output == large + Data("\n".utf8))

        var calls = 0
        let thrown = try transcript(Data("{}\n{}\n".utf8)) { _ in
            calls += 1
            throw Rejected()
        }
        #expect(thrown.status == 65)
        #expect(calls == 1)
        #expect(thrown.output.isEmpty)
    }

    @Test(arguments: [[], [0x61, 0x0A, 0x62], [0x61, 0x0D], [0x61, 0x00], [0xFF]] as [[UInt8]])
    func refusesUncleanReply(reply: [UInt8]) throws {
        let result = try transcript(Data("{}\n".utf8)) { _ in Data(reply) }
        #expect(result.status == 65)
        #expect(result.output.isEmpty)
    }

    @Test func reportsFailedReadAndWrite() throws {
        let input = Pipe()
        let output = Pipe()
        // Each wrong pipe end fails immediately with EBADF.
        #expect(MessageLines.run(
            input: input.fileHandleForWriting, output: output.fileHandleForWriting, reply: { $0 }
        ) == 74)

        try input.fileHandleForWriting.write(contentsOf: Data("{}\n".utf8))
        try input.fileHandleForWriting.close()
        #expect(MessageLines.run(
            input: input.fileHandleForReading, output: output.fileHandleForReading, reply: { $0 }
        ) == 74)
    }
}
