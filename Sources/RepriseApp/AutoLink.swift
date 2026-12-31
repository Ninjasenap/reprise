import Foundation
import RepriseCore
import RepriseMac

/// Except for `forgotten`, the live change has already happened when these are thrown. The text must say so.
enum AutoLinkFailure: String, LocalizedError {
    case forgotten = "Den sparade kopplingen togs bort under kontrollen och återskapades inte."
    case notRemoved = "Fönstret är losskopplat, men den sparade kopplingen kunde inte ändras. Appen kan kopplas igen när Reprise har startats om. Granska Sparade fönsterkopplingar i inställningarna."
    case notUpdated = "Ändringen gäller nu, men kunde inte sparas. Granska Sparade fönsterkopplingar i inställningarna."
    var errorDescription: String? { rawValue }
}

/// Why a link lasts only until Reprise quits.
enum LinkRefusal: Equatable {
    case pinned, reserved, unsupported, location, ended, signature

    var text: String {
        switch self {
        case .pinned: "Fönstret är fäst på alla arbetsytor"
        case .reserved: "Arbetsytans eget Edge-fönster kopplas på nytt med Återkoppla Edge-fönstret"
        case .unsupported: "Appen kan inte identifieras eller är en bakgrundsapp"
        case .location: "Appen ligger inte i en mapp för program"
        case .ended: "Fönstret är inte längre kopplat"
        case .signature: "Appens signatur kunde inte bekräftas"
        }
    }

    /// A link names an app, so the number and state of its windows do not matter here. The signature check
    /// follows separately.
    static func check(pinned: Bool, reserved: Bool, bundleID: String?, regular: Bool,
                      standardLocation: Bool) -> LinkRefusal? {
        guard !pinned else { return .pinned }
        guard !reserved else { return .reserved }
        guard regular, let bundleID, LinkPolicy.allows(bundleID) else { return .unsupported }
        return standardLocation ? nil : .location
    }
}

/// Saved links that follow what the user does with live windows. Reads no window or process.
/// A link names an app, so several windows are saved as the union of their workspaces.
@MainActor
struct AutoLink {
    let store: DurableStore

    func rule(for bundleID: String) throws -> DurableLink? {
        try rule(for: .legacy(bundleID), legacyFallback: true)
    }

    func rule(for key: AppKey, legacyFallback: Bool = false) throws -> DurableLink? {
        try rule(for: key, legacyFallback: legacyFallback, in: store.load())
    }

    private func rule(for key: AppKey, legacyFallback: Bool, in existing: [DurableLink]) -> DurableLink? {
        if let exact = existing.first(where: { $0.appKey == key }) { return exact }
        guard legacyFallback, !key.isLegacy else { return nil }
        return existing.first { $0.appKey == .legacy(key.bundleID) }
    }

    /// Adds the live workspaces and zones to what is saved for the app. `hadRule` is the state when the
    /// signature check began: a link forgotten since then is not recreated. `removed` holds workspaces where
    /// the app was unlinked in this run. A saved zone changes only in `placed`, where the user has placed the window
    /// or chosen its zone. The window may otherwise carry an older zone than the one saved from another window.
    func commit(_ app: LinkApp, live: RestoreRules.Plan, placed: Set<UUID> = [], removed: Set<UUID>, hadRule: Bool,
                known: Set<UUID>, absorbLegacy: Bool = false) throws {
        let existing = try store.load()
        let old = rule(for: app.appKey, legacyFallback: absorbLegacy, in: existing)
        guard !hadRule || old != nil else { throw AutoLinkFailure.forgotten }
        // An app that was saved with its signer keeps it. A build that only shares the identifier is refused.
        guard old.map({ app.mayReplace($0.app) }) ?? true else { throw ResumeFailure.identity }
        let excluded = (old?.excluded ?? []).union(removed).subtracting(live.workspaces).intersection(known)
        let workspaces = (old?.workspaces ?? []).union(live.workspaces).subtracting(excluded).intersection(known)
        let zones = (old?.zones ?? [:]).filter { !placed.contains($0.key) }.merging(live.zones) { saved, _ in saved }
            .filter { workspaces.contains($0.key) }
        try replace(old, with: (app, workspaces, zones, excluded), in: existing)
    }

