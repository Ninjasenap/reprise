import Darwin
import Foundation

/// Newline-delimited UTF-8 stdio transport. The session handles JSON parsing.
/// Returns 0 at a clean end of input, 65 for bad data and 74 for failed IO.
enum MessageLines {
    /// Largest accepted message in bytes, excluding its LF or CRLF ending.
    static let limit = 32768

    /// Why a line never reached the session.
    enum Defect: Equatable { case tooLong, malformed }

    /// Without `recover`, the first line that is not a message ends the run with 65. With it, a blank line is
    /// skipped, and any other such line is answered with what `recover` returns before reading goes on. A session
    /// that lasts as long as its client needs that, because the client loses every tool when the process ends.
    static func run(
        input: FileHandle, output: FileHandle, finished: () -> Bool = { false },
        recover: ((Defect) -> Data?)? = nil,
        reply: (Data) throws -> Data?
    ) -> Int32 {
        var chunk = [UInt8](repeating: 0, count: 4096)
        var line: [UInt8] = []
        var sawCarriageReturn = false
        /// Set while the rest of a refused line is read and dropped, so that no line can grow the buffer past the
        /// limit.
        var defect: Defect?

        while true {
            // A pipe read returns available bytes without waiting for a full chunk.
            let count = chunk.withUnsafeMutableBytes { Darwin.read(input.fileDescriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                return 74
            }
            if count == 0 { return line.isEmpty && !sawCarriageReturn && defect == nil ? 0 : 65 }

            for byte in chunk[..<count] {
                if byte == 0x0A {
                    let answer: Data?
                    if let refused = defect ?? (isMessage(line) ? nil : .malformed) {
                        guard let recover else { return 65 }
                        answer = defect == nil && isBlank(line) ? nil : recover(refused)
                    } else {
                        do { answer = try autoreleasepool { try reply(Data(line)) } } catch { return 65 }
                    }
                    if let answer {
                        guard isMessage(answer) else { return 65 }
                        guard write(answer + [0x0A], to: output.fileDescriptor) else { return 74 }
                    }
                    if finished() { return 0 }
                    line.removeAll(keepingCapacity: true)
                    sawCarriageReturn = false
                    defect = nil
                    continue
                }
                if defect != nil { continue }
                // A carriage return is only valid directly before LF.
                if byte == 0x0D, !sawCarriageReturn {
                    sawCarriageReturn = true
                } else if sawCarriageReturn || !isAllowed(byte) {
                    defect = .malformed
                } else if line.count >= limit {
                    defect = .tooLong
                } else {
                    line.append(byte)
                }
                if defect != nil {
                    guard recover != nil else { return 65 }
                    line.removeAll(keepingCapacity: true)
                }
            }
        }
    }

    /// JSON permits a raw DEL byte, so only C0 controls other than tab are refused.
    private static func isAllowed(_ byte: UInt8) -> Bool {
        byte >= 0x20 || byte == 0x09
    }

    private static func isBlank(_ bytes: some Collection<UInt8>) -> Bool {
        bytes.allSatisfy { $0 == 0x20 || $0 == 0x09 }
    }

    private static func isMessage(_ bytes: some Collection<UInt8>) -> Bool {
        !isBlank(bytes) && bytes.allSatisfy(isAllowed) && String(bytes: bytes, encoding: .utf8) != nil
    }

    private static func write(_ data: Data, to descriptor: Int32) -> Bool {
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return false }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(descriptor, base + offset, buffer.count - offset)
                if count > 0 {
                    offset += count
                } else if count == 0 || errno != EINTR {
                    return false
                }
            }
            return true
        }
    }
}
