import AppKit

/// A question from Reprise on behalf of an assistant. It never takes focus, so the user can keep typing, and it
/// goes away by itself. The same choice is available in the menu for keyboard use.
@MainActor
final class AssistantPrompt {
    private final class KeylessPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// The panel is never key, so without this the first click would do nothing.
    private final class DirectButton: NSButton {
        var chosen: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        @objc func choose() { chosen?() }
    }

    /// What the question says. Every text is shown as it is given, apart from the cleaning in `AssistantText`.
    struct Content {
        var title: String
        /// What a yes cannot take back. Shown first and marked with a symbol and words.
        var permanent: [String] = []
        /// Everything else that happens, one thing on each line.
        var lines: [String] = []
        /// The client's own words about why.
        var reason: String?
        var accept: String
        var decline = "Inte nu"

        static let permanentLabel = "Går inte att ångra: "

        /// The whole list, with what cannot be undone first.
        var list: String {
            (permanent.map { Self.permanentLabel + AssistantText.plain($0) } + lines.map(AssistantText.plain))
                .joined(separator: "\n")
        }
    }

    struct Layout {
        let view: NSView
        let size: NSSize
        let buttons: [NSButton]
        /// Nil when there is nothing to list.
        let list: NSScrollView?
        /// True when the list is longer than its frame and has to be scrolled.
        let scrolls: Bool
    }

    static let textWidth: CGFloat = 340
    /// The list never grows beyond this, so that the buttons stay on the screen however much there is to list.
    static func listLimit(in area: NSRect) -> CGFloat { max(60, min(300, area.height * 0.4)) }

    private var panel: NSPanel?
    var visible: Bool { panel != nil }

    func show(_ content: Content, on screen: NSScreen?, answer: @escaping (Bool) -> Void) {
        hide()
        guard let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let layout = Self.layout(content, in: area) { [weak self] value in
            self?.hide()
            answer(value)
        }
        let panel = KeylessPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.setAccessibilityLabel(AssistantText.line(content.title, limit: 200))
        panel.contentView = layout.view
        panel.setFrame(Self.frame(for: layout.size, in: area), display: true)
        panel.orderFrontRegardless()
        layout.list?.flashScrollers()
        self.panel = panel
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: Self.announcement(content), .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    /// In the top right corner, and never beyond the screen's edge.
    static func frame(for size: NSSize, in area: NSRect) -> NSRect {
        NSRect(x: max(area.minX, area.maxX - size.width - 16), y: max(area.minY, area.maxY - size.height - 12),
               width: min(size.width, area.width), height: min(size.height, area.height))
    }

    /// Short enough to listen to. The whole list is in the panel and in the menu.
    static func announcement(_ content: Content) -> String {
        let warning = content.permanent.isEmpty ? "" : " " + Content.permanentLabel
            + content.permanent.map { AssistantText.line($0, limit: 200) }.joined(separator: " ")
        return AssistantText.line(content.title, limit: 200) + warning
    }

    /// Builds the panel's content without showing it. The heading, the reason and the buttons have a fixed room,
    /// and the list takes the rest up to its limit and scrolls beyond it.
    static func layout(_ content: Content, in area: NSRect, answer: @escaping (Bool) -> Void) -> Layout {
        func label(_ text: String, size: CGFloat, weight: NSFont.Weight, lines: Int) -> NSTextField {
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .systemFont(ofSize: size, weight: weight)
            label.isSelectable = false
            label.preferredMaxLayoutWidth = textWidth
            label.maximumNumberOfLines = lines
            label.lineBreakMode = .byTruncatingTail
            label.cell?.truncatesLastVisibleLine = true
            return label
        }
        var views: [NSView] = [label(AssistantText.line(content.title, limit: 200), size: 14, weight: .semibold, lines: 3)]
        if let reason = content.reason.map({ AssistantText.line($0, limit: 240) }), !reason.isEmpty {
            views.append(label("AI:ns skäl: " + reason, size: 13, weight: .regular, lines: 4))
        }
        if !content.permanent.isEmpty {
            let mark = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle",
                                                  accessibilityDescription: "Varning") ?? NSImage())
            let text = label("En del av detta går inte att ångra.", size: 13, weight: .semibold, lines: 2)
            text.preferredMaxLayoutWidth = textWidth - 26
            let row = NSStackView(views: [mark, text])
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 6
            views.append(row)
        }
        var list: NSScrollView?, scrolls = false
        if !content.list.isEmpty {
            let made = Self.list(content.list, limit: listLimit(in: area))
            (list, scrolls) = (made.view, made.scrolls)
            views.append(made.view)
            if made.scrolls { views.append(label("Rulla i listan för att läsa allt.", size: 11, weight: .regular, lines: 1)) }
        }
        let buttons = [(content.decline, false), (content.accept, true)].map { name, value in
            let button = DirectButton(title: AssistantText.line(name, limit: 30), target: nil,
                                      action: #selector(DirectButton.choose))
            button.target = button
            button.bezelStyle = .rounded
            button.image = NSImage(systemSymbolName: value ? "checkmark" : "xmark", accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.chosen = { answer(value) }
            return button
        }
        let row = NSStackView(views: buttons)
        row.orientation = .horizontal
        row.spacing = 10
        views.append(row)
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let box = NSBox()
        box.boxType = .custom
        box.titlePosition = .noTitle
        box.cornerRadius = 12
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.fillColor = .windowBackgroundColor
        box.contentViewMargins = .zero
        let inner = NSView()
        box.contentView = inner
        inner.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: inner.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: inner.trailingAnchor),
            stack.topAnchor.constraint(equalTo: inner.topAnchor),
            stack.bottomAnchor.constraint(equalTo: inner.bottomAnchor),
            // One width for every question. The stack does not add its right inset by itself.
            stack.widthAnchor.constraint(equalToConstant: textWidth + 32),
        ])
        return Layout(view: box, size: stack.fittingSize, buttons: buttons, list: list, scrolls: scrolls)
    }

    /// Text that is as tall as it needs to be, up to `limit`. Beyond that it scrolls, which works without focus.
    /// The list is as wide as the other texts either way, so the scroller takes its room from the lines.
    private static func list(_ text: String, limit: CGFloat) -> (view: NSScrollView, scrolls: Bool) {
        let storage = NSTextStorage(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor,
        ])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: textWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        func height() -> CGFloat {
            manager.ensureLayout(for: container)
            return ceil(manager.usedRect(for: container).height)
        }
        var full = height()
        let scrolls = full > limit
        if scrolls {
            container.size.width = textWidth - NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) - 4
            full = height()
        }
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: container.size.width, height: full), textContainer: container)
        view.isEditable = false
        view.isSelectable = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false

        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = scrolls
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = false
        // A scroller that stays in view shows that there is more, also to someone who has not scrolled yet.
        if scrolls { scroll.scrollerStyle = .legacy }
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalToConstant: textWidth),
            scroll.heightAnchor.constraint(equalToConstant: min(full, limit)),
        ])
        return (scroll, scrolls)
    }
}
