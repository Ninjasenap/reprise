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

    private var panel: NSPanel?
    var visible: Bool { panel != nil }

    func show(title: String, detail: String, accept: String, decline: String = "Inte nu",
              on screen: NSScreen?, answer: @escaping (Bool) -> Void) {
        hide()
        guard let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let heading = NSTextField(wrappingLabelWithString: title)
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        let text = NSTextField(wrappingLabelWithString: detail)
        text.font = .systemFont(ofSize: 13)
        for label in [heading, text] {
            label.isSelectable = false
            label.preferredMaxLayoutWidth = 340
        }
        let buttons = [(decline, false), (accept, true)].map { name, value in
            let button = DirectButton(title: name, target: nil, action: #selector(DirectButton.choose))
            button.target = button
            button.bezelStyle = .rounded
            button.image = NSImage(systemSymbolName: value ? "checkmark" : "xmark", accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.chosen = { [weak self] in
                self?.hide()
                answer(value)
            }
            return button
        }
        let row = NSStackView(views: buttons)
        row.orientation = .horizontal
        row.spacing = 10
        let stack = NSStackView(views: detail.isEmpty ? [heading, row] : [heading, text, row])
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
        let content = NSView()
        box.contentView = content
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 280),
        ])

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
        panel.setAccessibilityLabel(title)
        panel.contentView = box
        let size = stack.fittingSize
        let area = screen.visibleFrame
        panel.setFrame(NSRect(x: area.maxX - size.width - 16, y: area.maxY - size.height - 12,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        self.panel = panel
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: title + " " + detail, .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}
