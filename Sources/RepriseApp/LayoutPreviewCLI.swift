import Darwin
import Foundation
import RepriseCore

/// A one-shot, read-only exchange. Do not initialize AppKit, read a catalogue or echo rejected input.
enum LayoutPreviewCLI {
    static func run(input: FileHandle, output: FileHandle) -> Int32 {
        do {
            guard isatty(input.fileDescriptor) != 1,
                  let request = try readRequest(input),
                  let preview = LayoutPreview(request) else {
                try output.write(contentsOf: Data((#"{"version":1,"status":"invalid"}"# + "\n").utf8))
                return 65
            }
            try output.write(contentsOf: preview.encoded() + Data([10]))
            return 0
        } catch { return 74 }
    }

    /// Require EOF, and stop after the first byte beyond the limit even if the writer stays open.
    private static func readRequest(_ input: FileHandle) throws -> LayoutPreviewRequest? {
        var data = Data()
        let limit = LayoutPreviewRequest.maxBytes
        while data.count <= limit {
            guard let part = try input.read(upToCount: limit + 1 - data.count), !part.isEmpty else {
                return LayoutPreviewRequest(data)
            }
            data.append(part)
        }
        return nil
    }
}