    /// Changes the zone in one workspace. Returns false if the app is not saved there.
    func setZone(_ zone: SharedZone?, for bundleID: String, in workspace: UUID) throws -> Bool {
        try setZone(zone, for: .legacy(bundleID), in: workspace, legacyFallback: true)
    }

    func setZone(_ zone: SharedZone?, for key: AppKey, in workspace: UUID, legacyFallback: Bool = false) throws -> Bool {
        let existing = try store.load()
        guard let old = rule(for: key, legacyFallback: legacyFallback, in: existing),
              old.workspaces.contains(workspace) else { return false }
        var zones = old.zones
        zones[workspace] = zone
        try replace(old, with: (old.app, old.workspaces, zones, old.excluded), in: existing)
        return true
    }

    /// Never called when a window closes or Reprise quits. `excluding` also prevents a new automatic link.
    /// Returns false if the app was not saved in the workspace.
    @discardableResult
    func remove(_ bundleID: String, from workspace: UUID, excluding: Bool) throws -> Bool {
        try remove(.legacy(bundleID), from: workspace, excluding: excluding, legacyFallback: true)
    }

    @discardableResult
    func remove(_ key: AppKey, from workspace: UUID, excluding: Bool, legacyFallback: Bool = false) throws -> Bool {
        let existing = try store.load()
        guard let old = rule(for: key, legacyFallback: legacyFallback, in: existing) else { return false }
        try replace(old, with: (old.app, old.workspaces.subtracting([workspace]),
                                old.zones.filter { $0.key != workspace },
                                excluding ? old.excluded.union([workspace]) : old.excluded.subtracting([workspace])),
                    in: existing)
        return old.workspaces.contains(workspace)
    }

    private typealias Content = (app: LinkApp, workspaces: Set<UUID>, zones: [UUID: SharedZone], excluded: Set<UUID>)

    /// An entry without any workspace is dropped.
    private func replace(_ old: DurableLink?, with new: Content, in existing: [DurableLink]) throws {
        var next = existing.filter { $0.appKey != old?.appKey }
        if !new.workspaces.isEmpty || !new.excluded.isEmpty {
            guard let link = DurableLink(app: new.app, workspaces: new.workspaces, zones: new.zones,
                                         excluded: new.excluded) else { throw DurableFailure.invalid }
            guard link != old else { return }
            next.append(link)
        }
        guard next.count != existing.count || old != nil else { return }
        try store.save(next, replacing: existing)
    }
}

/// Saves waiting for a signature check. Only the latest one for a window counts.
@MainActor
final class AutoLinkPending<Handle: AnyObject> {
    // The strong handle keeps its identifier from being reused while a save is pending.
    private var entries: [ObjectIdentifier: (handle: Handle, token: UUID, placed: Set<UUID>)] = [:]

    /// `placed` are the workspaces whose zone the user has just chosen. A new save takes over those of the one it replaces.
    func begin(_ handle: Handle, placed: Set<UUID> = []) -> UUID {
        let token = UUID()
        entries[ObjectIdentifier(handle)] = (handle, token, self.placed(handle).union(placed))
        return token
    }

    /// The user chose a zone while the save was pending.
    func place(_ handle: Handle, in workspace: UUID) { entries[ObjectIdentifier(handle)]?.placed.insert(workspace) }

    func placed(_ handle: Handle) -> Set<UUID> { entries[ObjectIdentifier(handle)]?.placed ?? [] }

    /// The window has left every workspace, so there is nothing to save.
    func cancel(_ handle: Handle) { entries[ObjectIdentifier(handle)] = nil }

    func contains(_ handle: Handle) -> Bool { entries[ObjectIdentifier(handle)] != nil }

    func isLatest(_ handle: Handle, _ token: UUID) -> Bool { entries[ObjectIdentifier(handle)]?.token == token }

    /// True exactly once, and only for the latest save.
    func finish(_ handle: Handle, _ token: UUID) -> Bool {
        guard entries[ObjectIdentifier(handle)]?.token == token else { return false }
        entries[ObjectIdentifier(handle)] = nil
        return true
    }
}
