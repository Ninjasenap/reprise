import AppKit
import RepriseMac

/// Exact pages in System Settings. Opening one changes nothing.
enum PrivacySettings: String {
    /// The page Apple's own request opens. It holds permission to control other apps.
    case control = "Privacy_Accessibility"
    case files = "Privacy_FilesAndFolders"

    var url: URL? {
        URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" + rawValue)
    }

    @MainActor func open() { if let url { NSWorkspace.shared.open(url) } }
}

/// Lets macOS ask for window control at most once per launch, then notices when the user grants it.
/// The user alone decides. Nothing here reads or changes the privacy settings themselves.
@MainActor
final class AccessRequest {
    private let arguments: [String]
    private let trusted: @MainActor () -> Bool
    private let ask: @MainActor () -> Void
    private let interval: Duration
    private var asked = false
    private var watch: Task<Void, Never>?

    init(arguments: [String] = CommandLine.arguments, interval: Duration = .seconds(2),
         trusted: @escaping @MainActor () -> Bool = { ManagedWindow.trusted },
         ask: @escaping @MainActor () -> Void = { ManagedWindow.requestAccess() }) {
        self.arguments = arguments
        self.interval = interval
        self.trusted = trusted
        self.ask = ask
    }

    /// Diagnostic, fixture and offline modes must never cause a system dialog.
    static func isOrdinaryLaunch(_ arguments: [String]) -> Bool {
        arguments.dropFirst().allSatisfy { argument in
            !["--check", "--fixture", "--preview", "--configuration"].contains { argument.hasPrefix($0) }
        }
    }

    /// Returns whether macOS was asked to show its dialog now.
    @discardableResult
    func requestAtLaunch() -> Bool {
        guard !asked, Self.isOrdinaryLaunch(arguments), !trusted() else { return false }
        asked = true
        ask()
        return true
    }

    /// Reads the granted state until it changes, since macOS sends no public notification for it.
    func waitForGrant(_ granted: @escaping @MainActor () -> Void) {
        guard watch == nil, !trusted() else { return }
        watch = Task { [weak self] in
            while let interval = self?.interval {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self, !Task.isCancelled else { return }
                if self.trusted() {
                    self.watch = nil
                    granted()
                    return
                }
            }
        }
    }

    func stopWaiting() {
        watch?.cancel()
        watch = nil
    }
}
