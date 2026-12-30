import AppKit

/// Transient feedback beneath the menu bar item, or at the top edge of the window it concerns. It never takes focus or receives clicks.
/// It stays longer the more there is to read.
@MainActor
final class StatusNotice {
    /// What a notice reports. Each kind has a symbol with an outline of its own in front of the text, so that a
    /// failure is told from a confirmation by its shape and never by a colour: a bare check, a filled triangle
    /// and a filled octagon. Only one of the check and the cross is enclosed, because at the size of the text
    /// two enclosed symbols are the same dark dot.
    enum Kind: Equatable, CaseIterable, Sendable {
        /// Says something without a claim that anything went well or badly. No symbol, as every notice was before.
        case neutral
        /// What was asked for has happened.
        case done
        /// It happened, but only in part, or it leaves something for the user to check.
        case warning
        /// It did not happen.
        case failure

        var symbol: String? {
            switch self {
            case .neutral: nil
            case .done: "checkmark"
            case .warning: "exclamationmark.triangle.fill"
            case .failure: "xmark.octagon.fill"
            }
        }
    }

    /// Where the symbol and the text stand in a notice of a given size. The origin is the lower left corner.
    struct Layout: Equatable {
        static let padding = NSSize(width: 14, height: 10)
        static let symbolSize = NSSize(width: 18, height: 16)
        static let gap: CGFloat = 6

        let size: NSSize
        let symbol: NSRect?
        let text: NSRect

        /// The symbol stands in front of the first line. The text keeps the width it has without a symbol, so a
        /// notice with a kind is wider and wraps where it did before.
        init(text: NSSize, hasSymbol: Bool) {
            let lead = hasSymbol ? Self.symbolSize.width + Self.gap : 0
            let height = max(text.height, hasSymbol ? Self.symbolSize.height : 0)
            size = NSSize(width: lead + text.width + 2 * Self.padding.width, height: height + 2 * Self.padding.height)
            self.text = NSRect(x: Self.padding.width + lead, y: Self.padding.height + height - text.height,
                               width: text.width, height: text.height)
            symbol = hasSymbol ? NSRect(x: Self.padding.width, y: Self.padding.height + height - Self.symbolSize.height,
                                        width: Self.symbolSize.width, height: Self.symbolSize.height) : nil
        }
    }

