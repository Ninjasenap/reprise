import Foundation
import RepriseCore

/// Saves the reviewed, currently linked Word document as the active project's document.
/// The caller owns signed verification, live window checks and all presentation.
@MainActor
enum LinkedWordCapture {
    enum Outcome: Equatable {
        case cancelled, unchanged, visit(DocumentVisit), saved, unconfirmed
    }

    /// `generation` is the caller's display generation, which `current` must also recheck.
    /// Stale state throws. Only a declined question returns `.cancelled`.
    static func run<Review>(
        desktop: Desktop,
        generation: UInt64,
        current: @MainActor () -> Bool,
        consent: @MainActor () throws -> Bool,
        inspect: @MainActor () async throws -> (file: URL, review: Review),
        approve: @MainActor (URL?, URL) throws -> Bool,
        confirm: @MainActor (Review) async throws -> Bool,
        validateFile: @MainActor (Review) throws -> Void
    ) async throws -> Outcome {
        let book = desktop.book
        let project = desktop.active
        let revision = desktop.revision
        let visit = desktop.visit
        let manual = desktop.manualGeneration

        func checkScope() throws {
            guard current(), desktop.book == book, desktop.active.id == project.id,
                  desktop.revision == revision, desktop.visit == visit,
                  desktop.manualGeneration == manual else { throw Desktop.Problem.changed }
            try Task.checkCancellation()
        }

        func check() throws {
            try checkScope()
            try desktop.confirmCatalogue()
            try checkScope()
        }

        try check()
        guard try consent() else { return .cancelled }
        try check()

        let (file, review) = try await inspect()
        try check()

        let saved = project.options.resources.document
        if let saved, saved == file, saved.absoluteString.utf8.elementsEqual(file.absoluteString.utf8) { return .unchanged }
        if let plan = DocumentVisit(file: file, book: book, revision: revision,
                                    visit: visit, display: generation) {
            return .visit(plan)
        }
        // Shared ownership and spelling variants are refused without naming the other path.
        guard !NewDocumentReference.alreadySaved(file, in: book) else {
            throw Desktop.Problem.savedDocument
        }
        guard let reference = NewDocumentReference(file: file, book: book, revision: revision,
                                                   visit: visit, generation: generation)
        else { throw Desktop.Problem.changed }

        guard try approve(saved, file) else { return .cancelled }
        try check()
        guard try await confirm(review) else { throw Desktop.Problem.changed }
        try check()

        guard let resources = reference.resources(in: desktop.book, revision: desktop.revision,
                                                  visit: desktop.visit, generation: generation)
        else { throw Desktop.Problem.changed }

        // Keep the original file pin alive until the synchronous save has returned.
        return try withExtendedLifetime(review) {
            try validateFile(review)
            try check()
            do {
                try desktop.configure(project.id) { $0.resources = resources }
                return .saved
            } catch {
                // Storage may have committed the write. Never replay it automatically.
                return .unconfirmed
            }
        }
    }
}
