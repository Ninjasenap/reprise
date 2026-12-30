import AppKit
import RepriseCore

private final class PalettePanel: NSPanel {
    var outside: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private static let edits: [String: Selector] = [
        "a": #selector(NSText.selectAll(_:)), "c": #selector(NSText.copy(_:)),
        "v": #selector(NSText.paste(_:)), "x": #selector(NSText.cut(_:))
    ]

    /// An accessory app may lack an Edit menu, so route the standard shortcuts here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        if flags == .command, let action = Self.edits[event.charactersIgnoringModifiers?.lowercased() ?? ""],
           firstResponder?.tryToPerform(action, with: nil) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { outside?() }

    override func resignKey() {
        super.resignKey()
        outside?()
    }
}

/// Keeps keyboard focus in the search field when a row is clicked.
private final class PaletteTable: NSTableView {
    override var acceptsFirstResponder: Bool { false }
}

/// Marks selection with an outline as well as a fill, so it never depends on colour alone.
private final class PaletteRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10)
        NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
        path.fill()
        NSColor.labelColor.setStroke()
        path.lineWidth = 2
        path.stroke()
    }
}

@MainActor
private func paletteLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = .labelColor
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
}

@MainActor
private func paletteSymbol(_ name: String, size: CGFloat, width: CGFloat) -> NSImageView {
    let view = NSImageView()
    view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
    view.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
    view.contentTintColor = .labelColor
    view.setAccessibilityElement(false)
    view.widthAnchor.constraint(equalToConstant: width).isActive = true
    return view
}

