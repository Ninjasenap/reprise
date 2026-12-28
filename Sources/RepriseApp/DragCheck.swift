#if DEBUG
import AppKit
import RepriseCore
import RepriseMac

/// Opt-in live check of zone drags on its own fixture windows. It posts mouse and modifier input,
/// so it waits until the hardware is idle and stops as soon as somebody uses it.
/// It never requests a permission.
@MainActor
enum DragCheck {
    private enum Failure: Error { case permission, launch, reply, display, busy, covered(String), failed(Int) }

    // MARK: Fixture

    @MainActor private final class Stall { var seconds: TimeInterval = 0 }

    /// Two plain windows, controlled by the parent through standard input.
    static func host() throws {
        guard getppid() > 1, CommandLine.arguments.dropFirst(2).first == String(getppid()) else { throw Failure.launch }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let windows = (0..<2).map { _ in
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 300),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.tabbingMode = .disallowed
            window.title = "Reprise · Dragtest"
            let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 520, height: 200))
            text.string = String(repeating: "Syntetisk text ", count: 60)
            window.contentView?.addSubview(text)
            return window
        }
        let state = Stall()
        let run: @MainActor @Sendable (String) -> Void = { line in
            let words = line.split(separator: " ").compactMap { Double($0) }
            switch (line.first, words.count) {
            case ("p", 3):
                windows[Int(words[0])].setFrame(CGRect(x: words[1], y: words[2], width: 520, height: 332), display: true)
                windows[Int(words[0])].orderFrontRegardless()
            case ("a", 1):
                app.activate(ignoringOtherApps: true)
                windows[Int(words[0])].makeKeyAndOrderFront(nil)
            case ("s", 1): state.seconds = words[0]
            default: break
            }
            let reply = windows.map { "\($0.windowNumber) \($0.frame.minX) \($0.frame.minY) \($0.frame.width) \($0.frame.height)" }
            FileHandle.standardOutput.write(Data((reply.joined(separator: " ") + "\n").utf8))
        }
        let busy = Timer(timeInterval: 0.02, repeats: true) { _ in
            MainActor.assumeIsolated { if state.seconds > 0 { Thread.sleep(forTimeInterval: state.seconds) } }
        }
        RunLoop.main.add(busy, forMode: .common)
        Thread.detachNewThread {
            while let line = readLine() { DispatchQueue.main.async { MainActor.assumeIsolated { run(line) } } }
            exit(0) // The parent is gone.
        }
        app.run()
    }

    @MainActor private final class Child {
        let process = Process()
        private let input = Pipe(), output = Pipe()
        private(set) var numbers: [CGWindowID] = []
        private(set) var frames: [CGRect] = []

        init(_ executable: URL) throws {
            process.executableURL = executable
            process.arguments = ["--fixture-drag", String(getpid())]
            process.standardInput = input
            process.standardOutput = output
            do { try process.run() } catch { throw Failure.launch }
            try send("?")
        }

        func send(_ line: String) throws {
            input.fileHandleForWriting.write(Data((line + "\n").utf8))
            var reply = Data()
            while let byte = try output.fileHandleForReading.read(upToCount: 1), !byte.isEmpty, byte[0] != 10 { reply += byte }
            let values = String(decoding: reply, as: UTF8.self).split(separator: " ").compactMap { Double($0) }
            guard values.count == 10 else { throw Failure.reply }
            numbers = [0, 5].map { CGWindowID(values[$0]) }
            frames = [0, 5].map { CGRect(x: values[$0 + 1], y: values[$0 + 2], width: values[$0 + 3], height: values[$0 + 4]) }
        }

        func stop() {
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }
    }

    // MARK: Input

    private struct Scenario: Sendable {
        enum Grab: Sendable { case title, text, edge }
        enum Behind: Sendable { case front, window, app }
        var name: String
        var path: @Sendable (Double) -> CGVector
        var duration = 1.0
        /// How long the window is held still before release.
        var hold = 0.45
        var shift = 0.05
        var behind = Behind.front
        var stall = 0.0
        var grab = Grab.title
        var origin: CGPoint?
        /// Let go of Shift and press it again while still holding the window.
        var toggles = false
        var drops = false
        /// A complete click this long after the release, before the drop can be confirmed.
        var click: (delay: Double, other: Bool)?
        /// Another app comes to the front while the window is still held.
        var switches = false
        var losesRelease = false
        /// The middle button is down before the drag and released last.
        var extraButton = false
        /// The drop must be refused, even with Shift down at release.
        var refused: Bool { click != nil || switches || losesRelease }
    }

    private struct Observation: Sendable {
        var visible: [(time: Double, shift: Bool, shown: Bool)] = []
        var interrupted = false
    }

    /// Runs outside the main thread, so a slow app cannot slow the mouse down.
    private nonisolated static func perform(_ scenario: Scenario, press: CGPoint, other: CGPoint, own: pid_t) -> Observation {
        let source = CGEventSource(stateID: .combinedSessionState)
        var shift = false
        var last = press
        func key(_ down: Bool) {
            guard down != shift, let event = CGEvent(keyboardEventSource: source, virtualKey: 56, keyDown: down) else { return }
            event.flags = down ? .maskShift : []
            event.post(tap: .cgSessionEventTap)
            shift = down
        }
        func mouse(_ type: CGEventType, _ point: CGPoint) {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point,
                                      mouseButton: .left) else { return }
            event.flags = shift ? .maskShift : []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cgSessionEventTap)
            last = point
        }
        let clock = { ProcessInfo.processInfo.systemUptime }
        let start = clock(), release = scenario.duration + scenario.hold
        var result = Observation()
        func extra(_ type: CGEventType) {
            guard scenario.extraButton else { return }
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: last, mouseButton: .center)?
                .post(tap: .cgSessionEventTap)
            usleep(30_000)
        }
        extra(.otherMouseDown)
        mouse(.leftMouseDown, press)
        while clock() - start < release {
            let time = clock() - start
            let paused = scenario.toggles && (scenario.duration * 0.6..<scenario.duration * 0.8).contains(time)
            key(time >= scenario.shift && !paused)
            if time <= scenario.duration + 0.02 {
                let move = scenario.path(min(max(time - 0.03, 0), scenario.duration))
                mouse(.leftMouseDragged, CGPoint(x: press.x + move.dx, y: press.y + move.dy))
            }
            result.visible.append((clock() - start, shift, zonesVisible(own)))
            if idle() < clock() - start { result.interrupted = true; break }
            usleep(7000)
        }
        // A drop needs Shift at mouse-up. Every other case lets go first and leaves the window alone.
        if !scenario.drops || result.interrupted { key(false); usleep(40_000) }
        mouse(.leftMouseUp, last)
        if let click = scenario.click, !result.interrupted {
            usleep(UInt32(click.delay * 1_000_000))
            let point = click.other ? other : last
            mouse(.leftMouseDown, point)
            usleep(15_000)
            mouse(.leftMouseUp, point)
        }
        usleep(40_000)
        extra(.otherMouseUp)
        key(false)
        return result
    }

    private nonisolated static func idle() -> Double {
        [CGEventType.mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .scrollWheel, .keyDown, .flagsChanged]
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0
    }

    private nonisolated static func rows() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    private nonisolated static func zonesVisible(_ own: pid_t) -> Bool {
        rows().contains { $0[kCGWindowOwnerPID as String] as? pid_t == own && $0[kCGWindowLayer as String] as? Int == 3 }
    }

    private static func topmost(_ point: CGPoint) -> CGWindowID? {
        rows().first {
            guard $0[kCGWindowLayer as String] as? Int == 0, $0[kCGWindowAlpha as String] as? Double ?? 0 > 0,
                  let bounds = $0[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            return frame.contains(point)
        }?[kCGWindowNumber as String] as? CGWindowID
    }

    // MARK: Check

    private static func pump(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end, !done() {
            if let event = NSApp.nextEvent(matching: .any, until: min(end, Date(timeIntervalSinceNow: 0.01)),
                                           inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        }
    }

    private static func scenarios(_ screens: [NSScreen]) -> [Scenario] {
        let line: @Sendable (Double, Double) -> (@Sendable (Double) -> CGVector) = { x, y in
            { @Sendable time in CGVector(dx: x * time, dy: y * time) }
        }
        let arc: @Sendable (Double) -> CGVector = { CGVector(dx: 300 * sin($0 * 4), dy: 160 * (1 - cos($0 * 4))) }
        var all: [Scenario] = [
            .init(name: "straight", path: line(500, 80)),
            .init(name: "slow, Shift after 500 ms", path: line(200, 30), duration: 1.4, shift: 0.5),
            .init(name: "Shift after 2 s", path: line(150, 20), duration: 2.6, shift: 2),
            .init(name: "fast", path: line(2400, 200), duration: 0.25),
            .init(name: "curve", path: arc, duration: 1.3),
            .init(name: "curve, Shift after 500 ms", path: arc, duration: 1.3, shift: 0.5),
            .init(name: "background app", path: line(500, 80), behind: .app),
            .init(name: "background window, same app", path: line(500, 80), shift: 0.5, behind: .window),
            .init(name: "slow app, 200 ms", path: arc, duration: 1.3, shift: 0.5, stall: 0.2),
            .init(name: "Shift released and pressed again", path: line(300, 50), duration: 1.4, toggles: true),
            .init(name: "text selection", path: line(200, 60), grab: .text),
            .init(name: "edge resize", path: line(150, 0), grab: .edge),
            .init(name: "drop and undo", path: line(400, 60), drops: true),
            .init(name: "drop within 300 ms", path: line(1600, 200), duration: 0.25, hold: 0.03, drops: true),
            .init(name: "drop, background window", path: line(400, 60), duration: 0.6, behind: .window, drops: true),
            .init(name: "drop, slow app", path: line(400, 60), stall: 0.1, drops: true),
            .init(name: "drop, middle button down", path: line(400, 60), drops: true, extraButton: true),
            .init(name: "refused, new click right after release", path: line(400, 60), drops: true, click: (0.01, false)),
            .init(name: "refused, new click while a slow app answers", path: line(400, 60), stall: 0.2, drops: true,
                  click: (0.09, false)),
            .init(name: "refused, click in another app while a slow app answers", path: line(400, 60), stall: 0.2,
                  drops: true, click: (0.09, true)),
            .init(name: "refused, app switch during the drag", path: line(300, 50), drops: true, switches: true),
            .init(name: "refused, lost mouse-up", path: line(400, 60), drops: true, losesRelease: true)
        ]
        if let other = screens.dropFirst().first, let top = screens.first?.frame.maxY {
            let area = other.visibleFrame
            all.append(.init(name: "second display", path: line(200, 60), shift: 0.5,
                             origin: CGPoint(x: area.minX + 80, y: top - area.maxY + 60)))
            if area.minX >= screens[0].frame.maxX - 1 {
                all.append(.init(name: "across displays", path: line(1000, 60), duration: 1.2,
                                 origin: CGPoint(x: area.minX - 700, y: top - area.maxY + 80)))
            }
        }
        return all
    }

    static func run() throws {
        guard ManagedWindow.trusted, CGPreflightPostEventAccess() else { throw Failure.permission }
        guard let executable = Bundle.main.executableURL else { throw Failure.launch }
        let screens = NSScreen.screens
        guard let main = screens.first, main.visibleFrame.width >= 1400, main.visibleFrame.height >= 800 else {
            throw Failure.display
        }
        let children = [try Child(executable), try Child(executable)]
        defer { children.forEach { $0.stop() } }
        let history = PlacementHistory<ManagedWindow>()
        var drops: [(window: ManagedWindow, placement: ZoneDrag.Placement)] = []
        let drag = ShiftDrag(layout: { _ in .preset(.halves) }, allowed: { _ in true },
                             drop: { drops.append(($0, $1)) })
        drag.focusedWindow = { app in
            guard let child = children.first(where: { $0.process.processIdentifier == app.processIdentifier })
            else { throw Failure.covered("another app") }
            return try ManagedWindow.focused(in: app, fixture: child.process)
        }
        // Reprise always shows a menu bar item. Without one, the first window of this process takes 0.1 s longer.
        let item = NSStatusBar.system.statusItem(withLength: 20)
        item.button?.title = "·"
        defer { NSStatusBar.system.removeStatusItem(item) }
        drag.start()
        defer { drag.stop() }
        let home = CGEvent(source: nil)?.location
        defer { if let home { CGWarpMouseCursorPosition(home) } }
        let only = CommandLine.arguments.dropFirst(2).first.flatMap { Int($0) }
        var failures = 0
        for (index, scenario) in scenarios(screens).enumerated() where only == nil || only == index {
            var problem: String? = "input was in use"
            for _ in 0..<4 {
                let deadline = Date(timeIntervalSinceNow: 60)
                pump(60) { idle() >= 4 }
                guard Date() < deadline else { throw Failure.busy }
                drops = []
                drag.losesNextRelease = scenario.losesRelease
                problem = try play(scenario, main: main, children: children, drops: { drops }, history: history)
                if problem != "interrupted" { break }
            }
            if let problem { failures += 1; print("FAIL · \(scenario.name) · \(problem)") }
        }
        guard failures == 0 else { throw Failure.failed(failures) }
        print("PASS · Zone drags on fixture windows, one placement and one undo")
    }

    private static func play(_ scenario: Scenario, main: NSScreen, children: [Child],
                             drops: () -> [(window: ManagedWindow, placement: ZoneDrag.Placement)],
                             history: PlacementHistory<ManagedWindow>) throws -> String? {
        let top = main.frame.maxY
        // Quartz coordinates, like the posted input.
        let area = main.visibleFrame
        let origin = scenario.origin ?? CGPoint(x: area.midX - 500, y: top - area.maxY + 120)
        let child = children[0], other = children[1]
        try other.send("p 0 \(area.minX + 20) \(area.minY + 20)")
        try child.send("p 1 \(area.maxX - 560) \(area.minY + 20)")
        try child.send("p 0 \(origin.x) \(top - origin.y - 332)")
        switch scenario.behind {
        case .front: try child.send("a 0")
        case .window: try child.send("a 1")
        case .app: try child.send("a 0"); pump(0.2); try other.send("a 0")
        }
        pump(0.4)
        try child.send("s \(scenario.stall)")
        let press: CGPoint
        switch scenario.grab {
        case .title: press = CGPoint(x: origin.x + 260, y: origin.y + 10)
        case .text: press = CGPoint(x: origin.x + 60, y: origin.y + 180)
        case .edge: press = CGPoint(x: origin.x + 518, y: origin.y + 200)
        }
        CGWarpMouseCursorPosition(press)
        pump(0.1)
        guard topmost(press) == child.numbers[0] else { throw Failure.covered(scenario.name) }
        let before = child.frames[0]

        let own = getpid()
        let began = ProcessInfo.processInfo.systemUptime
        let box = Box()
        let aside = CGPoint(x: other.frames[0].midX, y: top - other.frames[0].minY - 60)
        guard scenario.click?.other != true || topmost(aside) == other.numbers[0] else { throw Failure.covered(scenario.name) }
        Thread.detachNewThread { box.value = perform(scenario, press: press, other: aside, own: own) }
        if scenario.switches {
            pump(0.6) { box.value != nil }
            try other.send("a 0")
        }
        pump(20) { box.value != nil }
        guard let seen = box.value else { return "no result" }
        // Keep a slow app slow until the drop, so confirmation meets the same delay.
        pump(1.8) { scenario.drops ? !drops().isEmpty : true }
        try child.send("s 0")
        // Leave time for a wrong or second placement.
        pump(0.5)
        // The system reports hardware input up to half a second late. A real mouse event also clears the
        // posted Shift, which looks like a flicker, so look again before judging the result.
        if seen.interrupted || idle() < ProcessInfo.processInfo.systemUptime - began { return "interrupted" }

        let expected = scenario.grab == .title
        let wrong = seen.visible.filter { !$0.shift && $0.shown }.count
        let shown = seen.visible.first { $0.shown }?.time
        let blinks = zip(seen.visible, seen.visible.dropFirst()).filter { $0.shown && !$1.shown && $1.shift }.count
        let delay = shown.map { String(format: "%.0f ms", ($0 - scenario.shift) * 1000) } ?? "never"
        print("\(scenario.name) · visible after Shift \(delay) · blinks \(blinks)")
        guard expected else { return shown == nil ? (drops().isEmpty ? nil : "placed") : "zones without a window drag" }
        guard let shown else { return "zones never appeared" }
        // One display update may pass between Shift and the next look at the window list.
        if scenario.switches {
            guard blinks == 1, seen.visible.last?.shown == false else { return "zones stayed after the app switch" }
        } else if blinks > 0 { return "zones flickered" }
        if wrong > 4 { return "zones visible without Shift" }
        if shown - scenario.shift > (scenario.stall > 0 ? 1.2 : 0.2) { return "zones were late" }
        if scenario.refused { return drops().isEmpty ? (zonesVisible(own) ? "zones stayed" : nil) : "placed anyway" }
        guard scenario.drops else { return drops().isEmpty ? nil : "placed without Shift at release" }

        guard drops().count == 1, let drop = drops().first else { return "expected one placement, got \(drops().count)" }
        guard drop.placement.undoFrame == before else { return "undo frame differs from the press" }
        let reachable: (CGRect) -> Bool = { _ in true }
        try history.apply([(drop.window, drop.placement.destination)], dragStart: drop.placement.undoFrame,
                          allowed: { _ in true }, reachable: reachable, canWrite: { true })
        guard try drop.window.frame() == drop.placement.destination else { return "not placed in the zone" }
        try history.undo(allowed: { _ in true }, reachable: reachable, canWrite: { true })
        return try drop.window.frame() == before && !history.canUndo ? nil : "undo did not restore the window"
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Observation?
        var value: Observation? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }
}
#endif
