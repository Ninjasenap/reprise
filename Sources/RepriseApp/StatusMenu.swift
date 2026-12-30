import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard desktop != nil else { return }
        zonePicker.cancel()
        checkPermission()
        menuGeneration &+= 1
        fillMenu(menu)
    }

    /// Commands for the work at hand. Everything that is a lasting choice is in the settings.
    ///
    /// The top level holds what is used every day: Krans, search, the workspaces, linking, the windows here and
    /// placing. A row that asks for attention appears above them only while it applies. Everything else is in
    /// **Mer**, so the menu stays as short as the number of workspaces allows.
    func fillMenu(_ menu: NSMenu) {
        guard let desktop else { return }
        menu.removeAllItems()
        // Keep cancellation reachable even when the opening app is slow to answer AX.
        let front = opening ? nil : try? desktop.front()
        let target = desktop.zoneSelection(for: front, generation: displayGeneration)
        let screenBeforeMenu = target?.display ?? NSScreen.main ?? NSScreen.screens.first
        let (items, windows) = desktop.menuSnapshot(display: screenBeforeMenu?.repriseKey, refresh: !opening)
        let shortcuts = guide
        addLaunchers(to: menu, shortcuts: shortcuts)
        if let id = resourceOpening.id {
            let cancelling = resourceOpening.isCancelling
            let row = add(cancelling ? "Avbryter öppningen…" : "Avbryt öppningen", to: menu) { owner in
                if owner.resourceOpening.cancel(id) {
                    owner.inform("Avbryter. Redan skapade dokument och öppnade fönster finns kvar.")
                }
            }
            row.isEnabled = !cancelling
            row.image = NSImage(systemSymbolName: "stop.circle", accessibilityDescription: nil)
        }
        if let previous = desktop.previousProject, let last = items.first(where: { $0.id == previous }) {
            let back = add("Tillbaka till " + last.project.name + shortcuts.suffix(15), to: menu) {
                try $0.returnToPrevious(expected: previous)
            }
            back.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: nil)
        }
        menu.addItem(.separator())
        for project in items {
            let option = add(project.project.name, to: menu) { try $0.switchTo(project.id) }
            option.image = NSImage(systemSymbolName: project.project.icon, accessibilityDescription: nil)
            option.state = project.id == desktop.active.id ? .on : .off
            option.toolTip = project.countLabel
        }
        if opening {
            menu.addItem(.separator())
            add("Avsluta Reprise", to: menu) { _ in NSApp.terminate(nil) }
            return
        }
        menu.addItem(.separator())
        if !ManagedWindow.trusted {
            add("Aktivera fönsterstyrning…", to: menu) { $0.explainAccess() }
        } else if !drag.monitoring {
            add("Zoner vid dragning fungerar inte. Öppna menyn igen för ett nytt försök.", to: menu) { _ in }
                .isEnabled = false
        }
        // These rows exist only while there is something to answer or undo.
        addAssistantRows(to: menu)
        addContextSuggestions(to: menu)
        addLearningSuggestion(to: menu, display: screenBeforeMenu)
        let binding = add("Koppla eller lossa fönster" + shortcuts.suffix(7), to: menu) { owner in
            guard let front else { throw Desktop.Problem.noWindow }
            try owner.toggleLink(of: front)
        }
        binding.isEnabled = front != nil
        binding.toolTip = "Gäller bara den här arbetsytan och sparas direkt. Är fönstret redan kopplat lossar du det med "
            + "två val inom tre sekunder. Det minimeras då. "
            + "Hör fönstret också till en annan arbetsyta finns det kvar där när du lossar det här."
        addLocalWindows(to: menu, items: items, windows: windows, front: front, shortcuts: shortcuts)
        addPlacement(to: menu, display: screenBeforeMenu, target: target)
        addMore(to: menu, front: front)
        menu.addItem(.separator())
        add("Inställningar…", to: menu) { $0.showSettings() }
            .image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        add("Kortkommandon och hjälp…", to: menu) { $0.help() }
        addFirstRun(to: menu)
        add("Avsluta Reprise", to: menu) { _ in NSApp.terminate(nil) }
    }

    /// What is not used every day: what the workspace opens, the plan exchanged with an assistant by hand, the way
    /// out when windows are still hidden, and the facts about the app.
    private func addMore(to menu: NSMenu, front: ManagedWindow?) {
        let more = submenu("Mer", in: menu)
        addProjectContent(to: more, front: front)
        more.addItem(.separator())
        addAgentMenu(to: more)
        more.addItem(.separator())
        add("Visa alla dolda fönster", to: more) { owner in
            if owner.desktop.release() > 0 { throw Desktop.Problem.incomplete }
        }
        more.addItem(.separator())
        add("Om Reprise", to: more) { $0.showAbout() }
    }

    /// Which windows belong to the active workspace. The front one is named also when it does not.
    private func addLocalWindows(to menu: NSMenu, items: [DialItem], windows: [LocalWindow<ManagedWindow>],
                                 front: ManagedWindow?, shortcuts: ShortcutGuide) {
        let local = submenu("Fönster här" + (windows.isEmpty ? "" : " (\(windows.count))"), in: menu)
        if windows.isEmpty { add("Inga kopplade fönster", to: local) { _ in }.isEnabled = false }
        for window in windows {
            let row = add(window.label, to: local) { try $0.desktop.focus(window.handle) }
            row.image = NSImage(systemSymbolName: window.symbol, accessibilityDescription: nil)
        }
        if let front, !windows.contains(where: { $0.handle === front }) {
            let row = add("Inte kopplat här: \(front.appName), främsta fönstret", to: local) { _ in }
            row.image = NSImage(systemSymbolName: "macwindow.badge.plus", accessibilityDescription: nil)
            row.isEnabled = false
        }
        local.addItem(.separator())
        let candidate = desktop.pinCandidate(for: front)
        if let candidate {
            let title = candidate.pinned ? "Lossa fästet" : "Fäst på alla arbetsytor"
            add(title + shortcuts.suffix(12), to: local) { owner in
                owner.inform(try owner.desktop.togglePin(candidate.window), .done)
            }
            if !candidate.pinned {
                add("Stäng främsta fönstret i " + candidate.window.appName, to: local) {
                    try $0.desktop.requestClose(candidate.window)
                }
            }
        } else {
            add("Välj ett kopplat fönster för att fästa det", to: local) { _ in }.isEnabled = false
        }
        addSharing(to: local, front: front)
        addMove(to: local, items: items, front: front)
        local.addItem(.separator())
        addCycleMenu(to: local)
    }

    private func addMove(to local: NSMenu, items: [DialItem], front: ManagedWindow?) {
        guard let desktop else { return }
        let candidate = desktop.pinCandidate(for: front)
        let move = submenu("Flytta kopplat fönster till…", in: local)
        if let candidate, !candidate.pinned {
            let current = candidate.window
            let source = desktop.active.id
            if items.count > 1 {
                add("Välj i Krans…", to: move) { owner in
                    guard current.stillFocused(), let display = owner.currentScreen() else {
                        throw Desktop.Problem.noWindow
                    }
                    owner.drag.cancel()
                    owner.palette.cancel()
                    owner.dial.show(owner.desktop.dialItems(items), active: source, held: false, screen: display, mode: .moveWindow) {
                        [weak owner] target in
                        guard let owner else { return }
                        owner.perform {
                            let note = try owner.desktop.move(current, from: source, to: target)
                            owner.inform("Flyttat till " + (items.first { $0.id == target }?.project.name ?? "arbetsytan")
                                + ". " + note)
                        }
                    }
                }
                move.addItem(.separator())
            }
            for destination in items where destination.id != source {
                let row = add(destination.project.name, to: move) { owner in
                    owner.drag.cancel()
                    let note = try desktop.move(current, from: source, to: destination.id)
                    owner.inform("Flyttat till " + destination.project.name + ". " + note)
                }
                row.toolTip = current.appName + " · Du stannar på " + desktop.active.name
                row.image = NSImage(systemSymbolName: destination.project.icon, accessibilityDescription: nil)
            }
            if move.items.isEmpty { add("Skapa först en annan arbetsyta", to: move) { _ in }.isEnabled = false }
        } else {
            // A pinned window is already everywhere. A workspace's own Edge window gives no candidate at all.
            let hint = candidate == nil ? "Välj ett kopplat fönster som inte är arbetsytans eget Edge-fönster"
                : "Lossa fästet för att flytta fönstret"
            add(hint, to: move) { _ in }.isEnabled = false
        }
    }

    /// Opens and reconnects what the active workspace contains. What it contains is chosen in the settings.
    private func addProjectContent(to section: NSMenu, front: ManagedWindow?) {
        let review = add("Granska arbetsyta i Krans…", to: section) { $0.showDial(held: false, review: true) }
        review.image = NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: nil)
        review.toolTip = "Välj vilka resurser som ska öppnas och om fönster ska ordnas."
        section.addItem(.separator())
        add("Öppna arbetsytans eget Edge-fönster", to: section) { $0.openBrowser() }
            .isEnabled = !opening && ManagedWindow.trusted
        let edge = add("Återkoppla Edge-fönstret…", to: section) { owner in
            guard let front else { throw Desktop.Problem.noWindow }
            owner.reviewOpenBrowser(front)
        }
        edge.isEnabled = !opening && ManagedWindow.trusted && front.map(desktop.canRecoverBrowser) == true
        edge.toolTip = "Efter en omstart av Reprise, välj först det enda öppna fönstret i arbetsytans eget Edge. Inga länkar skickas."
        add("Nytt Word-dokument…", to: section) { try $0.newDocument() }
            .isEnabled = !opening && ManagedWindow.trusted
        if let front, front.isWordCandidate {
            let manual = desktop.manualGeneration
            let display = displayGeneration
            let remember = add("Kom ihåg öppet Word-dokument…", to: section) { owner in
                guard owner.desktop.manualGeneration == manual, owner.displayGeneration == display else {
                    throw Desktop.Problem.changed
                }
                try owner.rememberLinkedWord(front)
            }
            remember.isEnabled = ManagedWindow.trusted && desktop.canRememberWord(front)
            remember.toolTip = remember.isEnabled
                ? "Granska sökvägen och spara den i den aktiva arbetsytan."
                : "Koppla först Word-fönstret till den aktiva arbetsytan. Fönstret får inte vara fäst."
        }
        let relink = add("Återkoppla öppet Word-dokument…", to: section) { $0.reviewOpenDocument() }
        relink.isEnabled = !opening && ManagedWindow.trusted && desktop.active.options.resources.document != nil
        relink.toolTip = "Välj först ett dokument under \(ResourcesEditor.title) i Inställningar › Arbetsytor. Word och dokumentet måste vara öppna."
    }

    func addLaunchers(to menu: NSMenu, shortcuts: ShortcutGuide) {
        add("Visa Krans" + shortcuts.dialSuffix, to: menu) { $0.showDial(held: false) }
            .image = MenuBarMark.make()
        add("Sök arbetsyta…" + shortcuts.searchSuffix, to: menu) { $0.recall() }
            .image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        if shortcutLoadFailed && !opening {
            let reload = add("Läs in kortkommandona igen", to: menu) { $0.retryShortcuts() }
            reload.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            reload.toolTip = "De sparade kortkommandona kunde inte läsas in. De förvalda gäller så länge. Den sparade filen är orörd."
        } else if !shortcuts.unavailable.isEmpty && !opening {
            let count = shortcuts.unavailable.count
            let title = count == 1 ? "Försök aktivera 1 kortkommando igen" : "Försök aktivera \(count) kortkommandon igen"
            let retry = add(title, to: menu) { $0.retryShortcuts() }
            retry.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
            retry.toolTip = "Ej aktiva · " + shortcuts.unavailable.joined(separator: ", ")
        }
    }

    // A restore changes the revision, which would invalidate every open menu command.
    func menuWillOpen(_ menu: NSMenu) { menuOpen = true }

    // AppKit still owns menu tracking during this callback. Release captured
    // handles on a later turn unless another opening already replaced the items.
    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        let generation = menuGeneration
        DispatchQueue.main.async { [weak self, weak menu] in
            guard self?.menuGeneration == generation else { return }
            menu?.removeAllItems()
        }
    }

    @discardableResult
    func add(_ title: String, to menu: NSMenu,
                     _ action: @escaping (AppDelegate) throws -> Void) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
        row.target = self
        row.representedObject = MenuCommand(visit: desktop.visit, revision: desktop.revision, run: action)
        menu.addItem(row)
        return row
    }

    func submenu(_ title: String, in menu: NSMenu) -> NSMenu {
        let child = NSMenu(title: title)
        child.autoenablesItems = false
        let row = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        row.submenu = child
        menu.addItem(row)
        return child
    }

    private struct MenuCommand {
        let visit: UUID
        let revision: Int64
        let run: (AppDelegate) throws -> Void
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard !modal, let command = sender.representedObject as? MenuCommand else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.modal else { return }
            guard self.desktop.visit == command.visit, self.desktop.revision == command.revision else {
                self.inform("Arbetsytan har ändrats. Öppna menyn igen.", .failure)
                return
            }
            perform { try command.run(self) }
        }
    }
}