@MainActor
final class ProjectPalette: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let panel = PalettePanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 400),
                                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let field = NSTextField()
    private let table = PaletteTable()
    private let empty = paletteLabel(ProjectPalette.noMatch, size: 14)
    private let footer = paletteLabel("", size: 12)
    private var items: [DialItem] = []
    private var rows: [DialItem] = []
    private var command = false
    private var temporaryGrid: ZoneTemplate?
    private var onSelect: ((String) -> Void)?
    private var onTemporary: ((ZoneTemplate) -> Void)?
    private var onLayout: ((LayoutCommand.Request) -> Void)?
    /// Whether Return on this request switches at once. Nil if every request is reviewed first.
    private var isDirect: ((String) -> Bool)?
    private var editingTemporary = false
    private var editingLayout = false
    private var focusTask: Task<Void, Never>?
    private var text: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    var visible: Bool { onSelect != nil && panel.isVisible }

    override init() {
        super.init()
        build()
    }

    func show(items: [DialItem], screen: NSScreen, initial: String = "",
              temporary: ((ZoneTemplate) -> Void)? = nil, direct: ((String) -> Bool)? = nil,
              layout: ((LayoutCommand.Request) -> Void)? = nil, selected: @escaping (String) -> Void) {
        if visible { cancel(); return }
        finish(nil)
        guard !items.isEmpty else { NSSound.beep(); return }
        let area = screen.visibleFrame
        let width = min(620, area.width - 32)
        let height = min(112 + table.rowHeight * CGFloat(min(max(items.count, 2), 6)), area.height - 32)
        let y = max(area.minY + 16, area.maxY - area.height * 0.2 - height)
        panel.setFrame(NSRect(x: area.midX - width / 2, y: y, width: width, height: height), display: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        table.sizeLastColumnToFit()
        begin(items: items, initial: initial, temporary: temporary, direct: direct, layout: layout, selected: selected)
        panel.makeKeyAndOrderFront(nil)
        _ = focusField(initial: initial)
        panel.invalidateShadow()
        focusTask = Task { [weak self] in
            for _ in 0..<25 {
                guard let self, !Task.isCancelled, self.visible else { return }
                if self.focusField(initial: initial) { return }
                try? await Task.sleep(for: .milliseconds(20))
            }
            if !Task.isCancelled { self?.cancel() }
        }
    }

    func cancel() { finish(nil) }

    private func begin(items: [DialItem], initial: String, temporary: ((ZoneTemplate) -> Void)? = nil,
                       direct: ((String) -> Bool)? = nil,
                       layout: ((LayoutCommand.Request) -> Void)?, selected: @escaping (String) -> Void) {
        self.items = items
        onSelect = selected
        onTemporary = temporary
        onLayout = layout
        isDirect = direct
        field.stringValue = initial
        filter()
    }

    #if DEBUG
    /// Exercise AppKit editing without ordering a panel over the user's applications.
    func prepareForTesting(items: [DialItem], initial: String = "", temporary: ((ZoneTemplate) -> Void)? = nil,
                           direct: ((String) -> Bool)? = nil,
                           layout: ((LayoutCommand.Request) -> Void)? = nil,
                           selected: @escaping (String) -> Void)
        -> (field: NSTextField, table: NSTableView, panel: NSPanel) {
        finish(nil)
        begin(items: items, initial: initial, temporary: temporary, direct: direct, layout: layout, selected: selected)
        return (field, table, panel)
    }
    #endif

    /// Shown when nothing matches. It follows `rank`: a part of the name is enough, and only a longer request needs
    /// the whole name.
    nonisolated static let noMatch
        = "Ingen träff. Skriv en del av arbetsytans namn, eller hela namnet i en längre begäran."

    /// Lower ranks come first. Rank 3 means the query is a longer request naming the project.
    nonisolated static func rank(name: String, query: String) -> Int? {
        if query.isEmpty || name == query { return 0 }
        if name.hasPrefix(query) { return 1 }
        if name.contains(query) { return 2 }
        return " \(query) ".contains(" \(name) ") ? 3 : nil
    }

    private func build() {
        panel.title = "Reprise · Sök arbetsyta"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        panel.outside = { [weak self] in self?.cancel() }

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 400))
        let backdrop = NSBox(frame: root.bounds)
        backdrop.boxType = .custom
        backdrop.titlePosition = .noTitle
        backdrop.cornerRadius = 18
        backdrop.borderWidth = 1
        backdrop.borderColor = .tertiaryLabelColor
        backdrop.fillColor = .windowBackgroundColor
        backdrop.autoresizingMask = [.width, .height]
        backdrop.setAccessibilityElement(false)
        root.addSubview(backdrop)

        let font = NSFont.systemFont(ofSize: 22)
        field.font = font
        field.textColor = .labelColor
        field.placeholderAttributedString = NSAttributedString(
            string: "Sök arbetsyta eller ordna fönster med 26/37/37",
            attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel("Sök arbetsyta eller skriv en hel begäran")

        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("workspace")))
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 56
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.setAccessibilityLabel("Arbetsytor")

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let icon = paletteSymbol("magnifyingglass", size: 20, width: 28)
        let line = NSBox()
        line.boxType = .separator
        for view in [icon, field, line, scroll, empty, footer] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            icon.centerYAnchor.constraint(equalTo: root.topAnchor, constant: 32),
            field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            field.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            line.topAnchor.constraint(equalTo: root.topAnchor, constant: 63),
            line.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 1),
            line.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -1),
            scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 70),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -40),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            empty.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -24),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            footer.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -22),
            footer.centerYAnchor.constraint(equalTo: root.bottomAnchor, constant: -20)
        ])
        panel.contentView = root
        panel.initialFirstResponder = field
    }

    /// Leaves an active editor alone, so early keystrokes are never selected and overwritten.
    private func focusField(initial: String) -> Bool {
        if !panel.isKeyWindow { panel.makeKey() }
        if field.currentEditor() == nil {
            guard panel.makeFirstResponder(field), let editor = field.currentEditor() else { return false }
            editor.selectedRange = NSRange(location: editor.string.utf16.count, length: 0)
        } else if !initial.isEmpty, let editor = field.currentEditor(), editor.string == initial {
            // AppKit sometimes selects the supplied command prefix while becoming key.
            editor.selectedRange = NSRange(location: initial.utf16.count, length: 0)
        }
        return panel.isKeyWindow
    }

    private func filter() {
        let query = text.lowercased()
        editingLayout = onLayout != nil && LayoutCommand.recognizes(text)
        editingTemporary = !editingLayout && onTemporary != nil && QuickLayout.recognizes(field.stringValue)
        let editing = editingLayout || editingTemporary
        let ranked = items.enumerated().compactMap { offset, item -> (rank: Int, offset: Int, item: DialItem)? in
            guard let rank = Self.rank(name: item.project.name.lowercased(), query: query) else { return nil }
            return (rank, offset, item)
        }.sorted { ($0.rank, $0.offset) < ($1.rank, $1.offset) }
        rows = ranked.map { $0.item }
        // A longer project name can start with the entire layout request.
        // Pass the original command to the strict parser unless a row is chosen.
        let reading = !editing && ranked.contains(where: { $0.rank == 3 })
            ? LocalRecall.interpret(query, projects: items.map(\.project)) : nil
        command = editing || ranked.first?.rank == 3
            || (ranked.first?.rank != 0 && reading?.preserve == true)
        // A literal workspace name may itself end in a valid grid. Never label an ambiguity as a layout.
        temporaryGrid = reading?.requests.count == 1 ? reading?.requests.first?.template : nil
        if editingLayout {
            if let layout = LayoutCommand.request(field.stringValue)?.template {
                empty.stringValue = diagram(layout)
            } else {
                empty.stringValue = "Spara layout 26/37/37   ·   Spara layout här 26/37/37"
            }
        } else if editingTemporary {
            if let layout = QuickLayout.parse(field.stringValue) {
                empty.stringValue = diagram(layout)
            } else {
                empty.stringValue = "26/37/37   ·   26/37/37 i två rader"
            }
        } else {
            empty.stringValue = Self.noMatch
        }
        empty.isHidden = !rows.isEmpty
        table.reloadData()
        if rows.isEmpty || command { table.deselectAll(nil) } else { select(0) }
        updateFooter()
    }

    private func diagram(_ layout: ZoneTemplate) -> String {
        let columns = layout.widths.map { "\($0) %" }.joined(separator: "  ·  ")
        if layout.hasIndependentSplits {
            let heights = layout.heightText.replacingOccurrences(of: ";", with: " · ")
            return columns + "     Höjder \(heights) %"
        }
        return columns + (layout.rows == 2 ? "     Två rader" : "     En rad")
    }

    private func select(_ row: Int) {
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private func updateFooter() {
        if editingLayout && table.selectedRow < 0 {
            let action: String
            if let request = LayoutCommand.request(field.stringValue) {
                action = switch request.target {
                case .display: "Endast den här skärmen · Retur förhandsvisar"
                case .workspace: "Arbetsytans standard · Retur förhandsvisar"
                case .saved: "Bara listan med sparade layouter · Retur förhandsvisar"
                }
            } else {
                action = "1 eller 2 rader · 2 till 6 kolumner · Minst 10 % var · Totalt 100 %"
            }
            footer.stringValue = action + (rows.isEmpty ? "  ·  Esc stänger" : "  ·  Pil ned väljer arbetsyta")
            return
        }
        if editingTemporary && table.selectedRow < 0 {
            let action = QuickLayout.parse(field.stringValue) != nil
                ? "Placera en gång i aktiv arbetsyta · Retur förhandsvisar"
                : "2 till 6 kolumner · Minst 10 % var · Totalt 100 %"
            footer.stringValue = action + (rows.isEmpty ? "" : " · Pil ned väljer rad") + " · Esc stänger"
            return
        }
        if rows.isEmpty {
            footer.stringValue = "Prova ett annat namn  ·  Esc stänger"
            return
        }
        if command, table.selectedRow < 0, let grid = temporaryGrid {
            let rows = grid.hasIndependentSplits ? "\(grid.widths.count) kolumner"
                : grid.rows == 1 ? "1 rad" : "\(grid.rows) rader"
            let count = grid.zoneCount
            footer.stringValue = "Engångslayout · \(count) zoner i \(rows) · Retur förhandsvisar · Pil ned väljer arbetsyta"
            return
        }
        let action = request.map { isDirect?($0) == true } == true ? Self.switches
            : command && table.selectedRow < 0 ? Self.previewsRequest : Self.previewsWorkspace
        footer.stringValue = action + "  ·  Pil upp och ned väljer  ·  Esc stänger"
    }

    /// What Return does, as the footer says it. A switch with nothing to open or arrange is not reviewed first.
    nonisolated static let switches = "Retur byter arbetsyta"
    nonisolated static let previewsWorkspace = "Retur förhandsvisar arbetsytan"
    nonisolated static let previewsRequest = "Retur förhandsvisar begäran"

    /// What Return would send on: the selected workspace by its name, or the whole typed request.
    private var request: String? {
        if rows.indices.contains(table.selectedRow) { return rows[table.selectedRow].project.name }
        return command && !editingLayout && !editingTemporary ? text : nil
    }

    private func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        let next = table.selectedRow + delta
        if next < 0 && command { table.deselectAll(nil); return }
        let row = min(max(next, 0), rows.count - 1)
        select(row)
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: spoken(rows[row]), .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
    }

    private func spoken(_ item: DialItem) -> String {
        "\(item.project.name), \(item.countLabel), \(item.template.name)"
    }

    private func submit() {
        if rows.indices.contains(table.selectedRow), let request {
            finish(request)
        } else if editingLayout {
            // A malformed layout must never fall back to opening a matching project.
            guard let request = LayoutCommand.request(field.stringValue), let preview = onLayout else {
                updateFooter()
                return
            }
            finish(nil)
            preview(request)
        } else if editingTemporary {
            // A malformed arrangement stays editable and is never sent on as a recall.
            guard let template = QuickLayout.parse(field.stringValue), let preview = onTemporary else {
                updateFooter()
                return
            }
            finish(nil)
            preview(template)
        } else if let request { finish(request) } else { NSSound.beep() }
    }

    @objc private func clicked() {
        if rows.indices.contains(table.clickedRow) { finish(rows[table.clickedRow].project.name) }
    }

    /// Clears the session first, because ordering out also triggers `resignKey`.
    private func finish(_ request: String?) {
        guard let action = onSelect else { return }
        onSelect = nil
        onTemporary = nil
        onLayout = nil
        isDirect = nil
        editingTemporary = false
        editingLayout = false
        focusTask?.cancel()
        focusTask = nil
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        field.stringValue = ""
        items = []
        rows = []
        command = false
        temporaryGrid = nil
        table.reloadData()
        if let request { action(request) }
    }

    func controlTextDidChange(_ obj: Notification) { if onSelect != nil { filter() } }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.insertNewline(_:)): submit()
        case #selector(NSResponder.cancelOperation(_:)): cancel()
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
        default: return false
        }
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableViewSelectionDidChange(_ notification: Notification) { updateFooter() }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = PaletteRow()
        if rows.indices.contains(row) { view.setAccessibilityLabel(spoken(rows[row])) }
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let item = rows[row]
        let name = paletteLabel(item.project.name, size: 15, weight: .semibold)
        name.lineBreakMode = .byTruncatingMiddle
        let titles = NSStackView(views: [name, paletteLabel(item.countLabel, size: 12)])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 2
        titles.setHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let layout = paletteLabel(item.template.name, size: 12, weight: .medium)
        layout.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        layout.setContentHuggingPriority(.required, for: .horizontal)
        let split = item.template.hasIndependentSplits || item.template.rows == 2 || item.template.widths.count > 3
            ? "square.grid.3x2" : item.template.widths.count == 2 ? "rectangle.split.2x1" : "rectangle.split.3x1"
        let content = NSStackView(views: [paletteSymbol(item.project.icon, size: 20, width: 30), titles,
                                          paletteSymbol(split, size: 14, width: 22), layout])
        content.distribution = .fill
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        let cell = NSTableCellView()
        cell.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -14),
            content.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}
