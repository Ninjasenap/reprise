import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

private typealias Mode = ProjectBrowser.Preview.Mode

private let links = ["https://b.example.test/second", "https://a.example.test/first"]
private let chatLink = "https://chatgpt.com/c/00000000-0000-4000-8000-000000000001"

private struct PlainError: Error {}

/// Stands in for a system or framework error whose text may contain private details.
private struct ExternalError: LocalizedError {
    static let marker = "synthetic-secret-marker"
    var errorDescription: String? { Self.marker }
}

/// Records visible effects only, so the number of checks and validations stays free to change.
@MainActor
private final class Probe {
    enum Effect: Equatable { case word, browser, send(Int) }

    private(set) var effects: [Effect] = []
    var isCurrent = true
    var isPreviewValid = true
    /// Runs inside each effect, to change the state or throw.
    var react: @MainActor (Probe, Effect) throws -> Void = { _, _ in }

    private func perform(_ effect: Effect) throws {
        effects.append(effect)
        try react(self, effect)
    }

    func run(_ resources: ProjectResources, _ mode: Mode?) async throws -> String {
        try await ResourceRecall.sequence(
            resources,
            mode: mode,
            check: { if !self.isCurrent { throw Desktop.Problem.changed } },
            validateBrowser: { if !self.isPreviewValid { throw Desktop.Problem.changed } },
            showWord: { try self.perform(.word) },
            showBrowser: { () async throws -> Int in
                try self.perform(.browser)
                return 7
            },
            sendLinks: { (window: Int) async throws -> Bool in
                try self.perform(.send(window))
                return true
            }
        )
    }

