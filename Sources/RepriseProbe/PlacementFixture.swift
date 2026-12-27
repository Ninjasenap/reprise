import AppKit

/// Passive manual check. Observe only this window, without listening for shortcuts.
@MainActor
enum PlacementFixture {
    static func run() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        guard let screen = NSScreen.main else { throw ProbeError("No desktop session") }
        let visible = screen.visibleFrame
        let start = CGRect(x: floor(visible.midX - 240), y: floor(visible.midY - 120),
                           width: 480, height: 240)
        try require(visible.contains(start), "Display too small for placement fixture")

        // Check the expected proportions independently of the production layout calculator.
        let center = CGRect(x: visible.minX + visible.width * 0.3, y: visible.minY,
                            width: visible.width * 0.4, height: visible.height)
        let window = NSWindow(contentRect: start, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.tabbingMode = .disallowed
        window.title = "Reprise Placement Fixture"
        window.setFrame(start, display: true)
        let draft = """
        Testutkast · 30/40/30

        1. Tryck Hyper + 1 för att placera fönstret i mitten.
        2. Tryck Hyper + Z för att ångra placeringen.
        """
        let editor = NSTextView(frame: CGRect(origin: .zero, size: window.contentLayoutRect.size))
        editor.isEditable = false
        editor.isSelectable = false
        editor.textContainerInset = NSSize(width: 14, height: 14)
        editor.font = .systemFont(ofSize: 15)
        editor.string = draft
        window.contentView = editor
        window.isDocumentEdited = true
        let deadline = ContinuousClock.now + .seconds(90)
        window.makeKeyAndOrderFront(nil)
        app.activate()
        let original = window.frame
        try require(abs(original.width - center.width) > 4 || abs(original.height - center.height) > 4,
                    "Original and center tolerances overlap")

        var placed = false
        while ContinuousClock.now < deadline {
            try require(window.isVisible && !window.isMiniaturized, "Fixture closed or hidden before completion")
            try require(window.contentView === editor && editor.string == draft && window.isDocumentEdited,
                        "Fixture draft changed")
            if app.isActive && window.isKeyWindow {
                if !placed && matches(window.frame, center) {
                    placed = true
                    print("Center placement observed. Waiting for undo.")
                } else if placed && matches(window.frame, original) {
                    print("PASS · Observed center placement, restored geometry and intact synthetic draft.")
                    return
                }
            }

            // Dispatch only existing events for this app. No synthetic events or global monitors.
            autoreleasepool {
                if let event = app.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.02),
                                             inMode: .default, dequeue: true) {
                    app.sendEvent(event)
                }
                app.updateWindows()
            }
        }
        throw ProbeError(placed ? "Timed out waiting for restoration" : "Timed out waiting for center placement")
    }

    private static func matches(_ frame: CGRect, _ expected: CGRect) -> Bool {
        abs(frame.minX - expected.minX) <= 2 && abs(frame.minY - expected.minY) <= 2
            && abs(frame.width - expected.width) <= 2 && abs(frame.height - expected.height) <= 2
    }
}
