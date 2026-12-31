import AppKit
import RepriseCore
import RepriseMac

/// The row of open apps and dragging in the dial. Everything ends in the same links as the other commands, and on the
/// active workspace a link is confirmed only once a window is in view.
extension AppDelegate {
    func dialLinks(_ items: [DialItem], display: String?) -> DialLinks {
        DialLinks(apps: desktop.openApps(items), open: { [weak self] app in
            self?.perform { try self?.openFromRow(app) }
        }, change: { [weak self] change in
            guard let self else { return DialReply(text: "") }
            quietFocus()
            defer { quietFocus() }
            do { return try carryOut(change) } catch { return DialReply(text: error.localizedDescription) }
        }, reload: { [weak self] in
            guard let desktop = self?.desktop else { return ([], []) }
            let items = desktop.dialItems(desktop.items(display: display, refresh: false))
            return (items, desktop.openApps(items))
        })
    }

    /// A click in the row: the app's latest window comes forward on the active workspace and is linked there.
    private func openFromRow(_ app: DialApp) throws {
        awaitedApp = nil
        guard let process = app.process, !process.isTerminated else { return inform("\(app.name) är inte längre igång.", .failure) }
        settleChoice()
        guard app.refusal == nil else {
            guard let window = desktop.standingWindow(of: process) else {
                return inform("\(app.name) visas inte på den här arbetsytan.", .failure)
            }
            if !desktop.bringForward(window) { inform(Self.windowGone(app.name, switched: false), .failure) }
            return
        }
        guard let windows = ManagedWindow.ordinaryWindows(in: process) else { return inform(Self.unanswered(app.name), .failure) }
        guard let window = desktop.latest(of: windows) else {
            ask(process, named: app.name, focus: true)
            return
        }
        inform(try desktop.linkShown(window, focus: true), near: window)
    }

    static func unanswered(_ name: String) -> String {
        "\(name) svarade inte, eller har sina fönster på en annan Space eller i helskärm. Inget ändrades."
    }

    private func carryOut(_ change: DialChange) throws -> DialReply {
        switch change {
        case .linkApp(let app, let target):
            guard let process = app.process, !process.isTerminated else {
                return DialReply(text: "\(app.name) är inte längre igång.")
            }
            guard let windows = ManagedWindow.ordinaryWindows(in: process) else {
                return DialReply(text: Self.unanswered(app.name))
            }
            guard !windows.isEmpty else {
                guard target != desktop.active.id else {
                    ask(process, named: app.name, focus: false)
                    // Finder is never asked. The notice that follows says what to do.
                    let asks = LinkPolicy.opens(app.appKey?.bundleID)
                    return DialReply(text: asks ? "Ber \(app.name) om ett fönster." : "\(app.name) har inget fönster öppet.", pending: true)
                }
                return try linkWithoutWindow(app.appKey, named: app.name, process: process, to: target)
            }
            guard target == desktop.active.id else { return DialReply(text: try desktop.linkAway(desktop.toShow(windows), to: target)) }
            return DialReply(text: try desktop.linkShown(desktop.toShow(windows)))
        case .linkWindow(let value, let target):
            if let window = value.handle as? ManagedWindow {
                guard target == desktop.active.id else { return DialReply(text: try desktop.linkAway([window], to: target)) }
                return DialReply(text: try desktop.linkShown([window]))
            }
            guard let key = value.appKey else { throw Desktop.Problem.noWindow }
            // A legacy entry can become ambiguous while the dial is open. Never drag a sibling's windows.
            guard let copy = key.isLegacy ? ResumeRunner.soleKey(for: key.bundleID) : key else {
                throw Desktop.Problem.noWindow
            }
            if let process = LinkedCopies.running(key: copy).first {
                let app = DialApp(key: key.dialKey, name: value.app, bundleID: key.bundleID, process: process, appKey: key)
                return try carryOut(.linkApp(app, target))
            }
            let reply = try linkWithoutWindow(key, named: value.app, process: nil, to: target)
            guard target == desktop.active.id else { return reply }
            openLinkedApp(key, service: .shared)
            return DialReply(text: "Öppnar \(value.app).", pending: true)
        case .unlinkWindow(let value, let target):
            defer { automaticLinks.putAway() }
            if let window = value.handle as? ManagedWindow {
                return DialReply(text: try desktop.unlink([window], from: target))
            }
            guard let key = value.appKey else { throw Desktop.Problem.noWindow }
            return DialReply(text: try desktop.unlinkApp(key, name: value.app, from: target))
        case .unlinkApp(let app, let target):
            defer { automaticLinks.putAway() }
            let windows = app.process.map { desktop.windows(of: $0, in: target) } ?? []
            if !windows.isEmpty { return DialReply(text: try desktop.unlink(windows, from: target)) }
            guard let key = app.appKey, try desktop.savedApp(key) != nil else {
                return DialReply(text: "\(app.name) är inte kopplad dit.")
            }
            return DialReply(text: try desktop.unlinkApp(key, name: app.name, from: target))
        }
    }

