import Foundation
import RepriseCore
import RepriseMac

/// Except for `forgotten`, the live change has already happened when these are thrown. The text must say so.
enum AutoLinkFailure: String, LocalizedError {
    case forgotten = "Den sparade regeln togs bort under kontrollen och återskapades inte."
    case resumeNotRemoved = "Fönstret är losskopplat, men appens val för att öppnas och kopplas igen kunde inte tas bort. Den kan kopplas igen när Reprise har startats om. Granska appens val i menyn."
    case notRemoved = "Fönstret är losskopplat, men en sparad regel för appen kunde inte tas bort. Den kan användas igen när Reprise har startats om. Granska de sparade reglerna i menyn."
    case notUpdated = "Ändringen gäller nu, men den sparade kopplingen kunde inte uppdateras. Den tidigare regeln kan användas när Reprise har startats om. Granska den under Sparade fönsterkopplingar."
    case severalWindows = "Ändringen gäller nu, men sparades inte eftersom appen har flera kopplade fönster med olika delning. Den tidigare regeln finns kvar under Sparade fönsterkopplingar."
    var errorDescription: String? { rawValue }
}

/// Saved rules that follow explicit actions in the active workspace. Reads no window or process, and
/// never replaces a rule owned by another existing workspace.
@MainActor
struct AutoLink {
    let store: DurableStore

    private static func matches(_ link: DurableLink, _ bundleID: String, _ owner: UUID) -> Bool {
        link.app.workspace == owner && link.key == bundleID.lowercased()
    }

    func rule(for bundleID: String, owner: UUID) throws -> DurableLink? {
        try store.load().first { Self.matches($0, bundleID, owner) }
    }

    /// The rule that a newly linked window joins, so that memory and disk agree. Nil if another window of
    /// the app is linked, or if the rule's owner no longer exists or was unlinked in this run.
    func adoptable(_ bundleID: String, linked: Bool, known: Set<UUID>, removed: (UUID) -> Bool) throws -> DurableLink? {
        guard !linked else { return nil }
        return try store.load().first {
            $0.key == bundleID.lowercased() && known.contains($0.app.workspace) && !removed($0.app.workspace)
        }
    }

    func hasRule(for bundleID: String) throws -> Bool {
        try store.load().contains { $0.key == bundleID.lowercased() }
    }

    /// Returns nil once the rule is on disk, otherwise the reason that nothing was written. The rule names
    /// an app, so no window is checked here. `live` is the sharing right now and replaces the saved one.
    /// `hadRule` is the state when the save began: a rule forgotten since then is not recreated.
    /// `differs` is true if another window of the app has the same owner but other sharing.
    /// `removed` tells whether the app was unlinked from a workspace in this run.
    func commit(_ app: LinkApp, live: RestoreRules.Plan, hadRule: Bool, differs: Bool,
                removed: (UUID) -> Bool, ownerName: (UUID) -> String?) throws -> SaveWorkspacePlan.Reason? {
        let existing = try store.load()
        let index = existing.firstIndex { $0.key == app.bundleID.lowercased() }
        guard !hadRule || index != nil else { throw AutoLinkFailure.forgotten }
        if let index {
            let owner = existing[index].app.workspace
            if owner == app.workspace {
                guard !differs else { return .otherWindow }
            } else if let name = ownerName(owner), !removed(owner) { return .claimed(name) }
        }
        guard let link = DurableLink(app: app, shares: live.shares, zones: live.zones) else { return .invalid }
        var next = existing
        if let index { next[index] = link } else { next.append(link) }
        if next != existing { try store.save(next, replacing: existing) }
        return nil
    }

    /// Updates sharing, zones and owner of an existing rule. Returns false if there is none.
    @discardableResult
    func follow(_ bundleID: String, from source: UUID, to owner: UUID, live: RestoreRules.Plan) throws -> Bool {
        let existing = try store.load()
        guard let index = existing.firstIndex(where: { Self.matches($0, bundleID, source) }) else { return false }
        guard let app = existing[index].app.owned(by: owner),
              let link = DurableLink(app: app, shares: live.shares, zones: live.zones)
        else { throw DurableFailure.invalid }
        var next = existing
        next[index] = link
        if next != existing { try store.save(next, replacing: existing) }
        return true
    }

    /// After a live change that has already succeeded. Returns false without a rule. Every failure says
    /// that the change applies now, so the caller must not undo it.
    func followLive(_ bundleID: String, from source: UUID, to owner: UUID, live: RestoreRules.Plan,
                    several: () -> Bool) throws -> Bool {
        do {
            guard try rule(for: bundleID, owner: source) != nil else { return false }
            // One rule cannot describe windows with different sharing. Do not guess which one it means.
            guard !several() else { throw AutoLinkFailure.severalWindows }
            guard try follow(bundleID, from: source, to: owner, live: live) else { throw AutoLinkFailure.notUpdated }
            return true
        } catch let failure as AutoLinkFailure {
            throw failure
        } catch { throw AutoLinkFailure.notUpdated }
    }

    /// Only for an explicit unlink, never when a window closes or Reprise quits.
    @discardableResult
    func remove(_ bundleID: String, owner: UUID) throws -> Bool {
        let existing = try store.load()
        let next = existing.filter { !Self.matches($0, bundleID, owner) }
        guard next.count != existing.count else { return false }
        try store.save(next, replacing: existing)
        return true
    }
}

/// Saves waiting for a signature check. An unlink cancels its own save, and linking again starts a new one.
@MainActor
final class AutoLinkPending<Handle: AnyObject> {
    // The strong handle keeps its identifier from being reused while a save is pending.
    private var entries: [ObjectIdentifier: (handle: Handle, token: UUID)] = [:]

    func begin(_ handle: Handle) -> UUID {
        let token = UUID()
        entries[ObjectIdentifier(handle)] = (handle, token)
        return token
    }

    func contains(_ handle: Handle) -> Bool { entries[ObjectIdentifier(handle)] != nil }

    /// A rule covers a whole app, so an unlink also cancels saves for the app's other windows.
    func cancel(where matches: (Handle) -> Bool) {
        entries = entries.filter { !matches($0.value.handle) }
    }

    /// True exactly once, and only for the latest save that was not cancelled.
    func finish(_ handle: Handle, _ token: UUID) -> Bool {
        guard entries[ObjectIdentifier(handle)]?.token == token else { return false }
        entries[ObjectIdentifier(handle)] = nil
        return true
    }
}
