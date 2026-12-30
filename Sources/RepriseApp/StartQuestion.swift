import AppKit

/// The menu of the menu bar item until the start is complete. While a question waits for its answer Reprise does
/// nothing else, so the menu holds only the way to the question and the way out.
@MainActor
final class StartMenu: NSObject {
    static let showTitle = "Visa frågan som väntar på svar"
    static let quitTitle = "Avsluta Reprise"
    /// What the menu bar item says about itself meanwhile. Later it names the active workspace.
    static let waiting = "Reprise väntar på svar på en fråga"

    let menu = NSMenu()
    private let show: () -> Void
    private let quit: () -> Void

    init(show: @escaping () -> Void, quit: @escaping () -> Void) {
        self.show = show
        self.quit = quit
        super.init()
        menu.autoenablesItems = false
        for (title, action) in [(Self.showTitle, #selector(showQuestion(_:))), (Self.quitTitle, #selector(quitReprise(_:)))] {
            let row = NSMenuItem(title: title, action: action, keyEquivalent: "")
            row.target = self
            menu.addItem(row)
        }
    }

    /// The question about a list that cannot be opened runs as a modal session. During one, AppKit sends the
    /// action of a menu row only to a target that answers this with true. Measured on macOS 27.4: without it the
    /// row stays enabled and its action never arrives.
    @objc func worksWhenModal() -> Bool { true }

    @objc private func showQuestion(_ sender: Any?) { show() }
    @objc private func quitReprise(_ sender: Any?) { quit() }
}

/// A question that the start waits for without holding up the app. It is an ordinary window and no modal session,
/// so the menu bar item works meanwhile and opening Reprise once more reaches it. Like an alert it has no close
/// button and stays above other windows until it is answered.
@MainActor
final class StartQuestion: NSObject {
    static let textWidth: CGFloat = 400

    let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
    private var answer: ((Int) -> Void)?

    /// The first button is the default one, and Escape gives the one at `escape`. `answer` gets the position of
    /// the chosen button, once.
    init(title: String, message: String, buttons: [String], escape: Int? = nil, answer: @escaping (Int) -> Void) {
        self.answer = answer
        super.init()
        panel.title = "Reprise"
        panel.level = .modalPanel
        // A panel otherwise leaves the screen when another app comes in front, and the question with it.
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // Comes to the Space that the user is looking at when it is brought forward, also beside a full screen app.
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        // Read out as a dialog, as the alert it replaces was.
        panel.setAccessibilitySubrole(.dialog)

        let heading = NSTextField(wrappingLabelWithString: title)
        heading.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        let body = NSTextField(wrappingLabelWithString: message)
        body.font = .systemFont(ofSize: NSFont.systemFontSize)
        for label in [heading, body] {
            label.isSelectable = false
            label.preferredMaxLayoutWidth = Self.textWidth
            label.setContentCompressionResistancePriority(.required, for: .vertical)
        }

        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 10
        let space = NSView()
        space.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(space)
        // The default button stands last in the row, as in an alert.
        for (index, label) in buttons.enumerated().reversed() {
            let button = NSButton(title: label, target: self, action: #selector(chosen(_:)))
            button.tag = index
            if index == 0 { button.keyEquivalent = "\r" } else if index == escape { button.keyEquivalent = "\u{1b}" }
            row.addArrangedSubview(button)
        }

        let text = NSStackView(views: [heading, body, row])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 8
        text.setCustomSpacing(18, after: body)
        text.widthAnchor.constraint(equalToConstant: Self.textWidth).isActive = true
        row.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 56).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 56).isActive = true
        // Decoration. The title of the window already says which app asks.
        icon.setAccessibilityElement(false)

        let content = NSStackView(views: [icon, text])
        content.orientation = .horizontal
        content.alignment = .top
        content.spacing = 16
        content.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
    }

    func show() {
        panel.center()
        bringForward()
    }

    /// In front of every other window, on the Space that the user is looking at.
    func bringForward() {
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    /// The buttons in the order they were given, for a test that presses one.
    var buttons: [NSButton] {
        var found: [NSButton] = []
        func look(_ view: NSView) {
            if let button = view as? NSButton { found.append(button) }
            view.subviews.forEach(look)
        }
        if let content = panel.contentView { look(content) }
        return found.sorted { $0.tag < $1.tag }
    }

    @objc private func chosen(_ sender: NSButton) {
        guard let answer else { return }
        self.answer = nil
        panel.orderOut(nil)
        answer(sender.tag)
    }
}
