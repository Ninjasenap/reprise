import Foundation
import Testing
@testable import RepriseMac

@Suite struct RecoveryMatchTests {
    private let file = URL(fileURLWithPath: "/Fixtures/My Report.docx", isDirectory: false)
    private let match = "file:///Fixtures/My%20Report.docx"
    private let other = "file:///Fixtures/Other.docx"
    private let composed = "file:///Fixtures/%C3%85rsm%C3%B6te.docx"
    private let decomposed = "file:///Fixtures/A%CC%8Arsmo%CC%88te.docx"

    @Test func canonicalURLsPreserveEachSwedishSpelling() throws {
        let nfc = try #require(URL(string: composed, encodingInvalidCharacters: false))
        let nfd = try #require(URL(string: decomposed, encodingInvalidCharacters: false))
        #expect(nfc.path == nfd.path)
        #expect(!nfc.path.utf8.elementsEqual(nfd.path.utf8))
        #expect(nfc.absoluteString != nfd.absoluteString)
        #expect(ManagedWindow.recoverableIndex([composed], file: nfc) == 0)
        #expect(ManagedWindow.recoverableIndex([decomposed], file: nfd) == 0)
        #expect(ManagedWindow.recoverableIndex([composed], file: nfd) == nil)
    }

    @Test func combiningMarksCannotHideUnsafeSeparatorsInAnyWindow() throws {
        for prefix in ["../", "./", "/"] {
            let raw = "file:///Fixtures/" + prefix + "%CC%81Other.docx"
            let invalid = try #require(URL(string: raw, encodingInvalidCharacters: false))
            #expect(ManagedWindow.recoverableIndex([match, raw], file: file) == nil)
            #expect(ManagedWindow.recoverableIndex([raw], file: invalid) == nil)
        }
        let valid = "file:///Fixtures/%CC%81Other.docx"
        #expect(ManagedWindow.recoverableIndex([match, valid], file: file) == 0)
    }

    private func lookup(_ documents: [String?], target: String, verdict: Bool = true) throws
        -> (index: Int?, probes: [[String]]) {
        let url = try #require(URL(string: target, encodingInvalidCharacters: false))
        var probes: [[String]] = []
        let index = ManagedWindow.recoverableIndex(documents, file: url) {
            probes.append([$0.absoluteString, $1.absoluteString])
            return verdict
        }
        return (index, probes)
    }

    @Test func differentBytesRequirePositiveFileIdentityInEitherDirection() throws {
        for (raw, target) in [(composed, decomposed), (decomposed, composed)] {
            let accepted = try lookup([other, raw], target: target)
            #expect(accepted.index == 1)
            #expect(accepted.probes == [[raw, target]])
            let denied = try lookup([other, raw], target: target, verdict: false)
            #expect(denied.index == nil)
            #expect(denied.probes == [[raw, target]])
            let exact = try lookup([other, target], target: target, verdict: false)
            #expect(exact.index == 1)
            #expect(exact.probes.isEmpty)
        }
    }

    @Test func neverProbesUnrelatedAmbiguousOrNoncanonicalPaths() throws {
        let bad = "file:///Fixtures/%c3%85rsm%C3%B6te.docx"
        let alias = "file:///Elsewhere/%C3%85rsm%C3%B6te.docx"
        let cases: [[String?]] = [[other], [composed, nil], [composed, composed], [composed, decomposed],
                                  [decomposed, composed], [composed, alias], [composed, bad], [bad]]
        for documents in cases {
            let result = try lookup(documents, target: decomposed)
            #expect(result.index == nil)
            #expect(result.probes.isEmpty)
        }
        let badTarget = try lookup([decomposed], target: bad)
        #expect(badTarget.index == nil)
        #expect(badTarget.probes.isEmpty)
    }

    @Test func selectsTheOnlyMatch() {
        #expect(ManagedWindow.recoverableIndex([match], file: file) == 0)
        #expect(ManagedWindow.recoverableIndex([other, match], file: file) == 1)
    }

