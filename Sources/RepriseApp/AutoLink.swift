import Foundation
import RepriseCore
import RepriseMac

/// Except for `forgotten`, the live change has already happened when these are thrown. The text must say so.
enum AutoLinkFailure: String, LocalizedError {
    case forgotten = "Den sparade regeln togs bort under kontrollen och återskapades inte."
    case resumeNotRemoved = "Fönstret är losskopplat, men appens val för att öppnas och kopplas igen kunde inte tas bort. Den kan kopplas igen när Reprise har startats om. Granska appens val i menyn."
    case notRemoved = "Fönstret är losskopplat, men en sparad regel för appen kunde inte tas bort. Den kan användas igen när Reprise har startats om. Granska de sparade reglerna i menyn."
    case notUpdated = "Ändringen gäller nu, men den sparade kopplingen kunde inte uppdateras. Den tidigare regeln kan användas när Reprise har startats om. Granska den under Sparade fönsterkopplingar."
    case severalWindows = "Ändringen gäller nu, men sparades inte eftersom appen har flera kopplade fönster. Den tidigare regeln finns kvar under Sparade fönsterkopplingar."
    var errorDescription: String? { rawValue }
}

/// Saved rules that follow explicit actions in the active workspace. Reads no window or process, and
/// never changes a rule owned by another workspace.
@MainActor
struct AutoLink {
    let store: DurableStore

    private static func matches(_ link: DurableLink, _ bundleID: String, _ owner: UUID) -> Bool {
        link.app.workspace == owner && link.key == bundleID.lowercased()
    }

    func rule(for bundleID: String, owner: UUID) throws -> DurableLink? {
        try store.load().first { Self.matches($0, bundleID, owner) }
    }

    /// Why another workspace's rule prevents saving. A removed workspace also keeps its rule.
    func refusal(for bundleID: String, owner: UUID, ownerName: (UUID) -> String?) throws -> SaveWorkspacePlan.Reason? {
        guard let other = try store.load().first(where: {
            $0.key == bundleID.lowercased() && $0.app.workspace != owner
        }) else { return nil }
        return ownerName(other.app.workspace).map { .claimed($0) } ?? .removedOwner
    }

    func hasRule(for bundleID: String) throws -> Bool {
        try store.load().contains { $0.key == bundleID.lowercased() }
    }

    /// Repeats the window check after the signature check. A window concealed by a workspace switch
    /// cannot be confirmed as visible, so only that case may pass without a complete look.
    static func recheck<Handle>(_ look: SoleWindow<Handle>, same: (Handle) -> Bool, othersLinked: Bool,
                                concealed: () -> Bool) -> SaveWorkspacePlan.Reason? {
        if othersLinked { return .ambiguous }
        switch look {
        case .ambiguous: return .ambiguous
        case .ready(let only): return same(only) ? nil : .unseen
        case .waiting: return concealed() ? nil : .unseen
        }
    }

    /// Returns nil once the rule is on disk, otherwise the reason that nothing was written.
    /// `hadRule` is the state when the save began: a rule forgotten since then is not recreated.
    /// `inherit` must be false after an explicit unlink, move or ended share in this run.
    func commit(_ app: ResumeApp, name: String, live: RestoreRules.Plan, hadRule: Bool, inherit: Bool,
                ownerName: (UUID) -> String?) throws -> SaveWorkspacePlan.Reason? {
        let existing = try store.load()
        guard !hadRule || existing.contains(where: { $0.key == app.bundleID.lowercased() })
        else { throw AutoLinkFailure.forgotten }
        var plan = live
        // Linking a reopened window is not a request to end the sharing saved earlier.
        if inherit, live.shares.isEmpty, let prior = existing.first(where: { Self.matches($0, app.bundleID, app.workspace) }) {
            plan = .init(shares: prior.shares, zones: prior.zones)
        }
        guard let link = DurableLink(app: app, shares: plan.shares, zones: plan.zones) else { return .invalid }
        let next = SaveWorkspacePlan(existing: existing, captured: [.init(name: name, link: link)], skipped: [],
                                     workspace: app.workspace, ownerName: ownerName)
        if let reason = next.skipped.first?.reason { return reason }
        if next.links != existing { try store.save(next.links, replacing: existing) }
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
            // The rule describes one window. Do not guess which of several linked windows it means.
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

extension ResumeApp {
    /// The same verified app identity for another workspace.
    func owned(by workspace: UUID) -> ResumeApp? {
        ResumeApp(workspace: workspace, bundleID: bundleID, team: team, requirement: requirement)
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
