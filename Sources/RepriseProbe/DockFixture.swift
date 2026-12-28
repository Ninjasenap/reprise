import AppKit
import ApplicationServices
import RepriseCore
import RepriseMac

/// A same-process AX check. Only this fixture's key windows can supply handles.
@MainActor
enum DockFixture {
    @MainActor
    private final class Item {
        let project = UUID()
        let window: NSWindow
        let number: Int
        let frame: CGRect
        let element: AXUIElement
        let dock: WindowDock
        let editor: NSTextView
        var draft: String

        init(_ window: NSWindow, element: AXUIElement, draft: String) {
            self.window = window
            number = window.windowNumber
            frame = window.frame
            self.element = element
            dock = WindowDock(element: element, pid: getpid())
            self.draft = draft
            editor = NSTextView(frame: CGRect(origin: .zero, size: window.contentLayoutRect.size))
            editor.string = draft
            window.contentView = editor
            window.isDocumentEdited = true
        }

        func verifyOwner() throws {
            var owner: pid_t = 0
            try require(AXUIElementGetPid(element, &owner) == .success && owner == getpid()
                        && window.windowNumber == number, "Lost fixture identity")
        }

        func minimized() throws -> Bool {
            try verifyOwner()
            guard let raw = attribute(element, kAXMinimizedAttribute),
                  CFGetTypeID(raw) == CFBooleanGetTypeID(), let value = raw as? Bool else {
                throw ProbeError("Missing fixture AX state")
            }
            return value
        }
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func pause() {
        if let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.02),
                                       inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        NSApp.updateWindows()
    }

    private static func focus(_ window: NSWindow, in app: AXUIElement) throws -> AXUIElement {
        window.makeKeyAndOrderFront(nil)
        let deadline = ContinuousClock.now + .seconds(3)
        repeat {
            pause()
            guard NSApp.keyWindow === window, let raw = attribute(app, kAXFocusedWindowAttribute),
                  CFGetTypeID(raw) == AXUIElementGetTypeID() else { continue }
            let element = raw as! AXUIElement
            var owner: pid_t = 0
            try require(AXUIElementGetPid(element, &owner) == .success && owner == getpid(), "Unexpected AX owner")
            guard attribute(element, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole else { continue }
            return element
        } while ContinuousClock.now < deadline
        throw ProbeError("No focused standard fixture window")
    }

    static func run() throws {
        // A stalled AppKit call must not leave the disposable fixture running.
        // The probe owns this process and never attaches to a different one.
        let watchdog = DispatchWorkItem {
            try? FileHandle.standardError.write(contentsOf: Data("Dock fixture timed out\n".utf8))
            _exit(124)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(45), execute: watchdog)
        defer { watchdog.cancel() }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        guard let visible = NSScreen.main?.visibleFrame else { throw ProbeError("No desktop session") }
        let band = CGRect(x: floor(visible.midX - 300), y: floor(visible.midY - 80), width: 600, height: 160)
        try require(visible.contains(band), "Display too small for fixture")
        let windows = [0, 1].map { index in
            let frame = CGRect(x: band.minX + CGFloat(320 * index), y: band.minY, width: 280, height: 160)
            let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.tabbingMode = .disallowed
            window.isReleasedWhenClosed = false
            window.title = "Reprise · Test"
            window.setFrame(frame, display: true)
            return window
        }
        defer { windows.forEach { $0.close() } }
        let application = AXUIElementCreateApplication(getpid())
        app.activate()
        let group = WindowGroup<Item>()
        let items = try windows.enumerated().map { index, window in
            let element = try focus(window, in: application)
            let item = Item(window, element: element, draft: "Utkast \(index)")
            group.bind(item, to: item.project)
            return item
        }
        try require(!CFEqual(items[0].element, items[1].element) && items[0].number != items[1].number
                    && items[0].frame != items[1].frame, "Expected distinct fixture handles")

        var changes = 0
        var subroles = Set<String>()
        func observe(_ item: Item) {
            guard item.window.isMiniaturized else { return }
            if let role = attribute(item.element, kAXSubroleAttribute) as? String { subroles.insert(role) }
        }
        func write(_ item: Item, _ value: Bool) throws {
            try require(item.window.isMiniaturized != value, "Redundant fixture change")
            defer { observe(item) }
            try item.dock.setMinimized(value, verifyOwner: item.verifyOwner, pause: pause)
            let deadline = ContinuousClock.now + .seconds(3)
            while item.window.isMiniaturized != value && ContinuousClock.now < deadline { pause() }
            try require(item.window.isMiniaturized == value, "AppKit state mismatch")
            changes += 1
        }
        func check(_ active: Int?) throws {
            try require(group.all.count == 2, "Fixture membership changed")
            for (index, item) in items.enumerated() {
                let hidden = active != nil && active != index
                try require(group.owner(of: item) == item.project && group.windows(in: item.project).first === item
                            && item.number > 0 && item.window.frame == item.frame, "Fixture ownership or geometry changed")
                try require(item.window.contentView === item.editor && item.editor.string == item.draft
                            && item.window.isDocumentEdited && item.window.title == "Reprise · Test", "Fixture draft changed")
                try require(try item.minimized() == hidden && item.window.isMiniaturized == hidden,
                            "Unexpected fixture visibility")
            }
        }
        let read: (Item) throws -> Bool = { try $0.minimized() }
        var cycles = 0
        defer { print("Dock · cycles=\(cycles) changes=\(changes) minimized=\(subroles.sorted().joined(separator: ","))") }
        try check(nil)
        var active: Int?
        for index in [0] + Array(repeating: [1, 0], count: 5).joined() {
            let item = items[index]
            let expected = changes + (active == nil ? 1 : 2)
            try group.transition(to: item.project, read: read, write: write) { active = index }
            try require(active == index && changes == expected, "Unexpected fixture transition")
            try check(index)
            item.draft += " +"
            item.editor.string = item.draft
            try check(index)
            if index == 0 && changes > 1 { cycles += 1 }
        }
        let unresolved = group.releaseAll(read: read, write: write)
        try require(unresolved == 0 && changes == 22 && cycles == 5, "Incomplete fixture release")
        try check(nil)
        for item in items {
            let focused = try focus(item.window, in: application)
            try require(CFEqual(focused, item.element), "Fixture AX identity changed")
        }
        try check(nil)
        print("PASS · Dock fixture")
    }
}
