import Darwin
import Foundation

/// Lists the names of existing Edge profile directories, only when the user asks for them.
/// Never opens a profile directory's contents, so nothing here identifies an account.
package enum ProfilePicker {
    package enum Failure: String, LocalizedError {
        case missing = "Reprise hittade ingen Edge-mapp på den vanliga platsen. Starta Edge en gång, eller ange profilmappen själv med Lägg till profil…"
        case unreadable = "Reprise kunde inte läsa Edge-mappen säkert. Ange profilmappen själv med Lägg till profil…"
        case blocked = "macOS hindrar Reprise från att läsa Edges mapp, eftersom den hör till en annan app. Ange profilmappen själv med Lägg till profil…"
        case empty = "Reprise hittade inga profilmappar som heter Default eller Profile följt av ett nummer. Ange profilmappen själv med Lägg till profil…"
        case tooMany = "Edge-mappen innehåller för många objekt för att visas säkert. Ange profilmappen själv med Lägg till profil…"
        case gone = "Profilmappen finns inte längre. Inget sparades. Öppna menyn igen."

        package var errorDescription: String? { rawValue }
    }

    static let maximumEntries = 4096
    static let maximumDirectories = 128

    private static var standardRoot: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Microsoft Edge", isDirectory: true)
    }

    package static func scan() throws -> [ProfileDirectory] { try scan(in: standardRoot) }

    /// Check a chosen directory again right before it is saved.
    package static func confirm(_ directory: ProfileDirectory) throws { try confirm(directory, in: standardRoot) }

    static func confirm(_ directory: ProfileDirectory, in root: URL) throws {
        do { try ProfileLauncher.requireExisting(directory, in: root) }
        catch ProfileLauncher.Failure.blocked { throw Failure.blocked }
        catch { throw Failure.gone }
    }

    /// macOS app data protection answers EPERM. Ordinary file permissions answer EACCES.
    static func failure(for code: Int32) -> Failure {
        switch code {
        case ENOENT: .missing
        case EPERM: .blocked
        default: .unreadable
        }
    }

    /// `root` must be a physical path, because a symlink in any component is refused.
    /// Exceeding a limit is an error, so a partial list is never presented as complete.
    static func scan(in root: URL, maximumEntries: Int = ProfilePicker.maximumEntries,
                     maximumDirectories: Int = ProfilePicker.maximumDirectories) throws -> [ProfileDirectory] {
        let descriptor = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard descriptor >= 0 else { throw failure(for: errno) }
        guard let stream = fdopendir(descriptor) else {
            close(descriptor)
            throw Failure.unreadable
        }
        // Also closes the descriptor, which the stream now owns.
        defer { closedir(stream) }

        var found: [ProfileDirectory] = []
        var entries = 0
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                guard errno == 0 else { throw failure(for: errno) }
                break
            }
            entries += 1
            guard entries <= maximumEntries else { throw Failure.tooMany }
            guard let name = entryName(entry),let directory = ProfileDirectory(name) else { continue }
            var info = stat()
            guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid() else { continue }
            guard found.count < maximumDirectories else { throw Failure.tooMany }
            found.append(directory)
        }
        // Default first, then by number. Numbers have no leading zeros, so length orders them.
        return found.sorted {
            if $0.name == "Default" || $1.name == "Default" { return $0.name == "Default" && $1.name != "Default" }
            return ($0.name.utf8.count, $0.name) < ($1.name.utf8.count, $1.name)
        }
    }

    /// Directory records have variable length, so never copy a whole `dirent`.
    private static func entryName(_ entry:UnsafeMutablePointer<dirent>) -> String? {
        guard let offset = MemoryLayout<dirent>.offset(of: \dirent.d_name) else { return nil }
        let bytes = UnsafeRawBufferPointer(start: UnsafeRawPointer(entry) + offset, count: Int(entry.pointee.d_namlen))
        return String(bytes: bytes, encoding: .utf8)
    }
}
