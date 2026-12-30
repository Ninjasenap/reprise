import Observation
import ServiceManagement

/// What macOS says about starting Reprise at login.
enum LoginItemStatus: Equatable, Sendable {
    case off, on
    /// Registered, but the user has to allow it under Login Items in System Settings.
    case needsApproval
    /// macOS knows no login item for this copy of Reprise. Turning it on may still work.
    case unknown

    var label: String {
        switch self {
        case .on: "På"
        case .off: "Av"
        case .needsApproval: "Väntar på godkännande"
        case .unknown: "Okänd"
        }
    }

    /// A shape for each state, so that it never rests on colour.
    var symbol: String {
        switch self {
        case .on: "checkmark.circle.fill"
        case .off: "circle"
        case .needsApproval: "exclamationmark.triangle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    var detail: String {
        switch self {
        case .on:
            "Reprise startar när du loggar in."
        case .off:
            "Reprise startar bara när du öppnar det själv."
        case .needsApproval:
            "macOS startar inte Reprise förrän du har tillåtit det. Slå på Reprise under Inloggningsobjekt i "
                + "Systeminställningar, under Allmänt."
        case .unknown:
            "macOS känner inte till något inloggningsobjekt för den här kopian av Reprise. Slå på reglaget för att "
                + "lägga till det."
        }
    }
}

/// Everything that reaches the login item. Tests use a stand-in, so they never register anything.
@MainActor protocol LoginItemService: AnyObject {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

/// The app itself as a login item. Nothing is installed besides the app, and macOS lists it under Login Items.
@MainActor final class SystemLoginItem: LoginItemService {
    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        case .notRegistered: .off
        case .notFound: .unknown
        @unknown default: .unknown
        }
    }

    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Shows what macOS reports and never what was asked for. Only `set` changes anything, and only on the user's
/// own press.
@MainActor @Observable final class LoginItemModel {
    private(set) var status: LoginItemStatus
    /// What went wrong with the latest change, when the status does not already say it.
    private(set) var failure: String?
    @ObservationIgnored private let service: any LoginItemService

    init(service: any LoginItemService) {
        self.service = service
        status = service.status
    }

    /// The switch is on while Reprise is registered, also before the user has allowed it.
    var isOn: Bool { status == .on || status == .needsApproval }

    func refresh() { status = service.status }

    func set(_ on: Bool) {
        failure = nil
        refresh()
        guard isOn != on else { return }
        do {
            if on { try service.register() } else { try service.unregister() }
            refresh()
        } catch {
            refresh()
            // A refusal that leaves the item waiting for approval is told by the status itself.
            if isOn != on { failure = Self.failure(turningOn: on, error) }
        }
    }

    func openSystemSettings() { service.openSystemSettings() }

    static let title = "Starta Reprise vid inloggning"
    static let explanation = "macOS startar Reprise när du loggar in. Du kan också ändra det under Inloggningsobjekt "
        + "i Systeminställningar."
    static let settingsButton = "Öppna Inloggningsobjekt…"

    static func failure(turningOn: Bool, _ error: any Error) -> String {
        (turningOn ? "macOS lade inte till Reprise bland inloggningsobjekten."
            : "macOS tog inte bort Reprise från inloggningsobjekten.")
            + " Systemets svar: " + error.localizedDescription
    }
}
