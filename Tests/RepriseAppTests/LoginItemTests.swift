import Foundation
import Testing
@testable import RepriseApp

/// The login item through a stand-in. Nothing here asks macOS for anything, and nothing is registered.
@MainActor
struct LoginItemTests {
    private struct Refused: LocalizedError {
        var errorDescription: String? { "synthetic refusal" }
    }

    private final class Service: LoginItemService {
        var status: LoginItemStatus
        /// The status after a call, and whether the call throws.
        var afterRegister: (status: LoginItemStatus, fails: Bool) = (.on, false)
        var afterUnregister: (status: LoginItemStatus, fails: Bool) = (.off, false)
        private(set) var calls: [String] = []

        init(_ status: LoginItemStatus) { self.status = status }

        func register() throws {
            calls.append("register")
            status = afterRegister.status
            if afterRegister.fails { throw Refused() }
        }

        func unregister() throws {
            calls.append("unregister")
            status = afterUnregister.status
            if afterUnregister.fails { throw Refused() }
        }

        func openSystemSettings() { calls.append("open") }
    }

    @Test func theStatusOfMacOSIsShownAsItIs() {
        let all: [LoginItemStatus] = [.off, .on, .needsApproval, .unknown]
        for status in all {
            let service = Service(status)
            let model = LoginItemModel(service: service)
            model.refresh()
            #expect(model.status == status)
            #expect(model.isOn == (status == .on || status == .needsApproval))
            #expect(model.failure == nil)
            // Looking never changes anything.
            #expect(service.calls.isEmpty)
        }
        // Each state has its own word and its own shape, so none rests on colour.
        #expect(Set(all.map(\.label)).count == all.count)
        #expect(Set(all.map(\.symbol)).count == all.count)
        #expect(all.map(\.label) == ["Av", "På", "Väntar på godkännande", "Okänd"])
        #expect(LoginItemStatus.needsApproval.detail.contains("Inloggningsobjekt i Systeminställningar"))
        #expect(LoginItemStatus.on.detail == "Reprise startar när du loggar in.")
    }

    @Test func aChangeElsewhereIsSeenAtTheNextLook() {
        let service = Service(.off)
        let model = LoginItemModel(service: service)
        service.status = .needsApproval
        #expect(model.status == .off)
        model.refresh()
        #expect(model.status == .needsApproval && model.isOn)
    }

    @Test func turningOnRegistersOnceAndShowsWhatMacOSSays() {
        let service = Service(.off)
        let model = LoginItemModel(service: service)
        model.set(true)
        #expect(service.calls == ["register"])
        #expect(model.status == .on && model.isOn && model.failure == nil)

        // Already on, so nothing more is asked of macOS.
        model.set(true)
        #expect(service.calls == ["register"])

        // An item that macOS does not know yet can be added too.
        let unknown = Service(.unknown)
        let other = LoginItemModel(service: unknown)
        other.set(true)
        #expect(unknown.calls == ["register"] && other.status == .on)
    }

    @Test func approvalThatIsNeededIsToldByTheStatus() {
        // macOS refuses with an error and leaves the item waiting for the user.
        let service = Service(.off)
        service.afterRegister = (.needsApproval, true)
        let model = LoginItemModel(service: service)
        model.set(true)
        #expect(model.status == .needsApproval)
        #expect(model.isOn)
        #expect(model.failure == nil)

        // The same answer without an error.
        let quiet = Service(.off)
        quiet.afterRegister = (.needsApproval, false)
        let second = LoginItemModel(service: quiet)
        second.set(true)
        #expect(second.status == .needsApproval && second.failure == nil)

        model.openSystemSettings()
        #expect(service.calls == ["register", "open"])
    }

    @Test func aRefusalIsReportedAndTheSwitchShowsTheTruth() {
        let service = Service(.off)
        service.afterRegister = (.off, true)
        let model = LoginItemModel(service: service)
        model.set(true)
        #expect(!model.isOn && model.status == .off)
        #expect(model.failure
            == "macOS lade inte till Reprise bland inloggningsobjekten. Systemets svar: synthetic refusal")

        // The next attempt starts without the old message.
        service.afterRegister = (.on, false)
        model.set(true)
        #expect(model.isOn && model.failure == nil)

        service.afterUnregister = (.on, true)
        model.set(false)
        #expect(model.isOn)
        #expect(model.failure
            == "macOS tog inte bort Reprise från inloggningsobjekten. Systemets svar: synthetic refusal")
    }

    @Test func turningOffUnregistersOnce() {
        let service = Service(.on)
        let model = LoginItemModel(service: service)
        model.set(false)
        #expect(service.calls == ["unregister"])
        #expect(model.status == .off && !model.isOn && model.failure == nil)
        model.set(false)
        #expect(service.calls == ["unregister"])

        // Removed in System Settings meanwhile: the switch only catches up.
        let gone = Service(.on)
        let other = LoginItemModel(service: gone)
        gone.status = .off
        other.set(false)
        #expect(gone.calls.isEmpty && other.status == .off)

        // An item that waits for approval is registered, so turning it off removes it.
        let waiting = Service(.needsApproval)
        let third = LoginItemModel(service: waiting)
        third.set(false)
        #expect(waiting.calls == ["unregister"] && third.status == .off)
    }

    @Test func theWordsAreThoseOfTheSettings() {
        #expect(LoginItemModel.title == "Starta Reprise vid inloggning")
        #expect(LoginItemModel.settingsButton == "Öppna Inloggningsobjekt…")
        #expect(LoginItemModel.explanation.contains("Inloggningsobjekt i Systeminställningar"))
    }
}
