import AppKit

/// Transient feedback beneath the menu bar item. It never takes focus or receives clicks.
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

    func show(_ message: String, from button: NSStatusBarButton) {
        hide()
        guard !message.isEmpty else { return }
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
        guard let screen = button.window?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 6)
        let padding = NSSize(width: 14, height: 10)
        label.stringValue = message
        let limit = NSSize(width: min(320, area.width - 2 * padding.width), height: area.height - 2 * padding.height)
        let fit = label.sizeThatFits(NSSize(width: limit.width, height: .greatestFiniteMagnitude))
        let text = NSSize(width: min(ceil(fit.width), limit.width), height: min(ceil(fit.height), limit.height))
        let size = NSSize(width: text.width + 2 * padding.width, height: text.height + 2 * padding.height)
        let anchor = button.window?.convertToScreen(button.convert(button.bounds, to: nil))
            ?? NSRect(x: area.maxX, y: area.maxY, width: 0, height: 0)
        let x = max(area.minX, min(anchor.midX - size.width / 2, area.maxX - size.width))
        let y = max(area.minY, min(anchor.minY - 6, area.maxY) - size.height)
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: false)
        box.frame = NSRect(origin: .zero, size: size)
        label.frame = NSRect(origin: NSPoint(x: padding.width, y: padding.height), size: text)
        panel.display()
        panel.invalidateShadow()
        panel.orderFrontRegardless()
        // A common-mode timer also fires while a menu or modal alert blocks the main queue.
        let timer = Timer(timeInterval: 4, repeats: false) { [weak self] _ in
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
