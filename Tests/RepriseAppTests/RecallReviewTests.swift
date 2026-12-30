import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

/// Every alert stays detached and invisible. Nothing here opens, moves or stores anything.
@MainActor
@Suite("Recall review")
struct RecallReviewTests {
    private let edgeTitle = "Visa flikarna i Edge"
    private let wordTitle = "Visa dokumentet i Word"
    private let summary = "Word · Sample.docx\nEdge · https://example.test/one"

    init() { _ = NSApplication.shared }

    private func columns() throws -> ZoneTemplate {
        try ZoneTemplate(name: "26/37/37", widths: [26, 37, 37], rows: 1)
    }

    private func resources(word: Bool = true, edge: Bool = true) throws -> ProjectResources {
        try ProjectResources(tabs: edge ? ["https://example.test/one"] : [], chat: nil,
                             document: word ? URL(fileURLWithPath: "/synthetic/Sample.docx", isDirectory: false) : nil)
    }

    private func makeReview(project: String = "Fixture", apps: [String] = ["Testapp"], display: String = "Testskärm",
                            saved: ZoneTemplate? = nil, explicit: ZoneTemplate? = nil,
                            resources: ProjectResources = .empty, edgeAvailable: Bool = true,
                            missing: Bool = false, canArrange: Bool = true, summary: String? = nil) throws -> RecallReview {
        var book = try ProjectBook(names: ["Fixture"])
        var settings = ProjectOptions.empty
        if let saved { try settings.setTemplate(saved) }
        try book.setOptions(settings, for: book.active)
        let placement = RecallPlacement(project: book.projects[0], display: nil, explicit: explicit)
        let options = RecallOptions(resources: resources, edgeTitle: edgeTitle, edgeAvailable: edgeAvailable)
        return RecallReview(project: project, apps: apps, placement: placement, display: display,
                            area: CGSize(width: 1600, height: 1000), missing: missing, options: options,
                            canArrange: canArrange, summary: summary)
    }

    private func views<T: NSView>(_ type: T.Type, in review: RecallReview) -> [T] {
        var pending: [NSView] = [review.alert.accessoryView].compactMap { $0 }
        var found: [T] = []
        while let view = pending.popLast() {
            if let match = view as? T { found.append(match) }
            pending += view.subviews
        }
        return found
    }

    private func box(_ title: String, in review: RecallReview) throws -> NSButton {
        let match = views(NSButton.self, in: review).first { $0.title == title }
        return try #require(match)
    }

    private func approve(_ review: RecallReview, _ response: NSApplication.ModalResponse) throws
        -> (resources: ProjectResources, layout: ZoneTemplate?) {
        let selection = try review.selection(response)
        return try #require(selection)
    }

    private func rejects(_ review: RecallReview, _ responses: [NSApplication.ModalResponse]) throws -> Bool {
        for response in responses where try review.selection(response) != nil { return false }
        return true
    }

    @Test func explicitLayoutIsCheckedWithOrderAndDiagram() throws {
        let template = try columns()
        let review = try makeReview(explicit: template)
        let arrange = try #require(review.arrange)
        #expect(arrange.state == .on)
        #expect(try box(arrange.title, in: review) === arrange)
        #expect(views(LayoutDiagram.self, in: review).count == 1)
        #expect(review.alert.informativeText.contains("Vald layout · 26/37/37"))
        #expect(review.alert.informativeText.contains(ZoneOrder(template: template).guidance))
        #expect(!review.alert.window.isVisible)
        review.alert.layout()
        #expect(review.alert.window.defaultButtonCell == nil)
        #expect(review.alert.buttons.first?.keyEquivalent == "")
        // Without resources there is nothing to skip.
        #expect(!review.canChoose)
        #expect(review.alert.buttons.map(\.title) == ["Byt arbetsyta", "Avbryt"])
        #expect(try rejects(review, [.alertSecondButtonReturn, .alertThirdButtonReturn]))
        let approved = try approve(review, .alertFirstButtonReturn)
        #expect(approved.resources == .empty)
        #expect(approved.layout == template)
        arrange.state = .off
        #expect(try approve(review, .alertFirstButtonReturn).layout == nil)
    }

    @Test func inferredThirdsRequireAnActiveChoice() throws {
        let thirds = ZoneTemplate.preset(.thirds)
        let review = try makeReview(saved: thirds)
        #expect(review.alert.informativeText.contains("Tre lika breda kolumner"))
        let arrange = try #require(review.arrange)
        #expect(arrange.state == .off)
        #expect(try approve(review, .alertFirstButtonReturn).layout == nil)
        arrange.state = .on
        #expect(try approve(review, .alertFirstButtonReturn).layout == thirds)
    }

    @Test func repeatedLayoutKeepsReturnDisarmedAndEscapeCancels() throws {
        let review = try makeReview(explicit: try columns(), resources: try resources(), summary: summary)
        review.alert.layout()
        review.alert.layout()
        #expect(review.alert.buttons.map(\.title) == ["Byt med mina val", "Avbryt", "Byt utan att öppna"])
        #expect(review.alert.buttons.map(\.keyEquivalent) == ["", "\u{1b}", ""])
        #expect(review.alert.window.defaultButtonCell == nil)
        #expect(!review.alert.window.isVisible)
        #expect(try rejects(review, [.alertSecondButtonReturn, .cancel, .stop, .abort]))
    }

