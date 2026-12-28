import Darwin
import Dispatch
import Foundation
import os
import RepriseCore
import Testing
@testable import RepriseApp

private let validJSON = #"{"version":1,"project":"ABCDEF01-2345-4678-9ABC-DEF012345678","revision":7,"#
    + #""command":"Spara layout 50/50 som Test","width":800,"height":600}"#
private let previewLine = Data((
    #"{"approvalRequired":true,"proposal":{"changes":[{"id":"ABCDEF01-2345-4678-9ABC-DEF012345678","#
    + #""name":"Test","op":"zones","rows":"1","widths":"50/50"}],"revision":7,"version":1},"#
    + #""status":"preview","version":1,"zones":[{"height":600,"index":1,"width":400,"x":0,"y":0},"#
    + #"{"height":600,"index":2,"width":400,"x":400,"y":0}]}"# + "\n"
).utf8)
private let invalidLine = Data((#"{"version":1,"status":"invalid"}"# + "\n").utf8)

private enum PipeFailure: Error { case timeout, earlyResponse, unavailable }

private enum Ending {
    case close
    /// Requires the CLI to stay pending after every chunk, then sends EOF.
    case pendingThenClose
    case holdOpen
}

private func readable(_ pipe: Pipe) throws -> Bool {
    var descriptor = pollfd(fd: pipe.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
    let ready = poll(&descriptor, 1, 0)
    guard ready >= 0 else { throw PipeFailure.unavailable }
    return ready > 0
}

/// Wait for the worker to consume this chunk before writing the next one.
private func requirePending(input: Pipe, output: Pipe, done: DispatchGroup) throws {
    let deadline = DispatchTime.now() + .seconds(3)
    repeat {
        guard done.wait(timeout: .now() + .milliseconds(2)) == .timedOut,
              try !readable(output) else { throw PipeFailure.earlyResponse }
        guard DispatchTime.now() < deadline else { throw PipeFailure.timeout }
    } while try readable(input)
    // At the last chunk the full JSON is already valid. It must still be waiting for EOF.
    guard done.wait(timeout: .now() + .milliseconds(2)) == .timedOut,
          try !readable(output) else { throw PipeFailure.earlyResponse }
}

private func invoke(
    _ chunks: [Data],
    ending: Ending = .close,
    brokenInput: Bool = false,
    brokenOutput: Bool = false
) throws -> (status: Int32?, output: Data) {
    let input = Pipe(), output = Pipe()
    let status = OSAllocatedUnfairLock<Int32?>(initialState: nil)
    let done = DispatchGroup()
    let writer = input.fileHandleForWriting
    var writerIsOpen = true
    // Also runs on timeout or a thrown error, so a stuck reader receives EOF.
    defer { if writerIsOpen { try? writer.close() } }

    // A synchronous worker on the shared queue can starve behind other blocking tests.
    // Keep both ends alive on timeout and confirm startup before timing a partial write.
    let started = DispatchSemaphore(value: 0)
    done.enter()
    Thread.detachNewThread {
        defer { done.leave() }
        started.signal()
        let code = LayoutPreviewCLI.run(
            input: brokenInput ? input.fileHandleForWriting : input.fileHandleForReading,
            output: brokenOutput ? output.fileHandleForReading : output.fileHandleForWriting
        )
        status.withLock { $0 = code }
    }
    guard started.wait(timeout: .now() + .seconds(5)) == .success else { throw PipeFailure.unavailable }

    for chunk in chunks {
        try writer.write(contentsOf: chunk)
        if ending == .pendingThenClose {
            try requirePending(input: input, output: output, done: done)
        }
    }
    if ending != .holdOpen {
        try writer.close()
        writerIsOpen = false
    }

    guard done.wait(timeout: .now() + .seconds(5)) == .success else { throw PipeFailure.timeout }
    try output.fileHandleForWriting.close()
    let bytes = try output.fileHandleForReading.readToEnd() ?? Data()
    return (status.withLock { $0 }, bytes)
}

/// A truncated prefix at the cap is itself valid. Silent truncation must fail the test.
private func padded(to count: Int) -> Data {
    Data(validJSON.utf8) + Data(repeating: 32, count: count - validJSON.utf8.count)
}

@Suite(.serialized)
struct LayoutPreviewCLITests {
    @Test func partialWritesProducePreviewOnlyAfterEOF() throws {
        let bytes = Data(validJSON.utf8)
        let chunks = [Data(bytes.prefix(17)), Data(bytes.dropFirst(17).prefix(40)), Data(bytes.dropFirst(57))]
        let result = try invoke(chunks, ending: .pendingThenClose)
        #expect(result.status == 0)
        #expect(result.output == previewLine)
    }

    @Test func repeatedRunsProduceIdenticalBytes() throws {
        for _ in 0..<3 {
            let result = try invoke([Data(validJSON.utf8)])
            #expect(result.status == 0)
            #expect(result.output == previewLine)
        }
    }

    @Test(arguments: [
        "",
        "{",
        "[]",
        validJSON + "{}",
        validJSON + "synthetic-secret",
        #"{"version":1,"command":"synthetic-secret"#,
        validJSON.replacingOccurrences(of: "Spara layout 50/50 som Test", with: "synthetic-secret"),
    ])
    func invalidInputIsRejectedWithoutEcho(json: String) throws {
        let result = try invoke([Data(json.utf8)])
        #expect(result.status == 65)
        #expect(result.output == invalidLine)
    }

    @Test(arguments: [
        validJSON.replacingOccurrences(of: #""width":800"#, with: #""width":1"#),
        validJSON.replacingOccurrences(of: "50/50 som", with: "50/50 i två rader som")
            .replacingOccurrences(of: #""height":600"#, with: #""height":1"#)
    ])
    func validRequestWithImpossibleGeometryIsRejected(json: String) throws {
        let bytes = Data(json.utf8)
        try #require(LayoutPreviewRequest(bytes) != nil)
        let result = try invoke([bytes])
        #expect(result.status == 65)
        #expect(result.output == invalidLine)
    }

    @Test func invalidUTF8IsRejected() throws {
        let result = try invoke([Data([0xFF, 0xFE, 0x00])])
        #expect(result.status == 65)
        #expect(result.output == invalidLine)
    }

    @Test func extraDataInLaterWriteIsRejected() throws {
        let result = try invoke([Data(validJSON.utf8), Data("{}".utf8)], ending: .pendingThenClose)
        #expect(result.status == 65)
        #expect(result.output == invalidLine)
    }

    @Test func exactCapIsAcceptedAfterEOF() throws {
        #expect(LayoutPreviewRequest.maxBytes == 4096)
        let result = try invoke([padded(to: LayoutPreviewRequest.maxBytes)], ending: .pendingThenClose)
        #expect(result.status == 0)
        #expect(result.output == previewLine)
    }

    @Test(arguments: [false, true])
    func oneByteOverCapIsRejected(writerStaysOpen: Bool) throws {
        let result = try invoke(
            [padded(to: LayoutPreviewRequest.maxBytes + 1)],
            ending: writerStaysOpen ? .holdOpen : .close
        )
        #expect(result.status == 65)
        #expect(result.output == invalidLine)
    }

    @Test func inputFailureReturnsIOError() throws {
        let result = try invoke([], ending: .holdOpen, brokenInput: true)
        #expect(result.status == 74)
        #expect(result.output.isEmpty)
    }

    @Test(arguments: [validJSON, "{"])
    func outputFailureReturnsIOError(json: String) throws {
        let result = try invoke([Data(json.utf8)], brokenOutput: true)
        #expect(result.status == 74)
        #expect(result.output.isEmpty)
    }
}
