import AppKit
import RepriseCore
import RepriseMac

/// Why something in the dial cannot be dragged.
enum DialRefusal: Equatable {
    case pinned, project

    var text: String {
        switch self {
        case .pinned: "Fäst på alla arbetsytor. Lossa fästet först."
        case .project: "Arbetsytans eget Edge-fönster kan inte flyttas."
        }
    }

    var symbol: String { self == .pinned ? "pin.fill" : "lock.fill" }
}

/// An open app in the row above the dial. Holds no window title.
struct DialApp {
    /// The app copy, or the process for an isolated browser or an unidentified app.
    let key: String
    let name: String
    var bundleID: String?
    var icon: NSImage?
    var process: NSRunningApplication?
    /// Running without a window in view anywhere.
    var dimmed = false
    var refusal: DialRefusal?
    var appKey: AppKey? = nil

    static func key(appKey: AppKey?, pid: pid_t, isolated: Set<pid_t>) -> String {
        guard let appKey, !isolated.contains(pid) else { return "pid:\(pid)" }
        return appKey.dialKey
    }

    func isLinked(to item: DialItem) -> Bool { item.windows.contains { $0.matchesKey(key) } }

    /// One entry per app, in an order that never depends on use.
    static func arranged(_ apps: [Self]) -> [Self] {
        var seen: Set<String> = []
        // Prefer a process with a window when several run from the same bundle.
        return apps.sorted { ($0.dimmed ? 1 : 0) < ($1.dimmed ? 1 : 0) }.filter { seen.insert($0.key).inserted }
            .sorted { first, second in
                let order = first.name.localizedStandardCompare(second.name)
                return order == .orderedSame ? first.key < second.key : order == .orderedAscending
            }
    }

    func caption(in item: DialItem) -> String {
        [name, dimmed ? "inget fönster" : nil, refusal?.text ?? (isLinked(to: item) ? "kopplad till \(item.project.name)" : nil)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    func announcement(_ index: Int, of count: Int, in item: DialItem) -> String {
        [name, dimmed ? "utan fönster" : nil, isLinked(to: item) ? "kopplad till \(item.project.name)" : nil,
         refusal?.text, "\(index + 1) av \(count)"].compactMap { $0 }.joined(separator: ", ")
    }
}

/// What a drag, a key or VoiceOver asks for. Each workspace is given by its identifier.
enum DialChange {
    case linkApp(DialApp, UUID)
    case linkWindow(DialWindow, UUID)
    case unlinkWindow(DialWindow, UUID)
    case unlinkApp(DialApp, UUID)
}

struct DialReply {
    let text: String
    /// True if the result comes later, in `DialController.report`.
    var pending = false
}

/// What the dial needs in order to change links while it is open. Without it there is no row and nothing to drag.
@MainActor
struct DialLinks {
    var apps: [DialApp]
    let open: (DialApp) -> Void
    let change: (DialChange) -> DialReply
    /// The current links and apps.
    let reload: () -> (items: [DialItem], apps: [DialApp])
}

/// A press on an app. It becomes a drag only after a clear movement.
struct DialGrip {
    enum Source: Equatable { case app(Int), window(Int, of: Int) }
    static let threshold: CGFloat = 8

    let source: Source
    let start: CGPoint
    private(set) var isDrag = false
    var drop = Krans.Drop.nothing

    init(_ source: Source, at start: CGPoint) {
        self.source = source
        self.start = start
    }

    mutating func move(to point: CGPoint) {
        if hypot(point.x - start.x, point.y - start.y) > Self.threshold { isDrag = true }
    }

    var load: Krans.Load {
        switch source {
        case .app: .app
        case .window(_, let workspace): .window(of: workspace)
        }
    }

    /// Shown at the pointer: what letting go would do.
    static func hint(_ drop: Krans.Drop, refusal: DialRefusal?, linked: Bool, workspace: String?) -> (text: String, symbol: String) {
        if let refusal { return (refusal.text, refusal.symbol) }
        switch drop {
        case .nothing: return ("Dra till en arbetsyta", "hand.draw")
        case .unlink: return ("Koppla loss", "minus.circle.fill")
        case .link:
            let name = workspace ?? ""
            return linked ? ("Redan kopplad till \(name)", "checkmark.circle.fill") : ("Koppla till \(name)", "plus.circle.fill")
        }
    }
}
