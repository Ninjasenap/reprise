import Foundation
@testable import RepriseCore
import Testing

struct LocalPathTests {
    @Test func separatesWithoutNormalizingFileNames() throws {
        let names = ["\u{301}root", "e\u{301}", "\u{308}data", ".hidden", "..suffix"]
        let parts = try #require(LocalPath.components("/" + names.joined(separator: "/")))
        #expect(parts.map { Array($0.utf8) } == names.map { Array($0.utf8) })
    }

    @Test func rejectsAmbiguousOrRelativeComponents() {
        for path in ["", "/", "a/b", "//a", "/a/", "/a//b", "/a\0b", "/.", "/..", "/a/./b", "/a/../b",
                     "/a/../\u{301}b", "/a/./\u{301}b", "/a//\u{301}b"] {
            #expect(LocalPath.components(path) == nil)
        }
    }

    @Test func validatesBundleAndDocumentPathsAtRealSeparators() throws {
        func app(_ path: String, directory: Bool) -> InstalledApp? {
            InstalledApp(canonicalURL: URL(fileURLWithPath: path, isDirectory: directory), bundleID: "test.demo")
        }
        func document(_ path: String) throws -> ProjectResources {
            try ProjectResources(tabs: [], chat: nil, document: URL(fileURLWithPath: path, isDirectory: false))
        }
        let valid = "/Synthetic/\u{301}Demo"
        let bundle = try #require(app(valid + ".app", directory: false))
        #expect(app(valid + ".app/", directory: true) == bundle)
        _ = try document(valid + ".docx")
        for prefix in ["/Synthetic/../", "/Synthetic/./", "/Synthetic//"] {
            #expect(app(prefix + "\u{301}Demo.app", directory: true) == nil)
            #expect(throws: (any Error).self) { _ = try document(prefix + "\u{301}Demo.docx") }
        }
    }

    @Test(arguments: [
        ("/Volumes/Share/a", "/Volumes/Share", true), ("/Volumes/Share", "/Volumes/Share", true),
        ("/volumes/SHARE/a", "/Volumes/Share", true), ("/V/Caf\u{E9}/a", "/V/Cafe\u{301}", true),
        ("/V/S/\u{301}a", "/V/S", true), ("/V/Share2/a", "/V/Share", false),
        ("/V", "/V/Share", false), ("/V/a", "/", true), ("/V/a", "/X/../V", true), ("V/a", "/X", true),
    ])
    func nonlocalMount(path: String, mount: String, expected: Bool) {
        #expect(LocalPath.isOnNonlocalMount(path, nonlocalMounts: [mount]) == expected)
    }
}
