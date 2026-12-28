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
                print("PASS · Krans, Kompass, selection and cancellation")
            } catch {
                print("Failed dial check · \(error)")
                exit(1)
            }
            return
        }
        #endif
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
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
        let choices = book.projects.map { DialItem(project: $0, apps: ["Microsoft Edge", "Microsoft Word", "ChatGPT"]) }
        let pointer = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        let dial = DialController { pointer }
        var results: [UUID] = []
        let show = { (held: Bool) in
            dial.show(choices, active: book.active, held: held, screen: screen) { results.append($0) }
        }
        show(false)
        guard dial.visible else { throw Failure.failed(#line) }
        dial.key(124)
        dial.key(124)
        let end = Date(timeIntervalSinceNow: 0.62)
        while Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.015)) }
        guard NSApp.windows.contains(where: {
            $0.isVisible && $0.contentView is NSHostingView<KompassView>
        }), results.isEmpty else { throw Failure.failed(#line) }
        dial.key(36)
        dial.key(36)
        show(false)
        dial.key(124)
        dial.key(53)
        show(true)
        dial.release()
        guard results == [choices[1].id], !dial.visible else { throw Failure.failed(#line) }
        var state = Krans(ids: choices.map(\.id), active: book.active, diameter: 392, opening: .zero)
        state.step(backwards: false, at: .zero)
        state.step(backwards: false, at: .zero)
        let view = HStack(spacing: 12) {
            KransView(items: choices, active: book.active, state: state, select: { _ in },
                      changePage: {}, cancel: {}).frame(width: 392, height: 392)
            KompassView(item: choices[1])
        }.padding(24)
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
