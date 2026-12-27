import Foundation
import Testing
@testable import RepriseCore

struct AppLinkTests {
    private let id = "test.example.editor"
    private func app(_ name: String) throws -> InstalledApp {
        try #require(InstalledApp(canonicalURL: URL(fileURLWithPath: "/Fixture/\(name).app",
                                                   isDirectory: true), bundleID: id))
    }

    @Test func collisionRequiresExplicitVerifiedInstallation() throws {
        let a = try app("A"), b = try app("B")
        #expect(throws: AppLinkFailure.collision) {
            try AppLink.resolve(bundleID: id, binding: nil, candidates: [a, b],
                                requirement: nil, evidence: nil)
        }
        let match = try AppLink.resolve(bundleID: id, binding: b, candidates: [a, b],
                                        requirement: nil, evidence: nil)
        #expect(match.app == b)
        #expect(throws: AppLinkFailure.notInstalled) {
            try AppLink.resolve(bundleID: id, binding: b, candidates: [a], requirement: nil, evidence: nil)
        }
        #expect(InstalledApp(canonicalURL: URL(string: "file://invalid.test/A.app")!, bundleID: id) == nil)
    }

    @Test func rejectUnverifiedDocumentAndConversationRoutes() throws {
        let a = try app("A"), b = try app("B")
        for scope in [AppScope.account(id: "word"), .account(id: "chat"), .browserProfile(id: "edge")] {
            let negatives: [ScopeEvidence?] = [nil, ScopeEvidence(app: b, scope: scope),
                                               ScopeEvidence(app: a, scope: .account(id: "other"))]
            for evidence in negatives {
                #expect(throws: AppLinkFailure.scopeUnverified) {
                    try AppLink.resolve(bundleID: id, binding: a, candidates: [a, b],
                                        requirement: scope, evidence: evidence)
                }
            }
            let valid = try AppLink.resolve(bundleID: id, binding: a, candidates: [b, a],
                                            requirement: scope, evidence: .init(app: a, scope: scope))
            #expect(valid.scope == scope)
        }
    }

    @Test func uncertainEdgeProfileEmitsNoProjectURL() throws {
        let edge = try app("Edge")
        let target = try #require(URL(string: "https://project.invalid/example"))
        var emitted: [URL] = []
        func route(matchingProfileIDs: [String]) throws {
            // Simulate an adapter that supplies evidence only for a unique label match.
            let evidence = matchingProfileIDs.count == 1
                ? ScopeEvidence(app: edge, scope: .browserProfile(id: matchingProfileIDs[0]))
                : nil
            _ = try AppLink.resolve(bundleID: id, binding: edge, candidates: [edge],
                                    requirement: .browserProfile(id: "A"), evidence: evidence)
            emitted.append(target)
        }

        for matches in [[], ["A", "B"], ["B", "A"], ["B"], [" "]] {
            #expect(throws: AppLinkFailure.scopeUnverified) { try route(matchingProfileIDs: matches) }
            #expect(emitted.isEmpty)
        }
        try route(matchingProfileIDs: ["A"])
        #expect(emitted == [target])
    }
}
