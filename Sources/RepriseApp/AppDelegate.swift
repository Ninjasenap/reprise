import AppKit
import RepriseCore
import RepriseMac

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let dial = DialController()
    private let keys = HotKeys()
    private var item: NSStatusItem!
    private(set) var desktop: Desktop!
    private(set) var failures: [UInt32] = []
    let notice = StatusNotice()
    let palette = ProjectPalette()
    let zonePicker = ZonePickerController()
    var menuGeneration: UInt64 = 0
    let resourceOpening = ResourceOpening()
    var opening: Bool { resourceOpening.id != nil }
    private(set) var displayGeneration: UInt64 = 0
    var modal = false
    var reviewingDialogs = false
    private let directory = URL.applicationSupportDirectory.appendingPathComponent("Reprise", isDirectory: true)
    private(set) lazy var drag = ShiftDrag(modifier: { [weak self] in
        self?.desktop?.active.options.dragModifier ?? .disabled
    }, layout: { [weak self] screen in
        self?.desktop.active.template(for: screen.repriseKey) ?? .preset(.focus)
    }, allowed: { [weak self] window in
        guard let self, !self.modal, !self.dial.visible, !self.palette.visible, !self.zonePicker.active else { return false }
        return self.desktop.allowed(window)
    }, drop: { [weak self] window, placement in
        guard let self, !self.modal, !self.dial.visible, !self.palette.visible, !self.zonePicker.active else { return }
        do { try self.desktop.place(window, in: placement) }
        catch Desktop.Problem.unsupported {
            self.inform("Appen bekräftade inte zonens storlek. Prova en bredare zon.")
        } catch { self.perform { throw error } }
    }, adjusted: { [weak self] window in
        guard let self, !self.modal, !self.opening, !self.dial.visible, !self.palette.visible, !self.zonePicker.active else { return }
        do { try self.desktop.recordAdjustment(window) }
        catch { self.inform("Kunde inte spara den manuella justeringen") }
    })

    #if DEBUG
    // Exercise menu commands against an isolated catalogue without launching the application.
    convenience init(testing desktop: Desktop) {
        self.init()
        self.desktop = desktop
    }
    #endif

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
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = MenuBarMark.make()
        item.autosaveName = "Reprise"
        item.button?.imagePosition = .imageOnly
        item.button?.setAccessibilityLabel("Reprise")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        failures = keys.install { [weak self] id, down in self?.shortcut(id, down: down) }
        updateLabel()
        checkPermission()
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displaysChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        if !CommandLine.arguments.contains("--quiet") { showDial(held: false) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if desktop != nil && !modal && !dial.visible && !palette.visible { showDial(held: false) }
        return true
    }

    func checkPermission() {
        Self.syncDragMonitor(
            trusted: ManagedWindow.trusted,
            monitoring: drag.monitoring,
            start: drag.start,
            stop: drag.stop
        )
    }

    /// Uses the actual monitor state so a failed start is retried on the next check.
    static func syncDragMonitor(trusted: Bool, monitoring: Bool, start: () -> Void, stop: () -> Void) {
        guard trusted != monitoring else { return }
        if trusted { start() } else { stop() }
    }

    @objc private func displaysChanged() {
        displayGeneration &+= 1
        if let id = resourceOpening.id { resourceOpening.cancel(id) }
        zonePicker.cancel()
        palette.cancel()
        notice.hide()
        dial.cancel()
        drag.cancel()
    }

    func currentScreen() -> NSScreen? {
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
        if zonePicker.active {
            zonePicker.cancel()
            if id == 14 || id == 15 { return }
        }
        checkPermission()
        if NSEvent.pressedMouseButtons & 1 != 0 {
            if let layout = Self.quickLayout(id) { _ = drag.latch(layout) }
            return
        }
        if id == 8 || id == 13 {
            recall()
            return
        }
        if id == 1 || id == 2 || id == 9 {
            if !dial.visible { showDial(held: id == 1) }
            else if id != 1 { dial.cancel() }
            return
        }
        guard !dial.visible, !palette.visible else { return }
        perform {
            if let layout = Self.quickLayout(id), let screen = currentScreen() {
                inform(try desktop.arrange(on: screen, template: layout))
                return
            }
            switch id {
            case 15:
                try returnToPrevious()
            case 14:
                guard !opening else { inform("Vänta tills öppningen är klar."); return }
                let input = PlacementInput.capture()
                guard let target = desktop.zoneSelection(for: try desktop.front(), generation: displayGeneration)
                else { throw Desktop.Problem.noWindow }
                try showZonePicker(for: target, input: input)
            case 3:
                guard let target = desktop.zoneSelection(for: try desktop.front(), generation: displayGeneration)
                else { throw Desktop.Problem.noWindow }
                let zone = target.template.widths.count == 3 ? 1 : 0
                try desktop.place(target, zone: zone, generation: displayGeneration)
                inform("Placerat i zon \(zone + 1) · " + target.display.localizedName)
            case 6: try desktop.undoPlacement()
            case 7: try toggleWindowBinding(desktop.front())
            case 12:
                guard let handle = desktop.pinCandidate(for: try desktop.front())?.window else { throw Desktop.Problem.noGroup }
                inform(try desktop.togglePin(handle))
            default: break
            }
        }
    }

    func showDial(held: Bool, review: Bool = false) {
        guard !review || (!held && !opening) else { return }
        zonePicker.cancel()
        palette.cancel()
        drag.cancel()
        notice.hide()
        let display: NSScreen
        if held {
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) else { return }
            display = screen
            desktop.rememberFocus()
        } else {
            guard let screen = desktop.dialScreen() else { return }
            display = screen
        }
        // The dial lists links, not a live audit of every app. Both review and
        // switching refresh the catalogue of windows before acting.
        let items = desktop.items(display: display.repriseKey, refresh: false)
        let active = desktop.active.id
        dial.isBusy = { [weak self] in
            guard let self else { return true }
            return self.opening || self.modal || self.palette.visible
        }
        if review {
            dial.show(items, active: active, held: false, screen: display, mode: .recallProject,
                      onSelect: reviewFromDial(on: display))
        } else {
            let alternative = held || opening ? nil : reviewFromDial(on: display)
            dial.show(items, active: active, held: held, screen: display, onRecall: alternative) { [weak self] id in
                self?.perform { try self?.switchTo(id) }
            }
        }
    }

    func returnToPrevious(expected: UUID? = nil) throws {
        guard let id = try desktop.returnTarget(expected: expected) else {
            inform("Byt arbetsyta en gång för att kunna gå tillbaka.")
            return
        }
        try switchTo(id, announce: true)
    }

    func switchTo(_ id: UUID, announce: Bool = false) throws {
        zonePicker.cancel()
        palette.cancel()
        drag.cancel()
        let timing = SwitchTiming()
        let input = PlacementInput.capture()
        timing.measure(.preparation) { desktop.rememberFocus() }
        let raised = try desktop.select(id, input: input, timing: timing)
        if let pending = resourceOpening.id { resourceOpening.cancel(pending) }
        updateLabel()
        if !raised { inform("Arbetsytan byttes. Kontrollera fönsterfokus.") }
        else if announce { inform("Tillbaka till " + desktop.active.name) }
    }

    var guide: ShortcutGuide { ShortcutGuide(failures: failures) }

    static func statusDescription(project: String, guide: ShortcutGuide) -> String {
        var parts = ["Reprise", project]
        if let dial = guide.dial { parts.append("Krans " + dial) }
        if let search = guide.search { parts.append("Sök " + search) }
        if !guide.unavailable.isEmpty { parts.append("Ej aktiva genvägar \(guide.unavailable.count)") }
        return parts.joined(separator: " · ")
    }

    func updateLabel() {
        notice.hide()
        item?.button?.toolTip = Self.statusDescription(project: desktop.active.name, guide: guide)
        item?.button?.setAccessibilityValue(desktop.active.name)
        item?.button?.setAccessibilityHelp(item?.button?.toolTip)
    }

    func retryShortcuts() {
        guard !failures.isEmpty, !modal, !opening else { return }
        failures = keys.retry { [weak self] id, down in self?.shortcut(id, down: down) }
        updateLabel()
        inform(failures.isEmpty ? "Alla genvägar är aktiva"
               : "Ej aktiva genvägar \(failures.count). Se Kortkommandon och hjälp.")
    }

    func inform(_ message: String) {
        if let button = item?.button { notice.show(message, from: button) }
    }

    func perform(_ action: () throws -> Void) {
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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let desktop else { return .terminateNow }
        guard !modal else { return .terminateCancel }
        if let id = resourceOpening.id { resourceOpening.cancel(id) }
        guard desktop.release() > 0 else { return .terminateNow }
        let quit = prompt("Alla fönster kunde inte visas",
                          message: "Vissa appar kan vara dolda eller ha fönster i Dock. Avbryt för att försöka igen innan kopplingarna avslutas.",
                          button: "Avsluta ändå", cancel: true, destructive: true)
        return quit == nil ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        zonePicker.cancel()
        palette.cancel()
        notice.hide()
        drag.stop()
        keys.uninstall()
        dial.cancel()
        _ = desktop?.release()
    }

    func editProject(new: Bool) throws {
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

    func explainAccess() {
        guard prompt("Styr dina fönster",
                     message: "Du kan använda Krans utan fönsterstyrning. På vissa versioner av macOS heter behörigheten Förbigå skydd för system och appar, på andra Hjälpmedel. Full kontroll ger möjlig åtkomst till alla dina data. Godkänn bara en version du litar på. Öppna sedan menyn igen.",
                     button: "Öppna inställningar", cancel: true) != nil else { return }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
            NSWorkspace.shared.open(url)
        }
    }

    func help() {
        let modifier = desktop.active.options.dragModifier
        let gesture = modifier == .disabled ? "Zoner vid dragning är av." : modifier.guidance
        let hint = failures.isEmpty ? "Välj en arbetsyta i Krans eller sök efter den."
            : "Alla genvägar är inte aktiva. Försök aktivera dem igen i menyraden."
        _ = prompt("Kortkommandon och hjälp", message: hint, button: "OK",
                   document: guide.help(gesture: gesture))
    }
}