    func error(_ resources: ProjectResources, _ mode: Mode?) async -> (any Error)? {
        do {
            _ = try await run(resources, mode)
            return nil
        } catch {
            return error
        }
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ResourceRecallTests {
    private func fixture(
        word: Bool = true, tabs: [String] = links, chat: String? = nil
    ) throws -> ProjectResources {
        let document = URL(fileURLWithPath: "/synthetic/Plan.docx", isDirectory: false)
        return try ProjectResources(tabs: tabs, chat: chat, document: word ? document : nil)
    }

    private func isChanged(_ error: (any Error)?) -> Bool {
        guard let error, case Desktop.Problem.changed = error else { return false }
        return true
    }

    private func listedLinks(_ resources: ProjectResources, _ mode: Mode?) -> [String] {
        ResourceRecall.describe(resources, mode: mode)
            .split(separator: "\n").map(String.init).filter { $0.hasPrefix("https://") }
    }

    @Test func effectsRunInOrderAndSkipMissingResources() async throws {
        let modes: [Mode] = [.launch, .send]
        for mode in modes {
            let both = Probe()
            let status = try await both.run(fixture(), mode)
            #expect(both.effects == [.word, .browser, .send(7)])
            #expect(status.contains("Word") && status.contains("Edge"))
            #expect(!status.contains("https://"))

            let edgeOnly = Probe()
            _ = try await edgeOnly.run(fixture(word: false), mode)
            #expect(edgeOnly.effects == [.browser, .send(7)])
        }

        let wordOnly = Probe()
        wordOnly.isPreviewValid = false
        let status = try await wordOnly.run(fixture(tabs: []), nil)
        #expect(wordOnly.effects == [.word])
        #expect(!status.contains("Edge"))

        let empty = Probe()
        _ = try await empty.run(.empty, .launch)
        #expect(empty.effects.isEmpty)
    }

    @Test func reusedAndRecoveredWindowsReceiveNoLinks() async throws {
        let modes: [Mode] = [.reuse, .recovered]
        for mode in modes {
            let probe = Probe()
            _ = try await probe.run(fixture(chat: chatLink), mode)
            #expect(probe.effects == [.word, .browser])
        }
    }

    @Test func unconfirmedBrowserStopsBeforeWord() async throws {
        let modes: [Mode?] = [.uncertain, nil]
        for mode in modes {
            let probe = Probe()
            let failure = try await probe.error(fixture(), mode) as? ResourceRecall.Failure
            #expect(failure == .unconfirmed)
            #expect(probe.effects.isEmpty)
        }
    }

    @Test func staleStateBeforeStartHasNoEffects() async throws {
        let staleWorkspace = Probe()
        staleWorkspace.isCurrent = false
        let workspaceError = try await staleWorkspace.error(fixture(), .launch)
        #expect(isChanged(workspaceError))
        #expect(staleWorkspace.effects.isEmpty)

        let stalePreview = Probe()
        stalePreview.isPreviewValid = false
        let previewError = try await stalePreview.error(fixture(), .launch)
        #expect(isChanged(previewError))
        #expect(stalePreview.effects.isEmpty)
    }

    @Test func previewIsRevalidatedAfterWord() async throws {
        let probe = Probe()
        probe.react = { probe, effect in
            if effect == .word { probe.isPreviewValid = false }
        }
        let error = try await probe.error(fixture(), .recovered)
        #expect(isChanged(error))
        #expect(probe.effects == [.word])
    }

    @Test func staleWorkspaceAfterBrowserSuppressesLinks() async throws {
        let probe = Probe()
        probe.react = { probe, effect in
            if effect == .browser { probe.isCurrent = false }
        }
        let error = try await probe.error(fixture(), .send)
        #expect(isChanged(error))
        #expect(probe.effects == [.word, .browser])
    }

    @Test func staleWorkspaceTakesPrecedenceOverTheErrorItCaused() async throws {
        let probe = Probe()
        probe.react = { probe, effect in
            guard effect == .browser else { return }
            probe.isCurrent = false
            throw ExternalError()
        }
        let error = try await probe.error(fixture(), .send)
        #expect(isChanged(error))
    }

    @Test func edgeFailureStillReportsThatWordIsShown() async throws {
        let stages: [Probe.Effect] = [.browser, .send(7)]
        for stage in stages {
            let probe = Probe()
            probe.react = { _, effect in if effect == stage { throw PlainError() } }
            let failure = try await probe.error(fixture(), .launch) as? ResourceRecall.Failure
            #expect(failure == .partial(reason: nil))
            #expect(failure?.errorDescription?.contains("Word") == true)
            #expect(probe.effects.last == stage)
        }
    }

    /// Fails if the sequence forwards the description of any LocalizedError.
    /// Only known Reprise errors may contribute text, with or without Word shown.
    @Test func externalErrorTextIsNeverReflected() async throws {
        let stages: [Probe.Effect] = [.word, .browser, .send(7)]
        for includesWord in [true, false] {
            for stage in stages where includesWord || stage != .word {
                let probe = Probe()
                probe.react = { _, effect in if effect == stage { throw ExternalError() } }
                let result = try await probe.error(fixture(word: includesWord), .launch)
                let error = try #require(result)
                #expect(!error.localizedDescription.contains(ExternalError.marker))
                #expect(!String(reflecting: error).contains(ExternalError.marker))
                #expect(probe.effects.last == stage)
            }
        }
    }

    @Test func previewListsExactlyTheLinksThatWillBeSent() throws {
        let separateChat = try fixture(chat: chatLink)
        let savedChat = try fixture(tabs: [chatLink] + links, chat: chatLink)
        let sending: [Mode] = [.launch, .send]
        for mode in sending {
            #expect(listedLinks(separateChat, mode) == links + [chatLink])
            #expect(listedLinks(savedChat, mode) == [chatLink] + links)
        }

        let silent: [Mode?] = [.reuse, .recovered, .uncertain, nil]
        for mode in silent {
            #expect(!ResourceRecall.describe(separateChat, mode: mode).contains("https://"))
        }
    }

    @Test func selectionCanOnlyDropWholeGroups() throws {
        let saved = try fixture(chat: chatLink)
        let allowed = [saved, try fixture(word: false, chat: chatLink), try fixture(tabs: []), .empty]
        #expect(allowed.allSatisfy { $0.isSelection(of: saved) })

        let changed = [
            try fixture(), try fixture(tabs: [], chat: chatLink),
            try fixture(tabs: Array(links.reversed()), chat: chatLink),
            try fixture(tabs: links + links, chat: chatLink),
            try ProjectResources(tabs: [], chat: nil, document: URL(fileURLWithPath: "/synthetic/Other.docx", isDirectory: false))
        ]
        #expect(changed.allSatisfy { !$0.isSelection(of: saved) })
    }

    @Test func catalogueChangeInvalidatesDelayedRecall() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let desktop = try Desktop(directory: folder)
        let editor = try Desktop(directory: folder)
        try editor.configure(editor.active.id) { $0.resources = try fixture(chat: chatLink) }
        // A no-op request is safe even if a future regression removes the guard.
        await #expect(throws: Desktop.Problem.changed) {
            _ = try await ResourceRecall.run(resources: .empty, preview: nil, desktop: desktop, stillCurrent: { true })
        }
        #expect(desktop.revision == 1)
        #expect(try Desktop(directory: folder).book == editor.book)
    }
}
