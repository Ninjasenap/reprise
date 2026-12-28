import Darwin
import Foundation

/// A child of a local MCP client. No desktop framework or catalogue access.
@main
struct OfflineServer {
    static func main() {
        guard CommandLine.arguments.count == 1, isatty(STDIN_FILENO) == 0 else { exit(64) }
        signal(SIGPIPE, SIG_IGN)
        var session = OfflineSession()
        let status = MessageLines.run(
            input: .standardInput, output: .standardOutput, finished: { session.isExhausted }
        ) { data in
            try session.reply(data)
        }
        if status != 0 {
            let reason = status == 65 ? "Invalid message framing" : "Standard IO failed"
            try? FileHandle.standardError.write(contentsOf: Data((reason + "\n").utf8))
        }
        exit(status)
    }
}
