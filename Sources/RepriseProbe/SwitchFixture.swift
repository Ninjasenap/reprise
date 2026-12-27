import AppKit
import RepriseCore

/// Exercises only this process's two disposable AppKit windows.
@MainActor
enum SwitchFixture {
    static func run() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        guard let screen = NSScreen.main else { throw ProbeError("No desktop session") }
        let visible = screen.visibleFrame
        let band = CGRect(x: visible.midX - 300, y: visible.midY - 80, width: 600, height: 160)
        try require(visible.contains(band), "Display too small for switch fixture")

        let group = WindowGroup<NSWindow>()
        let projects = [UUID(), UUID()]
        var drafts = ["Utkast A", "Utkast B"]
        let windows = projects.indices.map { index in
            let frame = CGRect(x: band.minX + CGFloat(index * 320), y: band.minY, width: 280, height: 160)
            let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.tabbingMode = .disallowed
            window.isReleasedWhenClosed = false
            window.title = "Reprise · Test"
            window.setFrame(frame, display: true)
            let editor = NSTextView(frame: window.contentRect(forFrameRect: frame))
            editor.string = drafts[index]
            window.contentView = editor
            window.isDocumentEdited = true
            window.orderFrontRegardless()
            group.bind(window, to: projects[index])
            return window
        }
        defer { windows.forEach { $0.close() } }
        let ids = windows.map(\.windowNumber)
        let frames = windows.map(\.frame)
        try require(Set(ids).count == 2 && ids.allSatisfy { $0 > 0 }, "Expected two distinct fixture IDs")

        // A minimized window can be absent even in a single-ID WindowServer query.
        func onScreen(_ window: NSWindow) -> Bool? {
            guard let index = windows.firstIndex(where: { $0 === window }),
                  let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(ids[index]))
                    as? [[String: Any]],
                  !rows.isEmpty else { return window.isMiniaturized ? false : nil }
            guard let row = rows.first, row[kCGWindowNumber as String] as? Int == ids[index],
                  row[kCGWindowOwnerPID as String] as? Int32 == getpid() else { return nil }
            return row[kCGWindowIsOnscreen as String] as? Bool ?? false
        }

        func waitFor(_ window: NSWindow, minimized: Bool) throws {
            let deadline = ContinuousClock.now + .seconds(3)
            repeat {
                // Pump AppKit events so the Dock can finish its minimize handshake.
                if let event = app.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.02),
                                             inMode: .default, dequeue: true) {
                    app.sendEvent(event)
                }
                if window.isMiniaturized == minimized && onScreen(window) == !minimized { return }
            } while ContinuousClock.now < deadline
            throw ProbeError("Expected minimized=\(minimized), AppKit=\(window.isMiniaturized), onScreen=\(String(describing: onScreen(window)))")
        }

        func check(active: Int?) throws {
            try require(group.all.count == 2, "Fixture membership changed")
            for (index, window) in windows.enumerated() {
                let shown = active == nil || index == active
                try require(window.windowNumber == ids[index] && group.owner(of: window) == projects[index]
                            && group.windows(in: projects[index]).first === window, "Fixture identity changed")
                try require(window.title == "Reprise · Test" && window.isDocumentEdited
                            && (window.contentView as? NSTextView)?.string == drafts[index], "Draft changed")
                try require(window.frame == frames[index] && visible.contains(window.frame), "Fixture frame changed")
                try require(window.isMiniaturized == !shown && onScreen(window) == shown, "Unexpected visibility")
            }
        }

        var changes = 0
        func write(_ window: NSWindow, _ minimized: Bool) throws {
            try require(window.isMiniaturized != minimized, "Redundant minimization request")
            if minimized { window.miniaturize(nil) } else { window.deminiaturize(nil) }
            try waitFor(window, minimized: minimized)
            changes += 1
        }
        let read: (NSWindow) -> Bool = { $0.isMiniaturized }
        for window in windows { try waitFor(window, minimized: false) }
        try check(active: nil)
        var active: Int?
        for index in [0] + Array(repeating: [1, 0], count: 5).joined() {
            let expected = changes + (active == nil ? 1 : 2)
            try group.transition(to: projects[index], read: read, write: write) { active = index }
            try require(active == index && changes == expected, "Unexpected switch or change count")
            try check(active: index)
            drafts[index] += " +"
            (windows[index].contentView as? NSTextView)?.string = drafts[index]
            try check(active: index)
        }
        let unresolved = group.releaseAll(read: read, write: write)
        try require(unresolved == 0 && changes == 22, "Incomplete fixture release")
        try check(active: nil)
        print("PASS · Five A → B → A cycles and release preserved both AppKit IDs, frames and edited drafts.")
    }
}
