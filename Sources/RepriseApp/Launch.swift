import AppKit
import RepriseCore
import RepriseMac
import SwiftUI

@main
struct Launch {
    @MainActor static func main() {
        // Never start AppKit or read a catalogue for an offline command, even when malformed.
        let flags = CommandLine.arguments.dropFirst()
        if flags.contains(where: { $0.hasPrefix("--preview-layout") || $0.hasPrefix("--configuration-schema") }) {
            guard flags.count == 1 else { exit(64) }
            if flags.first == "--preview-layout" {
                signal(SIGPIPE, SIG_IGN)
                exit(LayoutPreviewCLI.run(input: .standardInput, output: .standardOutput))
            }
            guard flags.first == "--configuration-schema" else { exit(64) }
            do {
                let schema = try ConfigurationSchema.encoded()
                try FileHandle.standardOutput.write(contentsOf: schema + Data([10]))
            } catch { exit(1) }
            return
        }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        #if DEBUG
        let args = CommandLine.arguments
        // The fast diagnostic is accepted only as the sole argument.
        if args.dropFirst().contains("--check-fast-switch"), args.count != 2 { exit(64) }
        if let mode = args.dropFirst().first,
           ["--check-windows", "--fixture-window", "--check-switch", "--check-fast-switch"].contains(mode) {
            application.finishLaunching()
            do {
                if mode == "--fixture-window" { try WindowCheck.host() }
                else if mode == "--check-switch" { try WindowCheck.switchProjects() }
                else if mode == "--check-fast-switch" { try WindowCheck.switchProjects(fast: true) }
                else { try WindowCheck.run() }
            } catch {
                print("Window check unavailable · \(error)")
                exit(1)
            }
            return
        }
        if let mode = args.dropFirst().first, ["--check-drag", "--fixture-drag"].contains(mode) {
            application.finishLaunching()
            do { try mode == "--check-drag" ? DragCheck.run() : DragCheck.host() } catch {
                print("Drag check unavailable · \(error)")
                exit(1)
            }
            return
        }
        if args.dropFirst().first == "--check-shortcuts" {
            application.finishLaunching()
            let hotkeys = HotKeys()
            let failed = hotkeys.install { _, _ in }
            hotkeys.uninstall()
            print("Global shortcuts registered and released · \(HotKeys.count - failed.count)/\(HotKeys.count)")
            if !failed.isEmpty { print("Unavailable shortcut IDs · \(failed)"); exit(1) }
            return
        }
        if args.dropFirst().first == "--check-access" {
            print(ManagedWindow.trusted ? "Accessibility available" : "Accessibility not granted")
            return
        }
        if args.dropFirst().first == "--check-dial" {
            application.finishLaunching()
            do {
                try DialCheck.run()
                print("PASS · Krans, fan, selection and cancellation")
            } catch {
                print("Failed dial check · \(error)")
                exit(1)
            }
            return
        }
        #endif
        // Before anything of the last run is read, and before a second copy can touch a window or the list.
        if case .yield(let first) = SingleInstance.verdict() {
            SingleInstance.giveWay(to: first, quiet: flags.contains("--quiet"))
        }
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

/// How this copy was started, as far as it decides what the copy shows by itself.
enum StartKind {
    /// macOS notes in the event that opens an app that it opens it as a login item: `keyAELaunchedAsLogInItem`
    /// in `AERegistry.h`. The event is at hand only while `applicationDidFinishLaunching` runs, so it is read
    /// there, once.
    static func loginItem(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// Nobody has asked to see Reprise at a login, or at a start with `--quiet`. Nothing then opens by itself.
    static func quiet(arguments: [String], event: NSAppleEventDescriptor?) -> Bool {
        arguments.dropFirst().contains("--quiet") || loginItem(event)
    }
}

/// A started copy of Reprise that works with the user's windows and the saved list.
struct RunningCopy: Equatable {
    let pid: pid_t
    /// When the kernel started the process, in microseconds.
    let started: Int64
}

/// Only one copy may work at a time. Two would each hide windows, take each other's quit note and save over each
/// other's list.
enum SingleInstance {
    enum Verdict: Equatable { case run, yield(to: pid_t) }

    /// Posted by a copy that gives way, unless it was started quietly. The copy that runs answers as when it is
    /// opened a second time.
    static let handover = Notification.Name("Reprise.second-start")

    /// The copy that started first keeps running, and a tie goes to the lower process number. Both copies reach
    /// the same answer whichever of them looks first, and a copy that starts later never stops one that works.
    static func decide(me: RunningCopy, others: [RunningCopy]) -> Verdict {
        func earlier(_ a: RunningCopy, _ b: RunningCopy) -> Bool { (a.started, a.pid) < (b.started, b.pid) }
        guard let first = others.min(by: earlier), earlier(first, me) else { return .run }
        return .yield(to: first.pid)
    }

    /// Whether a copy started with these arguments works with the windows and the list. The offline commands
    /// never open them, and the diagnostic modes of a development build use windows of their own.
    static func session(arguments: [String]) -> Bool {
        !arguments.contains { flag in
            ["--preview-layout", "--configuration-schema", "--check-", "--fixture-"].contains { flag.hasPrefix($0) }
        }
    }

    /// The other copies among the user's processes. A copy that does not show its arguments counts, since it may
    /// be at work. One whose start time cannot be read has ended.
    static func copies(besides me: pid_t, named name: String, among processes: [pid_t],
                       executable: (pid_t) -> String?, arguments: (pid_t) -> [String]?,
                       started: (pid_t) -> Int64?) -> [RunningCopy] {
        processes.compactMap { pid in
            guard pid != me, let path = executable(pid),
                  URL(fileURLWithPath: path).lastPathComponent == name,
                  arguments(pid).map({ session(arguments: Array($0.dropFirst())) }) ?? true,
                  let time = started(pid) else { return nil }
            return RunningCopy(pid: pid, started: time)
        }
    }

    /// Asks the kernel, which knows every process from the moment it starts. A copy that cannot read its own
    /// facts runs, as it did before there was a guard.
    static func verdict() -> Verdict {
        let pid = getpid()
        guard let started = ProcessFacts.started(pid), let path = ProcessFacts.executable(pid) else { return .run }
        let others = copies(besides: pid, named: URL(fileURLWithPath: path).lastPathComponent,
                            among: ProcessFacts.own(), executable: ProcessFacts.executable,
                            arguments: ProcessFacts.arguments, started: ProcessFacts.started)
        return decide(me: RunningCopy(pid: pid, started: started), others: others)
    }

    /// Leaves without having read or written anything. The copy that runs shows its dial, as it does when it is
    /// opened a second time, unless this start was meant to be quiet.
    static func giveWay(to first: pid_t, quiet: Bool) -> Never {
        FileHandle.standardError.write(Data("Reprise is already running as process \(first). This copy exits.\n".utf8))
        if !quiet {
            DistributedNotificationCenter.default().postNotificationName(handover, object: nil, userInfo: nil,
                                                                         deliverImmediately: true)
        }
        exit(0)
    }
}

/// What the kernel says about the processes of this user. A start time tells a process from a later one that
/// was given the same number.
enum ProcessFacts {
    /// When the process started, in microseconds since 1970. Nothing for a process that is gone.
    static func started(_ pid: pid_t) -> Int64? {
        guard pid > 0 else { return nil }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let time = info.kp_proc.p_starttime
        return Int64(time.tv_sec) * 1_000_000 + Int64(time.tv_usec)
    }

    static func executable(_ pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &buffer, UInt32(buffer.count)))
        guard length > 0, length <= buffer.count else { return nil }
        return String(decoding: buffer[..<length], as: UTF8.self)
    }

    /// The arguments the process was started with, the program itself first.
    static func arguments(_ pid: pid_t) -> [String]? {
        guard pid > 0 else { return nil }
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let count = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var index = MemoryLayout<Int32>.size
        // The path of the program and its padding come before the arguments.
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var result: [String] = []
        while result.count < count, index < size {
            let begin = index
            while index < size, buffer[index] != 0 { index += 1 }
            result.append(String(decoding: buffer[begin..<index], as: UTF8.self))
            index += 1
        }
        return result.count == count ? result : nil
    }

    /// Every process of this user.
    static func own() -> [pid_t] {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]
        var size = 0
        guard sysctl(&name, 4, nil, &size, nil, 0) == 0 else { return [] }
        // Room for processes that start between the two calls.
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
        size = list.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&name, 4, &list, &size, nil, 0) == 0 else { return [] }
        return list.prefix(size / MemoryLayout<kinfo_proc>.stride).map(\.kp_proc.p_pid)
    }
}

