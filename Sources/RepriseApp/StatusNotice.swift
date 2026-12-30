import AppKit

/// Transient feedback beneath the menu bar item, or at the top edge of the window it concerns. It never takes focus or receives clicks.
/// It stays longer the more there is to read.
@MainActor
final class StatusNotice {
    private final class KeylessPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let panel = KeylessPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: true)
    private let box = NSBox()
    private let label = NSTextField(wrappingLabelWithString: "")
    private var timer: Timer?

    init() {
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        box.boxType = .custom
        box.titlePosition = .noTitle
        box.cornerRadius = 10
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.fillColor = .windowBackgroundColor
        label.isSelectable = false
        label.font = .systemFont(ofSize: 13)
        label.textColor = .labelColor
        label.cell?.truncatesLastVisibleLine = true
        panel.contentView?.addSubview(box)
        panel.contentView?.addSubview(label)
    }

    /// How long a notice stays, by how much there is to read. Finding it takes two seconds at the window in use and
    /// three at the menu bar. Each character then gets 0.06 seconds, the pace of a slow reader. No notice is shorter
    /// than the fixed times this replaces, 2.5 and 4 seconds. None stays over ten, since it cannot be dismissed.
    nonisolated static func duration(for message: String, atWindow: Bool) -> TimeInterval {
        let finding: TimeInterval = atWindow ? 2 : 3
        return min(10, max(finding + 1, finding + 0.06 * Double(message.count)))
    }

    #if DEBUG
    /// True while the panel lets every click through and cannot take focus.
    var staysOutOfTheWay: Bool { panel.ignoresMouseEvents && !panel.canBecomeKey && !panel.canBecomeMain }
    #endif

    /// At the window's title bar, above its content, so that it covers nothing being typed.
    static func origin(for size: NSSize, at window: NSRect, in area: NSRect) -> NSPoint {
        let above = window.maxY + 6
        // A window at the top of the screen has no room above it.
        let y = above + size.height <= area.maxY ? above : min(window.maxY, area.maxY) - size.height - 2
        return NSPoint(x: max(area.minX, min(window.midX - size.width / 2, area.maxX - size.width)),
                       y: max(area.minY, y))
    }

    /// `window` is where the user is looking. Without it, or if it is off screen, the menu bar item is used.
    func show(_ message: String, from button: NSStatusBarButton, near window: NSRect? = nil) {
        hide()
        guard !message.isEmpty else { return }
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
        let near = window.flatMap { frame in
            NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }.map { (frame, $0) }
        }
        guard let screen = near?.1 ?? button.window?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 6)
        let padding = NSSize(width: 14, height: 10)
        label.stringValue = message
        let limit = NSSize(width: min(320, area.width - 2 * padding.width), height: area.height - 2 * padding.height)
        let fit = label.sizeThatFits(NSSize(width: limit.width, height: .greatestFiniteMagnitude))
        let text = NSSize(width: min(ceil(fit.width), limit.width), height: min(ceil(fit.height), limit.height))
        let size = NSSize(width: text.width + 2 * padding.width, height: text.height + 2 * padding.height)
        let anchor = button.window?.convertToScreen(button.convert(button.bounds, to: nil))
            ?? NSRect(x: area.maxX, y: area.maxY, width: 0, height: 0)
        let menu = NSPoint(
            x: max(area.minX, min(anchor.midX - size.width / 2, area.maxX - size.width)),
            y: max(area.minY, min(anchor.minY - 6, area.maxY) - size.height))
        let origin = near.map { Self.origin(for: size, at: $0.0, in: area) } ?? menu
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
        box.frame = NSRect(origin: .zero, size: size)
        label.frame = NSRect(origin: NSPoint(x: padding.width, y: padding.height), size: text)
        panel.display()
        panel.invalidateShadow()
        panel.orderFrontRegardless()
        // A common-mode timer also fires while a menu or modal alert blocks the main queue.
        let time = Self.duration(for: message, atWindow: near != nil)
        let timer = Timer(timeInterval: time, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
        label.stringValue = ""
    }
}
