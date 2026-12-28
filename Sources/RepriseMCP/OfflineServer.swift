import Darwin
import Foundation

/// A child of a local MCP client. No desktop framework or catalogue access.
/// Only an explicit `--context` adds the paired exchange with the local app.
@main
struct OfflineServer {
    /// Returns nil for unsupported arguments. Excludes the executable path.
    static func wantsContext(_ arguments: [String]) -> Bool? {
        if arguments.isEmpty { return false }
        return arguments == ["--context"] ? true : nil
    }

    static func main() {
        guard let isPaired = Self.wantsContext(Array(CommandLine.arguments.dropFirst())),
              isatty(STDIN_FILENO) == 0 else { exit(64) }
        signal(SIGPIPE, SIG_IGN)
        let context = isPaired ? ContextTools() : nil
        var session = OfflineSession(context: context)
        let status = MessageLines.run(
            input: .standardInput, output: .standardOutput, finished: { session.isExhausted }
        ) { data in
            try session.reply(data)
        }
        // `exit` skips deinitializers, so revoke the pairing explicitly.
        context?.close()
        if status != 0 {
            let reason = status == 65 ? "Invalid message framing" : "Standard IO failed"
            try? FileHandle.standardError.write(contentsOf: Data((reason + "\n").utf8))
        }
        exit(status)
    }
}