    @Test func refusesNoMatchAndDuplicates() {
        #expect(ManagedWindow.recoverableIndex([], file: file) == nil)
        #expect(ManagedWindow.recoverableIndex([other], file: file) == nil)
        #expect(ManagedWindow.recoverableIndex([match, match], file: file) == nil)
    }

    @Test(arguments: [
        nil, "", "not a url", "/Fixtures/Other.docx", "file:Other.docx",
        "https://example.com/Other.docx", "file://server/Fixtures/Other.docx",
        "file:///Fixtures/Other.docx?version=1", "file:///Fixtures/Other.docx#part",
        "file:///Fixtures/Folder/", "file:///Fixtures/../Other.docx",
        "file:////Fixtures/Other.docx", "file:///Fixtures%2FOther.docx",
        "file:///Fixtures/%00.docx", "file:///Fixtures/%FF.docx", "file:///Fixtures/%0A.docx",
        "file:///Fixtures/%252F.docx", "file:///Fixtures/%2E/Other.docx", "file:///Fixtures/%4Fther.docx",
        "file:///Fixtures/my%20report.docx",
        "file:///System/Volumes/Data/Fixtures/My%20Report.docx",
    ] as [String?])
    func uncertainLocationRefusesDespiteMatch(_ uncertain: String?) {
        #expect(ManagedWindow.recoverableIndex([match, uncertain], file: file) == nil)
        #expect(ManagedWindow.recoverableIndex([uncertain, match], file: file) == nil)
    }
}

@MainActor
extension RecoveryMatchTests {
    // The window server uses a top-left origin. The expected frame uses AppKit coordinates.
    private var frame: CGRect { CGRect(x: 10, y: 780, width: 300, height: 200) }

    private func surface(pid: Int32 = 42, x: Double = 10, layer: Int = 0,
                         alpha: Double = 1, onScreen: Bool = true) -> [String: Any] {
        var result: [String: Any] = [
            "kCGWindowOwnerPID": NSNumber(value: pid),
            "kCGWindowLayer": layer,
            "kCGWindowAlpha": alpha,
            "kCGWindowBounds": ["X": x, "Y": 20.0, "Width": 300.0, "Height": 200.0] as NSDictionary,
        ]
        // The window server omits this key for off-screen surfaces.
        if onScreen { result["kCGWindowIsOnscreen"] = true }
        return result
    }

    private func visible(_ surfaces: [[String: Any]]) -> Bool {
        ManagedWindow.uniquelyVisible(pid: 42, frame: frame, primaryTop: 1000, surfaces: surfaces)
    }

    @Test func acceptsOneVisibleSurface() {
        #expect(visible([surface()]))
        #expect(visible([surface(pid: 7), surface(), surface(x: 600), surface(layer: 25)]))
    }

    @Test func refusesAbsentOrInvisibleSurface() {
        #expect(!visible([]))
        #expect(!visible([surface(pid: 7)]))
        #expect(!visible([surface(x: 600)]))
        #expect(!visible([surface(layer: 25)]))
        #expect(!visible([surface(alpha: 0)]))
        #expect(!visible([surface(onScreen: false)]))
    }

    @Test func refusesDuplicateGeometry() {
        #expect(!visible([surface(), surface()]))
        #expect(!visible([surface(), surface(onScreen: false)]))
        #expect(!visible([surface(x: 11, onScreen: false), surface()]))
    }

    @Test func refusesMalformedGeometryAndOpacity() {
        #expect(!visible([surface(alpha: .infinity)]))
        #expect(!visible([surface(alpha: .nan)]))
        #expect(!visible([surface(), surface(x: .nan)]))
    }

    @Test(arguments: ["kCGWindowOwnerPID", "kCGWindowLayer", "kCGWindowAlpha", "kCGWindowBounds"])
    func refusesIncompleteMetadata(_ key: String) {
        var broken = surface(x: 600)
        broken[key] = nil
        #expect(!visible([surface(), broken]))
    }
}
