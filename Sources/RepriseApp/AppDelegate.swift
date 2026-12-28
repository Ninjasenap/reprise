import AppKit
import RepriseCore
import RepriseMac

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let dial = DialController()
    private let keys = HotKeys()
    private var item: NSStatusItem!
    private var desktop: Desktop!
    private var failures: [UInt32] = []
    private var toast: Task<Void, Never>?
    private var screenBeforeMenu: NSScreen?
    private var opening = false
    private var monitoring = false
    private var modal = false
    private var priorApplication: NSRunningApplication?
    private let directory = URL.applicationSupportDirectory.appendingPathComponent("Reprise", isDirectory: true)
    private lazy var drag = ShiftDrag(layout: { [weak self] in self?.desktop.active.layout ?? .focus },
                                      allowed: { [weak self] window in
        guard let self, !self.modal, !self.dial.visible else { return false }
        return self.desktop.allowed(window)
    },
                                      drop: { [weak self] window, placement in
        guard let self, !self.modal, !self.dial.visible else { return }
        self.perform { try self.desktop.place(window, in: placement) }
    })

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { desktop = try Desktop(directory: directory) }
        catch {
            _ = prompt("Det gick inte att öppna projektlistan.",
                       message: "Stäng andra kopior av Reprise och försök igen. Om felet kvarstår, behåll hela mappen Reprise i Bibliotek/Application Support, inklusive eventuella journalfiler. Ingen reservlista har lästs in.",
                       button: "Avsluta")
            NSApp.terminate(nil)
            return
        }
        editMenu()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "circle.hexagongrid", accessibilityDescription: "Reprise")
        item.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        updateLabel()
        failures = keys.install { [weak self] id, down in self?.shortcut(id, down: down) }
        checkPermission()
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displaysChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        if !CommandLine.arguments.contains("--quiet") { showDial(held: false) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if desktop != nil && !modal && !dial.visible { showDial(held: false) }
        return true
    }

    private func checkPermission() {
        let trusted = ManagedWindow.trusted
        if trusted != monitoring {
            if trusted { drag.start() } else { drag.stop() }
            monitoring = trusted
        }
    }

    @objc private func displaysChanged() {
        dial.cancel()
        drag.cancel()
    }

    private func currentScreen() -> NSScreen? {
        if let frame = try? desktop.front().frame(),
           let display = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }) {
            return display
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func shortcut(_ id: UInt32, down: Bool) {
        guard desktop != nil, !modal else { return }
        guard down else {
            if id == 1 { dial.release() }
            return
        }
        checkPermission()
        if NSEvent.pressedMouseButtons & 1 != 0 {
            if id == 4 || id == 5 { _ = drag.latch(id == 4 ? .halves : .focus) }
            return
        }
        if id == 1 || id == 2 {
            if !dial.visible { showDial(held: id == 1) }
            else if id == 2 { dial.cancel() }
            return
        }
        guard !dial.visible else { return }
        perform {
            switch id {
            case 3: try desktop.placeFront(zone: desktop.active.layout == .halves ? 0 : 1)
            case 4, 5:
                if let screen = currentScreen() { try desktop.arrange(on: screen, layout: id == 4 ? .halves : .focus) }
            case 6: try desktop.undoPlacement()
            case 7: inform(try desktop.toggleBinding())
            case 8: try recall()
            default: break
            }
        }
    }

    private func showDial(held: Bool) {
        let mouseScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let display = held ? mouseScreen : currentScreen() else { return }
        desktop.rememberFocus()
        dial.show(desktop.items(), active: desktop.active.id, held: held, screen: display) { [weak self] id in
            self?.perform { try self?.switchTo(id) }
        }
    }

    private func switchTo(_ id: UUID) throws {
        drag.cancel()
        desktop.rememberFocus()
        let raised = try desktop.select(id)
        updateLabel()
        if !raised { inform("Arbetsytan byttes. Kontrollera fönsterfokus.") }
    }

    private func updateLabel() {
        toast?.cancel()
        let name = desktop.active.name
        item.button?.title = " " + (name.count > 16 ? String(name.prefix(14)) + "…" : name)
        item.button?.toolTip = "Reprise · " + name
    }

    private func inform(_ message: String) {
        toast?.cancel()
        item.button?.title = " " + message
        item.button?.toolTip = message
        if let button = item.button {
            NSAccessibility.post(element: button, notification: .announcementRequested, userInfo: [
                .announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue
            ])
        }
        toast = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.updateLabel()
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() }
        catch {
            updateLabel()
            let detail: String
            if error as? ProjectBook.Failure == .invalidLocation {
                detail = "Reprise kunde inte bekräfta sparningen. Kontrollera projektlistan efter omstart innan du försöker igen. Behåll databas och journalfiler tillsammans."
            } else if error is ProjectBook.Failure {
                detail = "Välj ett unikt namn med 1 till 40 tecken. Du kan ha upp till 12 arbetsytor."
            } else if error is Desktop.Problem || error is LocalizedError {
                detail = error.localizedDescription
            } else {
                detail = "Kontrollera fönstren i Dock och behörigheten för fönsterstyrning."
            }
            _ = prompt("Reprise kunde inte slutföra åtgärden", message: detail, button: "OK")
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let desktop else { return }
        checkPermission()
        menu.removeAllItems()
        screenBeforeMenu = currentScreen()
        let items = desktop.items()
        add("Visa Krans                 Hyper + K", to: menu) { $0.showDial(held: false) }
        add("Ta fram projekt…       Hyper + E", to: menu) { try $0.recall() }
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
                               button: "Ta bort", cancel: true) != nil else { return }
            let raised = try desktop.removeActive(expected: project.id)
            owner.updateLabel()
            if !raised { owner.inform("Arbetsytan togs bort. Kontrollera fönsterfokus.") }
        }.isEnabled = items.count > 1 && !opening
        menu.addItem(.separator())
        if !ManagedWindow.trusted {
            add("Aktivera fönsterstyrning…", to: menu) { $0.explainAccess() }
        }
        add("Koppla eller lossa fönster    Hyper + W", to: menu) { $0.inform(try desktop.toggleBinding()) }
        let move = submenu("Flytta kopplat fönster till…", in: menu)
        if let current = desktop.moveCandidate() {
            let source = desktop.active.id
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
        let layout = submenu("Standardlayout", in: menu)
        for option in [ZoneLayout.focus, .thirds, .halves] {
            let row = add(option.label, to: layout) { _ in
                let id = desktop.active.id
                try desktop.edit { try $0.setLayout(option, for: id) }
            }
            row.state = desktop.active.layout == option ? .on : .off
        }
        let place = submenu("Placera aktivt fönster", in: menu)
        let labels = desktop.active.layout == .halves ? ["Vänster", "Höger"] : ["Vänster", "Mitten", "Höger"]
        for (index, label) in labels.enumerated() {
            add(label, to: place) { owner in
                try desktop.placeFront(zone: index)
                owner.inform("Zon \(index+1) · \(label)")
            }
        }
        add("Ordna kopplade fönster", to: menu) { owner in
            if let screen = owner.screenBeforeMenu { try desktop.arrange(on: screen, layout: desktop.active.layout) }
        }
        add("Ångra placering        Hyper + Z", to: menu) { _ in try desktop.undoPlacement() }.isEnabled = desktop.canUndo
        add("Visa alla minimerade projektfönster", to: menu) { _ in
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
    private func add(_ title: String, to menu: NSMenu,
                     _ action: @escaping (AppDelegate) throws -> Void) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
        row.target = self
        row.representedObject = MenuCommand(action)
        menu.addItem(row)
        return row
    }

    private func submenu(_ title: String, in menu: NSMenu) -> NSMenu {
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

    func applicationWillTerminate(_ notification: Notification) {
        drag.stop()
        keys.uninstall()
        dial.cancel()
        _ = desktop?.release()
    }

    private func openBrowser() {
        guard !opening, !modal else { return }
        let id = desktop.active.id
        guard prompt("Öppna Edge för \(desktop.active.name)?",
                     message: "Edge sparar historik, inloggningar och andra webbdata i en egen profilmapp. Den finns kvar när arbetsytan tas bort. En separat profil garanterar inte ett separat konto.",
                     button: "Öppna Edge", cancel: true) != nil, desktop.active.id == id else { return }
        opening = true
        Task { [weak self] in
            guard let self else { return }
            defer { opening = false }
            do {
                let window = try await desktop.browser.open(project: id)
                guard !modal, !dial.visible, desktop.active.id == id else {
                    inform("Arbetsytan ändrades. Kontrollera Edge.")
                    return
                }
                try desktop.bindProjectWindow(window, to: id)
                inform("Edge · " + desktop.active.name)
            } catch {
                if modal || dial.visible { inform("Kontrollera Edge i Dock") }
                else { _ = prompt("Kontrollera Edge", message: error.localizedDescription, button: "OK") }
            }
        }
    }

    private func editProject(new: Bool) throws {
        let active = desktop.active.id
        let name = prompt(new ? "Ny arbetsyta" : "Byt namn", message: "Välj ett namn med högst 40 tecken.",
                          initial: new ? "" : desktop.active.name, button: "Spara", cancel: true)
        guard let name else { return }
        guard desktop.active.id == active else { throw Desktop.Problem.changed }
        try desktop.edit {
            if new { _ = try $0.create(name) }
            else { try $0.rename(active, to: name) }
        }
        updateLabel()
    }

    private func explainAccess() {
        guard prompt("Styr dina fönster",
                     message: "Du kan använda Krans utan fönsterstyrning. På vissa versioner av macOS heter behörigheten Förbigå skydd för system och appar, på andra Hjälpmedel. Full kontroll ger möjlig åtkomst till alla dina data. Godkänn bara en version du litar på. Öppna sedan menyn igen.",
                     button: "Öppna inställningar", cancel: true) != nil else { return }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
            NSWorkspace.shared.open(url)
        }
    }

    private func help() {
        var message = """
        Hyper är ⌃ ⌥ ⇧ ⌘ tillsammans.

        D  Håll ned, peka och släpp för att byta.
        K  Öppna Krans. Välj med pilar och Retur.
        W  Koppla eller lossa det främsta fönstret.
        Flytta ett kopplat fönster i menyn. Du stannar kvar på samma arbetsyta.
        E  Ta fram ett projekt med namn.
        1  Placera i mitten eller första halvan.
        2  Ordna i halvor.
        3  Ordna i 30 / 40 / 30.
        Z  Ångra den senaste placeringen.

        Dra ett fönster och håll Skift för att placera det i en zon. Escape avbryter. Kopplade fönster minimeras i Dock vid byte. Kopplingarna gäller tills du avslutar Reprise.
        """
        if !failures.isEmpty {
            let names = ["D", "K", "1", "2", "3", "Z", "W", "E"]
            message += "\n\nUpptagna genvägar · " + failures.map { names[Int($0)-1] }.joined(separator: ", ")
        }
        _ = prompt("Reprise", message: message, button: "OK")
    }

    private func recall() throws {
        desktop.rememberFocus()
        let screen = currentScreen()
        guard let request = prompt("Ta fram projekt", message: "Skriv namnet, till exempel Studio eller Studio halvor.",
                                   initial: "", button: "Förhandsvisa", cancel: true) else { return }
        guard let plan = LocalRecall.parse(request, in: desktop.book),
              let target = desktop.items().first(where: { $0.id == plan.target }) else {
            _ = prompt("Okänd eller tvetydig arbetsyta", message: "Välj arbetsytan i Krans.", button: "OK")
            return
        }
        let placement = plan.layout.map { "Ordna på aktuell skärm · " + $0.label } ?? "Behåll fönstrens placering"
        let list = target.apps.isEmpty ? "Inga kopplade fönster" : target.apps.joined(separator: ", ")
        guard prompt(target.project.name, message: list + "\n\n" + placement, button: "Byt arbetsyta",
                     cancel: true) != nil else { return }
        try switchTo(target.id)
        if let layout = plan.layout, let screen, !target.apps.isEmpty {
            try desktop.arrange(on: screen, layout: layout)
        }
    }

    private func copyConfiguration() throws {
        let text = try ConfigurationReview.prompt(desktop.book, revision: desktop.revision)
        guard prompt("Kopiera underlag till urklipp?",
                     message: "Alla arbetsytors namn, ID:n och layouter följer med. Urklippshistorik och andra enheter kan spara texten. Klistra bara in den hos en AI som du vill dela uppgifterna med.",
                     button: "Kopiera", cancel: true, document: text) != nil else { return }
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(text, forType: .string) else { throw Desktop.Problem.clipboard }
        inform("Kopierat · Lägg till din fråga hos din AI")
    }

    private func reviewConfiguration() throws {
        guard !opening, let input = prompt("Granska AI-förslag",
                    message: "Klistra in enbart JSON från din AI. Nästa steg visar vad som skulle ändras.",
                    button: "Förhandsvisa", cancel: true, document: "", editable: true) else { return }
        guard input.utf8.count <= ConfigurationSchema.maxBytes else { throw Desktop.Problem.invalidProposal }
        let plan = try desktop.previewConfiguration(Data(input.utf8))
        guard prompt("Tillämpa ändringarna?",
                     message: "Fönster och Edge-profiler lämnas orörda. Du kan ångra tills du ändrar inställningarna, byter arbetsyta eller avslutar Reprise.",
                     button: "Tillämpa", cancel: true,
                     document: ConfigurationReview.summary(plan)) != nil else { return }
        guard !opening else { throw Desktop.Problem.changed }
        try desktop.applyConfiguration(plan)
        inform("Inställningarna har sparats")
    }

    private func editMenu() {
        let bar = NSMenu()
        let edit = submenu("Redigera", in: bar)
        for (label, selector, key) in [("Klipp ut", "cut:", "x"), ("Kopiera", "copy:", "c"),
                                       ("Klistra in", "paste:", "v"), ("Markera allt", "selectAll:", "a")] {
            edit.addItem(withTitle: label, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        NSApp.mainMenu = bar
    }

    private func prompt(_ title: String, message: String, initial: String? = nil, button: String,
                        cancel: Bool = false, document: String? = nil, editable: Bool = false) -> String? {
        guard !modal else { return nil }
        drag.cancel()
        if let app = NSWorkspace.shared.frontmostApplication, app != .current {
            priorApplication = app
        }
        modal = true
        defer {
            modal = false
            if NSRunningApplication.current.isActive {
                priorApplication?.activate(from: .current, options: [])
            }
        }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        if cancel { alert.addButton(withTitle: "Avbryt") }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 25))
        if let initial {
            field.stringValue = initial
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
        }
        var text: NSTextView?
        if let document {
            let scroll = NSTextView.scrollableTextView()
            scroll.frame = NSRect(x: 0, y: 0, width: 440, height: 236)
            guard let view = scroll.documentView as? NSTextView else { return nil }
            view.isRichText = false
            view.importsGraphics = false
            view.isAutomaticQuoteSubstitutionEnabled = false
            view.isAutomaticDashSubstitutionEnabled = false
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isAutomaticTextReplacementEnabled = false
            view.isContinuousSpellCheckingEnabled = false
            view.isEditable = editable
            view.isSelectable = true
            view.font = editable ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 14)
            view.textContainerInset = NSSize(width: 8, height: 8)
            view.string = document
            view.setAccessibilityLabel(title)
            scroll.hasVerticalScroller = true
            alert.accessoryView = scroll
            alert.window.initialFirstResponder = view
            // A pasted return or an accidental keystroke must never approve an edit or export.
            alert.window.defaultButtonCell = nil
            alert.buttons.first?.keyEquivalent = ""
            text = view
        }
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return text?.string ?? field.stringValue
    }
}
