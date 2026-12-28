import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    /// Call while populating the status menu, with the same front window as the other rows.
    func addSharing(to menu: NSMenu, front: ManagedWindow?) {
        guard let desktop else { return }
        let sharing = submenu("Dela mellan arbetsytor", in: menu)
        func note(_ text: String) { add(text, to: sharing) { _ in }.isEnabled = false }

        if desktop.sharedPlacementFailed {
            note("Zonplaceringen vid senaste bytet kunde inte bekräftas")
            sharing.addItem(.separator())
        }
        guard !opening, let front, let state = desktop.sharing(for: front) else {
            note("Välj ett kopplat fönster för att dela det")
            return
        }
        let source = desktop.active.id
        let projects = desktop.book.projects
        guard state.owner == source else {
            let owner = projects.first { $0.id == state.owner }?.name ?? "en annan arbetsyta"
            guard !state.pinned else { note("Fäst på alla arbetsytor från " + owner); return }
            guard state.workspaces.contains(source) else {
                note("Hör till " + owner + ". Välj Koppla eller lossa fönster för att visa det här också.")
                return
            }
            let here = desktop.active.name
            let row = add("Sluta dela med " + here, to: sharing) { owner in
                owner.drag.cancel()
                owner.inform(try owner.desktop.endSharingHere(front, from: source))
            }
            row.toolTip = front.appName + " · Fönstret lämnas öppet och finns kvar på övriga arbetsytor."
            note("Hör till " + owner + ". Övriga arbetsytor och zoner ändras där.")
            return
        }
        guard !state.pinned else { note("Lossa fästet för att välja arbetsytor"); return }
        guard !state.reserved else { note("Projektets Edge-fönster kan inte delas"); return }
        guard projects.count > 1 else { note("Skapa först en annan arbetsyta"); return }

        for project in projects where project.id != source {
            let shared = state.workspaces.contains(project.id)
            let row = add(project.name, to: sharing) { owner in
                owner.drag.cancel()
                let note = try owner.desktop.setSharing(front, with: project.id, !shared, from: source)
                owner.inform((shared ? "Delas inte längre med " : "Delas nu med ") + project.name + ". " + note)
            }
            row.state = shared ? .on : .off
            row.image = NSImage(systemSymbolName: project.symbol, accessibilityDescription: nil)
            row.toolTip = front.appName + " · Samma fönster visas på de valda arbetsytorna."
        }
        guard !state.workspaces.isEmpty else { return }

        sharing.addItem(.separator())
        let generation = displayGeneration
        let display = desktop.zoneSelection(for: front, generation: generation)?.display
        for project in projects where project.id == source || state.workspaces.contains(project.id) {
            let zones = submenu("Zon på " + project.name, in: sharing)
            let selected = state.zones[project.id]
            func choose(_ title: String, _ zone: SharedZone?, message: String) -> NSMenuItem {
                let row = add(title, to: zones) { owner in
                    guard owner.displayGeneration == generation else { throw Desktop.Problem.displayChanged }
                    let note = try owner.desktop.setSharedZone(zone, for: front, in: project.id, from: source)
                    owner.inform(message + project.name + ". " + note)
                }
                row.state = zone == selected ? .on : .off
                return row
            }
            _ = choose("Behåll fönstrets läge", nil, message: "Ingen vald zon på ")
            zones.addItem(.separator())
            guard let display, let key = display.repriseKey else {
                add("Skärmen kunde inte identifieras", to: zones) { _ in }.isEnabled = false
                continue
            }
            let template = project.template(for: key)
            for (index, label) in Self.zoneLabels(for: template).enumerated() {
                guard let zone = SharedZone(display: key, template: template, index: index) else { continue }
                choose("\(index + 1). \(label)", zone, message: "Zon \(index + 1) används vid nästa byte till ")
                    .toolTip = "Gäller på " + display.localizedName + " så länge layouten är oförändrad."
            }
            if let selected, selected.display != key || selected.template != template {
                zones.addItem(.separator())
                add("Den valda zonen gäller en annan skärm eller layout", to: zones) { _ in }.isEnabled = false
            }
        }
    }
}
