import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let desktop else { return }
        zonePicker.cancel()
        checkPermission()
        menuGeneration &+= 1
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
            option.image = NSImage(systemSymbolName: project.project.symbol, accessibilityDescription: nil)
            option.state = project.id == desktop.active.id ? .on : .off
            option.toolTip = project.countLabel
        }
        if opening {
            menu.addItem(.separator())
            add("Avsluta Reprise", to: menu) { _ in NSApp.terminate(nil) }
            return
        }
        menu.addItem(.separator())
        addLocalWindows(to: menu, windows: windows, front: front, shortcuts: shortcuts)
        addSharing(to: menu, front: front)
        addRestoreMenu(to: menu)
        addAssistantMenu(to: menu)
        addAgentMenu(to: menu)
        addContextSuggestions(to: menu)
        addProfileMenu(to: menu)
        addProfileBinding(to: menu, front: front)
        addCycleMenu(to: menu)
        let edit = submenu("Arbetsytor", in: menu)
        add("Ny arbetsyta…", to: edit) { try $0.editProject(new: true) }.isEnabled = items.count < ProjectBook.maximumProjects
        add("Byt namn på aktiv arbetsyta…", to: edit) { try $0.editProject(new: false) }
        add("Ta bort aktiv arbetsyta…", to: edit) { owner in
            let project = desktop.active
            // Recheck at execution because the menu may show an older catalogue.
            let revision = desktop.revision
            let visit = desktop.visit
            guard desktop.book.projects.count > SettingsProjects.minimum else {
                owner.inform("Reprise behöver minst två arbetsytor.")
                return
            }
            guard owner.prompt("Ta bort \(project.name)?", message: "Endast en arbetsyta utan kopplade fönster kan tas bort. "
                                + "Arbetsytans bibliotek, sparade resurser och inlärda historik försvinner. "
                                + "Eventuella Edge-profiler och deras data blir kvar på datorn.",
                               button: "Ta bort", cancel: true, destructive: true) != nil else { return }
            let raised = try SettingsProjects.apply(
                .remove(project.id),
                to: desktop,
                revision: revision,
                visit: visit
            )
            owner.updateLabel()
            if !raised { owner.inform("Arbetsytan togs bort. Kontrollera fönsterfokus.") }
        }.isEnabled = items.count > SettingsProjects.minimum && !opening
        menu.addItem(.separator())
        if !ManagedWindow.trusted {
            add("Aktivera fönsterstyrning…", to: menu) { $0.explainAccess() }
        } else if !drag.monitoring {
            add("Zoner vid dragning fungerar inte. Öppna menyn igen för ett nytt försök.", to: menu) { _ in }
                .isEnabled = false
        }
        let binding = add("Koppla eller lossa fönster" + shortcuts.suffix(7), to: menu) { owner in
            guard let front else { throw Desktop.Problem.noWindow }
            owner.inform(try owner.desktop.toggleBinding(front))
        }
        binding.isEnabled = front != nil
        binding.toolTip = "Gäller bara den här arbetsytan och sparas direkt. Ett fönster som lossas minimeras. "
            + "Hör fönstret också till en annan arbetsyta finns det kvar där när du lossar det här."
        let automatic = desktop.linksAutomatically
        let toggle = add("Koppla fönster automatiskt", to: menu) { owner in
            owner.setLinksAutomatically(!automatic)
            owner.inform(automatic ? "Fönster kopplas bara när du själv väljer det."
                : "Fönster som du tar fram kopplas till arbetsytan.")
        }
        toggle.state = automatic ? NSControl.StateValue.on : .off
        toggle.toolTip = "Ett fönster som du tar fram och använder en kort stund kopplas till arbetsytan. "
            + "När du byter arbetsyta minimeras alla fönster som inte hör till nästa."
        let unlinks = minimizedLinks.enabled
        let minimizing = add("Koppla loss fönster som minimeras", to: menu) { owner in
            owner.setUnlinksMinimized(!unlinks)
            owner.inform(unlinks ? "Minimerade fönster behåller sin koppling."
                : "Fönster som du minimerar kopplas loss från arbetsytan.")
        }
        minimizing.state = unlinks ? NSControl.StateValue.on : .off
        minimizing.isEnabled = automatic
        minimizing.toolTip = automatic
            ? "Gäller bara den här arbetsytan. Ta fram fönstret här igen för att koppla det, med samma zon."
            : "Kräver att Koppla fönster automatiskt är på."
        addReopenToggle(to: menu)
        let candidate = desktop.pinCandidate(for: front)
        let move = submenu("Flytta kopplat fönster till…", in: menu)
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
                    owner.dial.show(items, active: source, held: false, screen: display, mode: .moveWindow) {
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
                row.image = NSImage(systemSymbolName: destination.project.symbol, accessibilityDescription: nil)
            }
            if move.items.isEmpty { add("Skapa först en annan arbetsyta", to: move) { _ in }.isEnabled = false }
        } else {
            add("Välj ett kopplat fönster utan projektprofil", to: move) { _ in }.isEnabled = false
        }
        add("Öppna projektets Edge-fönster", to: menu) { $0.openBrowser() }
            .isEnabled = !opening && ManagedWindow.trusted
        let edge = add("Återkoppla Edge-fönstret…", to: menu) { owner in
            guard let front else { throw Desktop.Problem.noWindow }
            owner.reviewOpenBrowser(front)
        }
        edge.isEnabled = !opening && ManagedWindow.trusted && front.map(desktop.canRecoverBrowser) == true
        edge.toolTip = "Efter en omstart av Reprise, välj först projektets enda öppna Edge-fönster. Inga länkar skickas."
        add("Nytt Word-dokument…", to: menu) { try $0.newDocument() }
            .isEnabled = !opening && ManagedWindow.trusted
        add("Projektets resurser…", to: menu) { try $0.editResources() }.isEnabled = !opening
        if let front, front.isWordCandidate {
            let manual = desktop.manualGeneration
            let display = displayGeneration
            let remember = add("Kom ihåg öppet Word-dokument…", to: menu) { owner in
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
        let relink = add("Återkoppla öppet Word-dokument…", to: menu) { $0.reviewOpenDocument() }
        relink.isEnabled = !opening && ManagedWindow.trusted && desktop.active.options.resources.document != nil
        relink.toolTip = "Välj först ett dokument under Projektets resurser. Word och dokumentet måste vara öppna."
        addLayouts(to: menu, display: screenBeforeMenu, target: target)
        addPositionMenu(to: menu)
        addLearning(to: menu, display: screenBeforeMenu)
        add("Ångra placering" + shortcuts.suffix(6), to: menu) { _ in try desktop.undoPlacement() }.isEnabled = desktop.canUndo
        add("Visa alla dolda projektfönster", to: menu) { _ in
            if desktop.release() > 0 { throw Desktop.Problem.incomplete }
        }
        menu.addItem(.separator())
        let ai = submenu("Konfigurera med AI", in: menu)
        let display = ConfigurationDisplay.capture(screenBeforeMenu, generation: displayGeneration)
        let export = display.flatMap {
            LayoutPreviewExport(project: desktop.active.id, revision: desktop.revision,
                                visit: desktop.visit, display: $0)
        }
        let copy = add("Kopiera layoutunderlag…", to: ai) { owner in
            guard let export else { throw Desktop.Problem.displayChanged }
            try owner.copyLayoutPreview(export)
        }
        copy.isEnabled = export != nil
        copy.toolTip = export == nil
            ? "Reprise kunde inte bekräfta en skärm för förhandsvisning."
            : "Granska ett exempel för MCP eller kommandoraden med arbetsytans ID och skärmens mått."
        add("Kopiera underlag för aktiv arbetsyta…", to: ai) { try $0.copyConfiguration(.active) }
        add("Granska förslag för aktiv arbetsyta…", to: ai) { try $0.reviewConfiguration(.active, display: display) }
        let all = submenu("Alla arbetsytor", in: ai)
        add("Kopiera underlag för alla…", to: all) { try $0.copyConfiguration(.all) }
        add("Granska förslag för alla…", to: all) { try $0.reviewConfiguration(.all, display: display) }
        ai.addItem(.separator())
        add("Ångra inställningsändring…", to: ai) { owner in
            guard !owner.opening else { throw Desktop.Problem.changed }
            let revision = desktop.revision
            let summary = try ConfigurationReview.summary(from: desktop.book, to: desktop.previewUndo())
            guard owner.prompt("Ångra den senaste inställningsändringen?", message: "Fönster och Edge-profiler lämnas orörda.",
                               button: "Ångra", cancel: true, document: summary) != nil else { return }
            try desktop.undoConfiguration(expected: revision)
            owner.inform("Inställningarna har återställts")
        }.isEnabled = !opening && desktop.canUndoConfiguration
        add("Kortkommandon och hjälp…", to: menu) { $0.help() }
        add("Avsluta Reprise", to: menu) { _ in NSApp.terminate(nil) }
    }

    /// Which windows belong to the active workspace. The front one is named also when it does not.
    private func addLocalWindows(to menu: NSMenu, windows: [LocalWindow<ManagedWindow>], front: ManagedWindow?,
                                 shortcuts: ShortcutGuide) {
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
    }

    func addLaunchers(to menu: NSMenu, shortcuts: ShortcutGuide) {
        add("Visa Krans" + shortcuts.dialSuffix, to: menu) { $0.showDial(held: false) }
            .image = MenuBarMark.make()
        add("Sök arbetsyta…" + shortcuts.searchSuffix, to: menu) { $0.recall() }
            .image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        if !opening {
            let review = add("Granska projekt i Krans…", to: menu) { $0.showDial(held: false, review: true) }
            review.image = NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: nil)
            review.toolTip = "Välj vilka resurser som ska öppnas och om fönster ska ordnas."
            add("Inställningar…", to: menu) { $0.showSettings() }
                .image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        }
        if shortcutLoadFailed && !opening {
            let reload = add("Läs in genvägarna igen", to: menu) { $0.retryShortcuts() }
            reload.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            reload.toolTip = "Genvägarna kunde inte läsas in och är avstängda. Den sparade filen är orörd."
        } else if !shortcuts.unavailable.isEmpty && !opening {
            let count = shortcuts.unavailable.count
            let title = count == 1 ? "Försök aktivera 1 genväg igen" : "Försök aktivera \(count) genvägar igen"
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
                self.inform("Arbetsytan har ändrats. Öppna menyn igen.")
                return
            }
            perform { try command.run(self) }
        }
    }
}