#if DEBUG
/// Synthetic windows only. No global shortcuts, AX calls, projects on disk or network.
@MainActor
private enum DialCheck {
    enum Failure: Error { case failed(Int) }

    static func run() throws {
        guard let screen = NSScreen.main else { throw Failure.failed(#line) }
        let book = try ProjectBook(names: ["Atlas", "Studio", "Analys", "Skriva", "Kod", "Arkiv"])
        let choices = book.projects.map { project in
            DialItem(project: project, windows: DialWindow.arranged([
                DialWindow(app: "Text", bundleID: "com.apple.TextEdit", zone: 2),
                DialWindow(app: "Kalkylator", bundleID: "com.apple.calculator", zone: 1),
                DialWindow(app: "Kartor", bundleID: "com.apple.Maps")
            ]))
        }
        let pointer = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        let dial = DialController { pointer }
        var results: [UUID] = [], windows: [UUID] = []
        let show = { (held: Bool) in
            dial.show(choices, active: book.active, held: held, screen: screen,
                      onWindow: { id, _ in windows.append(id) }, onSelect: { results.append($0) })
        }
        show(false)
        guard dial.visible else { throw Failure.failed(#line) }
        dial.key(124)
        dial.key(124)
        // The fan belongs to the same update as the highlight.
        guard let host = NSApp.windows.compactMap({ $0.contentView as? NSHostingView<DialView> }).first,
              host.window?.isVisible == true, host.rootView.ring.state.open == 1, results.isEmpty else {
            throw Failure.failed(#line)
        }
        dial.key(36)
        dial.key(36)
        show(false)
        dial.key(124)
        dial.key(53)
        show(true)
        dial.release()
        show(false)
        dial.key(124)
        dial.key(126)
        dial.key(36)
        guard results == [choices[1].id], windows == [choices[0].id], !dial.visible else { throw Failure.failed(#line) }
        let counts = choices.map(\.windows.count)
        var state = Krans(ids: choices.map(\.id), active: book.active, diameter: 392, opening: .zero, windows: counts)
        state.step(backwards: false)
        state.step(backwards: false)
        let ring = KransView(items: choices, active: book.active, state: state, select: { _ in }, changePage: {},
                             cancel: {})
        let view = DialView(ring: ring, frame: CGRect(x: 120, y: 120, width: 392, height: 392)) { _, _ in }
            .frame(width: 632, height: 632)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let cg = renderer.cgImage, cg.width > 1000, cg.height > 700,
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            throw Failure.failed(#line)
        }
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("Reprise-\(UUID().uuidString).png")
        try png.write(to: path, options: .withoutOverwriting)
        print("Preview · \(path.path)")
    }
}
#endif