    @Test func previewShowsBothGroupsAndSelectionIsExact() throws {
        let template = try columns()
        let review = try makeReview(explicit: template, resources: try resources(), summary: summary)
        let text = views(NSTextView.self, in: review).map(\.string).joined()
        #expect(text.contains("Word · Sample.docx"))
        #expect(text.contains("Edge · https://example.test/one"))
        let all = try resources(), edgeOnly = try resources(word: false)
        #expect(try approve(review, .alertFirstButtonReturn).resources == all)
        try box(wordTitle, in: review).state = .off
        #expect(try approve(review, .alertFirstButtonReturn).resources == edgeOnly)
        // Skipping resources is separate from the arrangement choice.
        let skipped = try approve(review, .alertThirdButtonReturn)
        #expect(skipped.resources == .empty)
        #expect(skipped.layout == template)
    }

    @Test(arguments: [nil, ""] as [String?])
    func undescribedResourcesFailClosed(text: String?) throws {
        let review = try makeReview(explicit: try columns(), resources: try resources(), summary: text)
        #expect(review.alert.buttons.map(\.isEnabled) == [false, true, false])
        #expect(review.alert.informativeText == "Innehållet kunde inte visas. Avbryt och försök igen.")
        #expect(try rejects(review, [.alertFirstButtonReturn, .alertSecondButtonReturn, .alertThirdButtonReturn]))
    }

    @Test(arguments: [true, false])
    func unavailableArrangementOffersNoLayout(missing: Bool) throws {
        let review = try makeReview(explicit: try columns(), missing: missing, canArrange: missing)
        #expect(review.arrange == nil)
        #expect(views(LayoutDiagram.self, in: review).isEmpty)
        let notice = missing ? "Fönsterstyrning saknas." : "Fönstrens placering behålls."
        #expect(review.alert.informativeText.contains(notice))
        #expect(try approve(review, .alertFirstButtonReturn).layout == nil)
    }

    @Test func uncertainEdgeCannotBeSelected() throws {
        let review = try makeReview(resources: try resources(word: false), edgeAvailable: false, summary: summary)
        let edge = try box(edgeTitle, in: review)
        #expect(!edge.isEnabled && edge.state == .off)
        #expect(!review.canChoose && review.alert.buttons.count == 2)
        edge.state = .on
        #expect(try approve(review, .alertFirstButtonReturn).resources == .empty)
        #expect(try rejects(review, [.alertThirdButtonReturn]))
    }

    @Test(arguments: [false, true])
    func longAppListScrolls(canArrange: Bool) throws {
        let apps = (1...30).map { "Testapp \($0)" }
        let review = try makeReview(apps: apps, canArrange: canArrange)
        let text = views(NSTextView.self, in: review).map(\.string).joined()
        let missingNames = apps.map(ConfigurationReview.quotedName).filter { !text.contains($0) }
        #expect(missingNames.isEmpty)
        #expect(views(NSScrollView.self, in: review).count == 1)
        #expect(views(LayoutDiagram.self, in: review).count == (canArrange ? 1 : 0))
        #expect(review.alert.informativeText.contains("Kopplade appar visas överst i listan nedan."))
        // Alone in the list, one app on each line.
        #expect(text.hasPrefix("Kopplade appar\n" + apps.prefix(2).map(ConfigurationReview.quotedName).joined(separator: "\n")))
    }

    /// The reported fault: the alert said that the apps were listed below, but the list came after several
    /// paragraphs about resources and was out of view.
    @Test(arguments: [false, true])
    func theListThatTheTextPointsToComesFirst(canArrange: Bool) throws {
        let apps = (1...9).map { "Testapp \($0)" }
        let labels = apps.map(ConfigurationReview.quotedName)
        let saved = try resources()
        let described = ResourceRecall.describe(saved, mode: .launch)
        let review = try makeReview(apps: apps, resources: saved, canArrange: canArrange, summary: described)
        #expect(review.alert.informativeText.contains(RecallReview.listedBelow))
        let scroll = try #require(views(NSScrollView.self, in: review).first)
        let view = try #require(scroll.documentView as? NSTextView)
        let text = view.string
        // The apps first, as one paragraph, and the description of the resources whole after them.
        #expect(text.hasPrefix("Kopplade appar\n" + labels.joined(separator: ", ") + "\n\n"))
        #expect(text.hasSuffix(described))
        // The beginning of the description is in view without scrolling, also in the lowest list.
        let layout = try #require(view.layoutManager), container = try #require(view.textContainer)
        layout.ensureLayout(for: container)
        let start = (text as NSString).range(of: described).location
        try #require(start != NSNotFound)
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: start, length: 40), actualCharacterRange: nil)
        let line = layout.boundingRect(forGlyphRange: glyphs, in: container)
        #expect(line.maxY + view.textContainerInset.height <= scroll.frame.height, "\(line) \(scroll.frame)")
        #expect(scroll.frame.height >= 120)
    }

    @Test func invalidDisplayPreventsApproval() throws {
        let project = try ProjectBook(names: ["Fixture"]).projects[0]
        let options = RecallOptions(resources: .empty, edgeTitle: edgeTitle)
        let placement = RecallPlacement(project: project, display: nil, explicit: try columns())
        let review = RecallReview(project: project.name, apps: ["Testapp"], placement: placement,
                                  display: "Otillgänglig", area: .zero, missing: false,
                                  options: options, canArrange: true, summary: nil)
        #expect(review.alert.buttons.first?.isEnabled == false)
        #expect(try rejects(review, [.alertFirstButtonReturn, .alertThirdButtonReturn]))
    }

    @Test func labelsAreSafelyQuoted() throws {
        let raw = "Test\nFalsk rad"
        let quoted = ConfigurationReview.quotedName(raw)
        let review = try makeReview(project: raw, apps: [raw], display: raw)
        #expect(review.alert.messageText == "Ta fram \(quoted)?")
        #expect(!review.alert.messageText.contains("\n"))
        #expect(review.alert.informativeText.contains("Kopplade appar · " + quoted))
        #expect(review.alert.informativeText.contains("på " + quoted))
        #expect(!review.alert.informativeText.contains(raw))
    }
}