    private final class KeylessPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let panel = KeylessPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: true)
    private let box = NSBox()
    private let label = NSTextField(wrappingLabelWithString: "")
    private let symbol = NSImageView()
    private var timer: Timer?
    private weak var anchorButton: NSStatusBarButton?
    private var queue = Queue()

    struct Entry {
        let message: String
        let kind: Kind
        let window: NSRect?
    }

    /// Keep a single follow-up so a burst cannot leave a backlog of obsolete feedback.
    struct Queue {
        private var current: Entry?
        private var pending: Entry?

        mutating func offer(_ message: String, _ kind: Kind, near window: NSRect? = nil) -> Entry? {
            guard !message.isEmpty else { return nil }
            let entry = Entry(message: message, kind: kind, window: window)
            if let current, current.kind == .failure {
                if kind == .failure && message == current.message { return nil }
                if pending?.kind != .failure || kind == .failure { pending = entry }
                return nil
            }
            current = entry
            return entry
        }

        mutating func advance() -> Entry? {
            current = pending
            pending = nil
            return current
        }

        /// A label refresh makes ordinary feedback stale. Preserve errors across the refresh.
        mutating func refresh() -> Bool {
            if pending?.kind != .failure { pending = nil }
            return current?.kind == .failure
        }
    }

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
        symbol.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        symbol.contentTintColor = .labelColor
        symbol.imageScaling = .scaleNone
        // The words say what happened. The symbol only repeats it for the eye.
        symbol.setAccessibilityElement(false)
        panel.contentView?.addSubview(box)
        panel.contentView?.addSubview(label)
        panel.contentView?.addSubview(symbol)
    }

    /// Sets the text and the symbol and returns where they stand. Shows nothing.
    private func arrange(_ message: String, kind: Kind, limit: NSSize) -> Layout {
        label.stringValue = message
        symbol.image = kind.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        symbol.isHidden = symbol.image == nil
        let lead = symbol.isHidden ? 0 : Layout.symbolSize.width + Layout.gap
        let room = NSSize(width: min(320, limit.width - 2 * Layout.padding.width - lead),
                          height: limit.height - 2 * Layout.padding.height)
        let fit = label.sizeThatFits(NSSize(width: room.width, height: .greatestFiniteMagnitude))
        let layout = Layout(text: NSSize(width: min(ceil(fit.width), room.width), height: min(ceil(fit.height), room.height)),
                            hasSymbol: !symbol.isHidden)
        box.frame = NSRect(origin: .zero, size: layout.size)
        label.frame = layout.text
        symbol.frame = layout.symbol ?? .zero
        return layout
    }

    /// How long a notice stays, by how much there is to read. Finding it takes two seconds at the window in use and
    /// three at the menu bar. Each character then gets 0.06 seconds, the pace of a slow reader. No notice is shorter
    /// than the fixed times this replaces, 2.5 and 4 seconds. None stays over ten, since it cannot be dismissed.
    nonisolated static func duration(for message: String, atWindow: Bool) -> TimeInterval {
        min(longest, readingTime(for: message, atWindow: atWindow))
    }

    nonisolated static let longest: TimeInterval = 10

    private nonisolated static func readingTime(for message: String, atWindow: Bool) -> TimeInterval {
        let finding: TimeInterval = atWindow ? 2 : 3
        return max(finding + 1, finding + 0.06 * Double(message.count))
    }

    /// Whether a notice at the menu bar stays as long as the whole text takes to read. A longer text is cut off by
    /// the ten seconds, so a failure that long is shown in a dialog instead. The limit is 116 characters.
    nonisolated static func holds(_ message: String) -> Bool {
        readingTime(for: message, atWindow: false) <= longest
    }

    #if DEBUG
    /// True while the panel lets every click through and cannot take focus.
    var staysOutOfTheWay: Bool { panel.ignoresMouseEvents && !panel.canBecomeKey && !panel.canBecomeMain }

    /// Lays a notice out without showing it.
    func arrangeForTesting(_ message: String, kind: Kind = .neutral,
                           limit: NSSize = NSSize(width: 1200, height: 700))
        -> (kind: Kind, layout: Layout, symbol: NSImage?, text: String, view: NSView?, isVisible: Bool) {
        let layout = arrange(message, kind: kind, limit: limit)
        panel.setContentSize(layout.size)
        return (kind, layout, symbol.isHidden ? nil : symbol.image, label.stringValue, panel.contentView, panel.isVisible)
    }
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
    func show(_ message: String, kind: Kind = .neutral, from button: NSStatusBarButton, near window: NSRect? = nil) {
        guard let entry = queue.offer(message, kind, near: window) else { return }
        anchorButton = button
        present(entry, from: button)
    }

    private func present(_ entry: Entry, from button: NSStatusBarButton) {
        timer?.invalidate()
        let (message, kind, window) = (entry.message, entry.kind, entry.window)
        let near = window.flatMap { frame in
            NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }.map { (frame, $0) }
        }
        guard let screen = near?.1 ?? button.window?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return hide() }
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 6)
        let size = arrange(message, kind: kind, limit: area.size).size
        let anchor = button.window?.convertToScreen(button.convert(button.bounds, to: nil))
            ?? NSRect(x: area.maxX, y: area.maxY, width: 0, height: 0)
        let menu = NSPoint(
            x: max(area.minX, min(anchor.midX - size.width / 2, area.maxX - size.width)),
            y: max(area.minY, min(anchor.minY - 6, area.maxY) - size.height))
        let origin = near.map { Self.origin(for: size, at: $0.0, in: area) } ?? menu
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
        panel.display()
        panel.invalidateShadow()
        panel.orderFrontRegardless()
        // A common-mode timer also fires while a menu or modal alert blocks the main queue.
        let time = Self.duration(for: message, atWindow: near != nil)
        let timer = Timer(timeInterval: time, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.expire() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
    }

    private func expire() {
        guard let button = anchorButton, let next = queue.advance() else { return hide() }
        present(next, from: button)
    }

    func refreshLabel() {
        if !queue.refresh() { hide() }
    }

    func hide() {
        queue = Queue()
        anchorButton = nil
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
        label.stringValue = ""
        symbol.image = nil
    }
}
