import Foundation
import Testing
@testable import RepriseApp

/// Synthetic property lists. The running test bundle is never taken for the app.
struct AboutTests {
    @Test func nameVersionAndBuildComeFromTheBundle() {
        let about = AboutInfo(info: ["CFBundleName": "Reprise", "CFBundleDisplayName": "Reprise",
                                     "CFBundleShortVersionString": "9.8.7", "CFBundleVersion": "65"])
        #expect(about.name == "Reprise" && about.version == "9.8.7" && about.build == "65")
        #expect(about.rows.map(\.label) == ["Namn", "Version", "Bygge"])
        #expect(about.rows.map(\.value) == ["Reprise", "9.8.7", "65"])
        #expect(about.summary == "Version 9.8.7, bygge 65")
        #expect(AboutInfo.title == "Om Reprise")
    }

    @Test func aCopyWithoutABundleSaysThatTheVersionIsUnknown() {
        for info: [String: Any] in [[:], ["CFBundleShortVersionString": " ", "CFBundleVersion": 3, "CFBundleName": ""]] {
            let about = AboutInfo(info: info)
            #expect(about.name == "Reprise" && about.version == nil && about.build == nil)
            #expect(about.rows.map(\.value) == ["Reprise", "Okänd", "Okänd"])
            #expect(about.summary == "Version okänd, bygge okänd")
        }
        #expect(AboutInfo(info: ["CFBundleName": "Annat"]).name == "Annat")
    }

    /// The numbers that the packaged app will show are the ones in its property list.
    @Test func thePackagedPropertyListHasAllThree() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Packaging/Info.plist")
        let list = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
        let about = AboutInfo(info: try #require(list as? [String: Any]))
        #expect(about.name == "Reprise")
        #expect(about.version?.wholeMatch(of: /\d+\.\d+\.\d+/) != nil)
        #expect(about.build?.wholeMatch(of: /\d+/) != nil)
    }
}
