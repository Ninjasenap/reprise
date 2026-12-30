import Darwin
import Foundation

/// A child of a local MCP client. No desktop framework or catalogue access.
/// Only an explicit `--context` adds the paired exchange with the local app, and only an explicit `--control`
/// lets the client ask the running app to act.
@main
struct OfflineServer {
    enum Mode: Equatable { case offline, context, control }

    /// Returns nil for unsupported arguments. Excludes the executable path.
    static func mode(_ arguments: [String]) -> Mode? {
        switch arguments {
        case []: .offline
        case ["--context"]: .context
        case ["--control"]: .control
        default: nil
        }
    }

    static func main() {
        guard let mode = Self.mode(Array(CommandLine.arguments.dropFirst())),
              isatty(STDIN_FILENO) == 0 else { exit(64) }
        signal(SIGPIPE, SIG_IGN)
        let context = mode == .context ? ContextTools() : nil
        var session = OfflineSession(context: context, control: mode == .control ? ControlTools() : nil)
        let status = run(&session, input: .standardInput, output: .standardOutput)
        // `exit` skips deinitializers, so revoke the pairing explicitly.
        context?.close()
        if status != 0 {
            let reason = status == 65 ? "Invalid message framing" : "Standard IO failed"
            try? FileHandle.standardError.write(contentsOf: Data((reason + "\n").utf8))
        }
        exit(status)
    }

    /// One session over one pair of streams, until the input ends. Returns the exit status.
    static func run(_ session: inout OfflineSession, input: FileHandle, output: FileHandle) -> Int32 {
        MessageLines.run(
            input: input, output: output, finished: { session.isExhausted }, recover: session.recovery
        ) { data in
            try session.reply(data)
        }
    }
}
