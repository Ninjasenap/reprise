import Darwin
import Foundation

/// The decisions behind the guide for a new user: when it opens by itself, which steps it has and what the last
/// step says about the windows. Nothing here shows a window, reads a saved file or changes anything.
enum FirstRun {
    /// Whether nobody has run Reprise with this folder before. Asked before the start creates anything in it.
    ///
    /// True only when the folder is absent or holds nothing. Everything else counts as earlier use: a list of
    /// workspaces, shortcuts or links in any version, a file that cannot be read, a folder of files that a repair
    /// set aside, and a folder that cannot be looked into. A wrong yes would put the guide in front of someone who
    /// knows Reprise, and a wrong no only leaves the guide to be opened by hand, so every doubt gives no.
    static func isNew(directory: URL) -> Bool {
        let path = directory.path
        var info = stat()
        // Not followed: a link in place of the folder is somebody's arrangement, not a first start.
        guard lstat(path, &info) == 0 else { return errno == ENOENT }
        guard info.st_mode & S_IFMT == S_IFDIR,
              let entries = try? FileManager.default.contentsOfDirectory(atPath: path) else { return false }
        // Finder leaves this file in a folder that someone has only looked at.
        return entries.allSatisfy { $0 == ".DS_Store" }
    }

    /// Whether the guide opens by itself at this start. Never over a question that the start has put, and never at
    /// a start that asked to be quiet. The guide then stays in the settings.
    @MainActor static func opens(new: Bool, askedAtStart: Bool, arguments: [String]) -> Bool {
        new && !askedAtStart && !arguments.contains("--quiet") && AccessRequest.isOrdinaryLaunch(arguments)
    }

    enum Step: Int, CaseIterable, Sendable {
        case welcome, access, workspaces, shortcuts, tryIt

        var title: String {
            switch self {
            case .welcome: "Välkommen till Reprise"
            case .access: "Fönsterstyrning"
            case .workspaces: "Namnge dina arbetsytor"
            case .shortcuts: "Välj tangenter för kortkommandon"
            case .tryIt: "Prova"
            }
        }

        /// Such as "Steg 2 av 5".
        var position: String { "Steg \(rawValue + 1) av \(Self.allCases.count)" }

        var next: Step? { Step(rawValue: rawValue + 1) }
        var previous: Step? { Step(rawValue: rawValue - 1) }

        /// While the user tries things in other apps, the guide stays above their windows. In every other step it
        /// is an ordinary window, so that the question from macOS and System Settings come in front of it.
        var floats: Bool { self == .tryIt }
    }

    /// Where the guide stands while the user tries things: at the right edge of the screen and at the height it
    /// had, so that as much as possible of the screen is free for the windows. It is above them in that step.
    /// On a display that is too small for it, the title bar and the left edge are what stay in view.
    static func aside(_ frame: CGRect, in visible: CGRect, margin: CGFloat = 16) -> CGPoint {
        CGPoint(x: max(visible.minX, visible.maxX - frame.width - margin),
                y: min(max(frame.minY, visible.minY), visible.maxY - frame.height))
    }

    /// What the guide can see of the three things to try. Read from the links that Reprise holds in memory.
    struct Progress: Equatable {
        /// The name of the active workspace.
        var workspace = ""
        /// The active workspace's links in its own words, such as "Inga kopplingar" or "2 kopplingar".
        var links = ""
        var linked = 0
        /// How many of them have a zone.
        var zoned = 0
        /// Another workspace has been active since the guide opened.
        var switched = false

        init() {}

        /// `opened` is the workspace that was active when the guide opened, and `earlier` what was seen before.
        init(items: [DialItem], active: UUID, opened: UUID, earlier: Progress? = nil) {
            guard let item = items.first(where: { $0.id == active }) else { return }
            workspace = item.project.name
            links = item.countLabel
            linked = item.windows.count
            zoned = item.windows.filter { $0.zone != nil }.count
            switched = earlier?.switched == true || active != opened
        }

        var linkState: (done: Bool, text: String) {
            (linked > 0, linked > 0 ? "\(links) i \(workspace)" : "Inga kopplingar i \(workspace) ännu")
        }

        var switchState: (done: Bool, text: String) {
            (switched, switched ? "Du har bytt arbetsyta. Aktiv nu: \(workspace)" : "Aktiv arbetsyta: \(workspace)")
        }

        var zoneState: (done: Bool, text: String) {
            (zoned > 0, zoned > 0 ? "\(zoned) fönster i en zon i \(workspace)" : "Inget fönster i en zon i \(workspace) ännu")
        }
    }

    /// One shape for what is done and one for what is not, with the words beside it.
    static func symbol(done: Bool) -> String { done ? "checkmark.circle.fill" : "circle.dashed" }
}
