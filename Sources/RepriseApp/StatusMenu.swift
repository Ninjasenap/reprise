import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let desktop else { return }
        checkPermission()
        menu.removeAllItems()
        screenBeforeMenu = currentScreen()
        let items = desktop.items(display: screenBeforeMenu?.repriseKey)
        let shortcut = failures.contains(9) ? (failures.contains(2) ? "" : "    Hyper + K") : "    ⌃⌘K"
        add("Visa Krans" + shortcut, to: menu) { $0.showDial(held: false) }
            .image = NSImage(systemSymbolName: "circle.hexagongrid", accessibilityDescription: nil)
        let search = failures.contains(8) ? (failures.contains(13) ? "" : "    Hyper + F") : "    Hyper + E"
        add("Sök arbetsyta…" + search, to: menu) { $0.recall() }
            .image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        if let previous = desktop.previousProject, let last = items.first(where: { $0.id == previous }) {
            add("Tillbaka till " + last.project.name, to: menu) { try $0.switchTo(previous) }
        }
        menu.addItem(.separator())
        for project in items {
            let option = add(project.project.name, to: menu) { try $0.switchTo(project.id) }
            option.image = NSImage(systemSymbolName: project.project.symbol, accessibilityDescription: nil)
            option.state = project.id == desktop.active.id ? .on : .off
            option.toolTip = project.countLabel
        }
        let edit = submenu("Arbetsytor", in: menu)
        add("Ny arbetsyta…", to: edit) { try $0.editProject(new: true) }.isEnabled = items.count < ProjectBook.maximumProjects
        add("Byt namn på aktiv arbetsyta…", to: edit) { try $0.editProject(new: false) }
        add("Ta bort aktiv arbetsyta…", to: edit) { owner in
            let project = desktop.active
            guard owner.prompt("Ta bort \(project.name)?", message: "Endast en arbetsyta utan kopplade fönster kan tas bort. Eventuella Edge-profiler och deras data blir kvar på datorn.",
                               button: "Ta bort", cancel: true, destructive: true) != nil else { return }
            let raised = try desktop.removeActive(expected: project.id)
            owner.updateLabel()
            if !raised { owner.inform("Arbetsytan togs bort. Kontrollera fönsterfokus.") }
        }.isEnabled = items.count > 1 && !opening
        menu.addItem(.separator())
        if !ManagedWindow.trusted {
            add("Aktivera fönsterstyrning…", to: menu) { $0.explainAccess() }
        }
        add("Koppla eller lossa fönster    Hyper + W", to: menu) { $0.inform(try desktop.toggleBinding()) }
        let local = submenu("Fönster här", in: menu)
        let windows = desktop.localWindows()
        if windows.isEmpty { add("Inga kopplade fönster", to: local) { _ in }.isEnabled = false }
        for window in windows {
            add(window.label, to: local) { try $0.desktop.focus(window.handle) }
        }
        local.addItem(.separator())
        if let candidate = desktop.pinCandidate() {
            let title = candidate.pinned ? "Lossa fästet" : "Fäst på alla arbetsytor"
            add(title + "    Hyper + P", to: local) { owner in
                owner.inform(try owner.desktop.togglePin(candidate.window))
            }
            if !candidate.pinned {
                add("Stäng främsta fönstret i " + candidate.window.appName, to: local) {
                    try $0.desktop.requestClose(candidate.window)
                }
            }
        } else {
            add("Välj ett kopplat fönster för att fästa det", to: local) { _ in }.isEnabled = false
        }
        let move = submenu("Flytta kopplat fönster till…", in: menu)
        if let current = desktop.moveCandidate() {
            let source = desktop.active.id
            if items.count > 1 {
                add("Välj i Krans…", to: move) { owner in
                    guard current.stillFocused(), let display = owner.currentScreen() else {
                        throw Desktop.Problem.noWindow
                    }
                    owner.drag.cancel()
                    owner.palette.cancel()
                    owner.dial.show(items, active: source, held: false, screen: display, mode: .moveWindow) {
                        [weak owner] target in
                        guard let owner else { return }
                        owner.perform {
                            try owner.desktop.move(current, from: source, to: target)
                            owner.inform("Flyttat till " + (items.first { $0.id == target }?.project.name ?? "arbetsytan"))
                        }
                    }
                }
                move.addItem(.separator())
            }
            for destination in items where destination.id != source {
                let row = add(destination.project.name, to: move) { owner in
                    owner.drag.cancel()
                    try desktop.move(current, from: source, to: destination.id)
                    owner.inform("Flyttat till " + destination.project.name)
                }
                row.toolTip = current.appName + " · Du stannar på " + desktop.active.name
                row.image = NSImage(systemSymbolName: destination.project.symbol, accessibilityDescription: nil)
            }
            if move.items.isEmpty { add("Skapa först en annan arbetsyta", to: move) { _ in }.isEnabled = false }
        } else {
            add("Välj ett kopplat fönster utan projektprofil", to: move) { _ in }.isEnabled = false
        }
        add("Öppna projektets Edge-fönster", to: menu) { $0.openBrowser() }
            .isEnabled = !opening && ManagedWindow.trusted
        add("Nytt Word-dokument…", to: menu) { try $0.newDocument() }
            .isEnabled = !opening && ManagedWindow.trusted
        add("Projektets resurser…", to: menu) { try $0.editResources() }.isEnabled = !opening
        addLayouts(to: menu, display: screenBeforeMenu)
        addLearning(to: menu, display: screenBeforeMenu)
        add("Ångra placering        Hyper + Z", to: menu) { _ in try desktop.undoPlacement() }.isEnabled = desktop.canUndo
        add("Visa alla dolda projektfönster", to: menu) { _ in
            if desktop.release() > 0 { throw Desktop.Problem.incomplete }
        }
        menu.addItem(.separator())
        let ai = submenu("Konfigurera med AI", in: menu)
        add("Kopiera underlag…", to: ai) { try $0.copyConfiguration() }
        add("Granska förslag…", to: ai) { try $0.reviewConfiguration() }.isEnabled = !opening
        add("Ångra AI-ändring…", to: ai) { owner in
            guard !owner.opening else { throw Desktop.Problem.changed }
            let revision = desktop.revision
            let summary = try ConfigurationReview.summary(from: desktop.book, to: desktop.previewUndo())
            guard owner.prompt("Ångra AI-ändringen?", message: "Fönster och Edge-profiler lämnas orörda.",
                               button: "Ångra", cancel: true, document: summary) != nil else { return }
            try desktop.undoConfiguration(expected: revision)
            owner.inform("Inställningarna har återställts")
        }.isEnabled = !opening && desktop.canUndoConfiguration
        add("Kortkommandon och hjälp…", to: menu) { $0.help() }
        add("Avsluta Reprise", to: menu) { _ in NSApp.terminate(nil) }
    }

    @discardableResult
    func add(_ title: String, to menu: NSMenu,
                     _ action: @escaping (AppDelegate) throws -> Void) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
        row.target = self
        row.representedObject = MenuCommand(action)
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
        let run: (AppDelegate) throws -> Void
        init(_ run: @escaping (AppDelegate) throws -> Void) { self.run = run }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard !modal, let command = sender.representedObject as? MenuCommand else { return }
        let expected = desktop.active.id
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.modal, self.desktop.active.id == expected else { return }
            perform { try command.run(self) }
        }
    }
}