    /// Saves the link of an app that has no window to link. Its signature is read first unless the app is saved.
    private func linkWithoutWindow(_ key: AppKey?, named name: String, process: NSRunningApplication?,
                                   to target: UUID) throws -> DialReply {
        if let key, let app = try desktop.savedApp(key) {
            return DialReply(text: try desktop.linkApp(app, name: name, to: target, hadRule: true))
        }
        if let reason = LinkRefusal.check(pinned: false, reserved: false, bundleID: key?.bundleID,
                                          regular: process?.activationPolicy == .regular,
                                          standardLocation: process?.bundleURL.map(LinkPolicy.isStandardLocation) == true) {
            return DialReply(text: "\(name) kopplades inte. \(reason.text). Öppna ett fönster i appen först.")
        }
        guard let key, let process, let url = process.bundleURL else { throw Desktop.Problem.noWindow }
        let pid = process.processIdentifier
        Task { @MainActor [weak self] in
            let captured = try? await ResumeSignature.run {
                try ResumeSignature.captureLink(bundleID: key.bundleID, at: url, pid: pid)
            }
            guard let self else { return }
            guard let captured, captured.appKey == key else {
                return inform("\(name) kopplades inte. \(LinkRefusal.signature.text).", .failure)
            }
            do { inform(try desktop.linkApp(captured, name: name, to: target, hadRule: false), .done) }
            catch { inform("\(name) kopplades inte. " + error.localizedDescription, .failure) }
        }
        return DialReply(text: "Kopplar \(name).", pending: true)
    }

    /// The app is running without any window. Asks for one, as a click in the Dock would, and links it here once it is
    /// in view. The user has to stay on the workspace meanwhile.
    private func ask(_ process: NSRunningApplication, named name: String, focus: Bool) {
        let visit = desktop.visit, here = desktop.active.name
        Task { @MainActor [weak self] in
            guard let self else { return }
            let window = await requestWindow(of: process) { [weak self] in self?.desktop.visit == visit }
            guard desktop.visit == visit else { return }
            quietFocus()
            defer { quietFocus() }
            guard let window, let text = try? desktop.linkShown(window, focus: focus) else {
                return inform(MissingWindow.failure(name, here: here), .failure)
            }
            inform(text)
            _ = desktop.placeReopened(window, input: .capture())
        }
    }

    /// Nil if no window came within the limit.
    private func requestWindow(of process: NSRunningApplication, wanted: @MainActor () -> Bool) async -> ManagedWindow? {
        let pid = process.processIdentifier
        automaticLinks.reopened.opened(pid)
        minimizedLinks.pause()
        defer {
            // An app that shows nothing now may still be brought forward by the user.
            automaticLinks.reopened.finished(pid, linked: true)
            minimizedLinks.pause()
        }
        guard await Self.askForWindow(process) else { return nil }
        let deadline = ContinuousClock.now + MissingWindow.limit
        let found = await ResumeBinding.settle(
            attempts: .max, valid: { ContinuousClock.now < deadline && !process.isTerminated && wanted() },
            look: {
                let windows = ManagedWindow.launchedWindows(in: process)
                return windows.isEmpty ? .waiting : .ready(windows)
            },
            same: ResumeBinding.sameWindows, pause: { try await Task.sleep(for: ResumeBinding.interval) })
        return found?.first
    }
}
