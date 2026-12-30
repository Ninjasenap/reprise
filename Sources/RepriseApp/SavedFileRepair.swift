import AppKit
import Darwin
import Foundation
import RepriseMac

/// Moves entries of an open private folder into a new folder inside it, as `ProjectStore.setAside` does for the
/// list of workspaces. Nothing is deleted or overwritten.
nonisolated enum AsideFolder {
    /// `items` are moved in the given order and keep their names. The caller holds the folder's lock. Returns the
    /// name of the new folder, or nil when it could not be made or an entry could not be moved. What has been
    /// moved by then stays in the new folder.
    static func move(_ items: [String], in fd: Int32, label: String, now: Date) -> String? {
        guard !items.isEmpty, Set(items).count == items.count else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = label + " " + format.string(from: now)
        var target = base
        var made = false
        for attempt in 1...9 where !made {
            target = attempt == 1 ? base : base + " (\(attempt))"
            if mkdirat(fd, target, 0o700) == 0 { made = true } else if errno != EEXIST { return nil }
        }
        guard made else { return nil }
        let aside = openat(fd, target, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard aside >= 0 else { return nil }
        defer { close(aside) }
        for item in items {
            guard renameatx_np(fd, item, aside, item, UInt32(RENAME_EXCL)) == 0 else { return nil }
        }
        _ = fsync(aside)
        _ = fsync(fd)
        return target
    }

    /// Something by that name is there, also when it cannot be looked at.
    static func present(_ name: String, in fd: Int32) -> Bool {
        var info = stat()
        return fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 || errno != ENOENT
    }
}

/// What the settings say when the shortcuts or the saved links cannot be read. The causes are the ones that
/// `ProjectStore.StartProblem` names for the list of workspaces, and the words follow `StartFailure`.
enum SavedFileTrouble {
    enum File: CaseIterable, Sendable { case shortcuts, links }

    /// Reprise runs without these files, so starting over is offered only where the file or what lies beside it
    /// is at fault. A file that another program holds, or that a later version wrote, is said to be so and stays.
    nonisolated static func canStartOver(_ problem: ProjectStore.StartProblem) -> Bool {
        switch problem {
        case .sidecar, .journal, .database, .content, .legacy: true
        case .busy, .folder, .newer, .unknown: false
        }
    }

    static let retryButton = "Försök igen"
    static let showButton = "Visa mappen"
    static let confirmButton = "Börja om"

    static func startOverButton(_ file: File) -> String {
        switch file {
        case .shortcuts: "Börja om med förvalda kortkommandon…"
        case .links: "Börja om med tom lista…"
        }
    }

    /// `idle` says that no shortcut is registered at all. It has no meaning for the links.
    static func message(_ problem: ProjectStore.StartProblem, for file: File, idle: Bool = false) -> String {
        let lead: String
        let offer: String
        switch file {
        case .shortcuts:
            lead = idle ? "De sparade kortkommandona kunde inte läsas, så inga kortkommandon är aktiva."
                : "De sparade kortkommandona kunde inte läsas. De förvalda gäller så länge."
            offer = " Börja om med förvalda kortkommandon flyttar den gamla filen till en egen mapp och raderar inget."
        case .links:
            lead = "De sparade kopplingarna kunde inte läsas. Inga fönster kopplas och inga appar öppnas från dem så länge."
            offer = " Börja om med tom lista flyttar den gamla listan till en egen mapp och raderar inget."
        }
        return lead + " " + cause(problem, for: file) + (canStartOver(problem) ? offer : "")
    }

    static func cause(_ problem: ProjectStore.StartProblem, for file: File) -> String {
        let name = file == .shortcuts ? "shortcuts.sqlite" : "links.sqlite"
        switch (problem, file) {
        case (.busy, _):
            return "Ett annat program använder filen eller mappen just nu, troligen en annan kopia av Reprise. "
                + "Stäng det och välj Försök igen. Filen är orörd."
        case (.folder, .shortcuts):
            return "Mappen Reprise i Bibliotek/Application Support, eller en mapp ovanför den, är inte privat för ditt konto. "
                + "Den kan saknas, ha en annan ägare, vara skrivbar för andra eller vara en länk. Rätta mappen och välj Försök igen."
        case (.folder, .links):
            return "Mappen Durable i mappen Reprise i Bibliotek/Application Support är inte privat för ditt konto. "
                + "Den kan ha en annan ägare, vara skrivbar för andra eller vara en länk. Rätta mappen och välj Försök igen."
        case (.journal, .links):
            return "En sparning avbröts, och journalfilen som ska återställa listan går inte att använda. "
                + "Behåll links.sqlite och links.sqlite-journal tillsammans."
        case (.sidecar, _), (.journal, .shortcuts):
            return "Bredvid filen ligger filer som Reprise inte har skapat. Deras namn börjar med \(name) följt av ett bindestreck."
        case (.database, _):
            return "Filen \(name) är inte en vanlig privat fil. Den kan vara för stor, en länk eller läsbar för andra."
        case (.content, .shortcuts), (.legacy, .shortcuts):
            return "Filen \(name) går inte att läsa som Reprises kortkommandon. Den kan vara skadad eller komma från ett annat program."
        case (.content, .links), (.legacy, .links):
            return "Filen \(name) går inte att läsa som Reprises kopplingar. Den kan vara skadad eller komma från ett annat program."
        case (.newer, .shortcuts):
            return "Filen är sparad av en nyare version av Reprise, och den här versionen kan inte läsa den. "
                + "Starta den nyare versionen för att använda kortkommandona. Filen är orörd och ska inte bytas ut."
        case (.newer, .links):
            return "Listan är sparad av en nyare version av Reprise, och den här versionen kan inte läsa den. "
                + "Starta den nyare versionen för att använda kopplingarna. Listan är orörd och ska inte bytas ut."
        case (.unknown, _):
            return "Reprise hittar inget fel på filen nu, så hindret kan ha varit tillfälligt. Välj Försök igen."
        }
    }

    static func confirmTitle(_ file: File) -> String {
        switch file {
        case .shortcuts: "Börja om med förvalda kortkommandon?"
        case .links: "Börja om med en tom lista?"
        }
    }

    static func confirmMessage(_ file: File) -> String {
        switch file {
        case .shortcuts:
            "Filen med de sparade kortkommandona flyttas till en egen mapp i mappen Reprise, med dagens datum och "
                + "klockslag i namnet. Inget raderas. Reprise använder sedan de förvalda kortkommandona, och du kan ändra "
                + "dem här igen. Du kan lägga tillbaka filen för hand när Reprise är avslutat."
        case .links:
            "Listan med sparade kopplingar flyttas till en egen mapp i mappen Durable i mappen Reprise, med dagens datum "
                + "och klockslag i namnet. Inget raderas. Fönster som är kopplade nu förblir kopplade så länge Reprise är "
                + "igång. De sparas igen när du kopplar eller placerar dem på nytt. Du kan lägga tillbaka filerna för hand "
                + "när Reprise är avslutat."
        }
    }

    static func moved(to folder: String, _ file: File) -> String {
        switch file {
        case .shortcuts: "De förvalda kortkommandona gäller nu. Den gamla filen ligger i mappen \(folder)."
        case .links: "Listan är tom. Den gamla ligger i mappen \(folder) i mappen Durable."
        }
    }

    /// The file is out of the way, but the shortcuts could still not be read in.
    static func movedButUnread(to folder: String) -> String {
        "Den gamla filen ligger i mappen \(folder), men kortkommandona kunde ännu inte läsas in. Välj Försök igen."
    }

    static let notMovedTitle = "Den gamla filen kunde inte flyttas"

    static func notMovedMessage(_ file: File) -> String {
        let folder = file == .shortcuts ? "Reprise" : "Durable"
        let label = file == .shortcuts ? ShortcutStore.asideLabel : DurableStore.asideLabel
        return "Inget har raderats. Filen kan ha ändrats sedan den lästes. Titta i mappen \(folder) innan du försöker "
            + "igen. Det som redan har flyttats ligger i en mapp vars namn börjar med \(label)."
    }
}

/// Starting over with one file from the settings, in the steps of the start dialog: ask once more, move, and say
/// where the old file went. Tests replace the three parts that reach the screen.
@MainActor
struct SavedFileRepair {
    enum Outcome: Equatable {
        case cancelled
        /// With the name of the folder that now holds the old file.
        case moved(String)
        case notMoved
    }

    var confirm: (_ title: String, _ message: String, _ button: String) -> Bool
    var tell: (_ title: String, _ message: String) -> Void
    var show: (URL) -> Void

    /// The caller reads the file again afterwards, whatever the outcome.
    func startOver(_ file: SavedFileTrouble.File, setAside: () throws -> String) -> Outcome {
        guard confirm(SavedFileTrouble.confirmTitle(file), SavedFileTrouble.confirmMessage(file),
                      SavedFileTrouble.confirmButton) else { return .cancelled }
        do { return .moved(try setAside()) }
        catch {
            tell(SavedFileTrouble.notMovedTitle, SavedFileTrouble.notMovedMessage(file))
            return .notMoved
        }
    }

    /// The question and the answer as ordinary dialogs of the app, on top of the settings panel.
    static func live(_ owner: AppDelegate) -> SavedFileRepair {
        SavedFileRepair(confirm: { title, message, button in
            var agreed = false
            owner.performFromSettings {
                agreed = $0.prompt(title, message: message, button: button, cancel: true, destructive: true) != nil
            }
            return agreed
        }, tell: { title, message in
            owner.performFromSettings { _ = $0.prompt(title, message: message, button: "OK") }
        }, show: { folder in
            // A folder that is missing shows the one above it.
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue {
                NSWorkspace.shared.open(folder)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([folder.deletingLastPathComponent()])
            }
        })
    }
}
