import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

/// The middle of the dial holds its texts inside its circle on every ring, and says which line it leaves out when
/// they cannot all be there.
@MainActor
struct DialHubTests {
    private let rings: [CGFloat] = Array(stride(from: RingGeometry.smallest, through: RingGeometry.preferred, by: 4))
        + [392, 400]
    private let names = ["Alfa", "Studio", "Budgetuppföljning", "Kund Norra regionen",
                         "Kvartalsrapport och budgetuppföljning Q4", "Systemadministration"]
    private let page = "Sida 1 av 2"

    private func workspaces() -> [DialHub.Content] {
        var contents: [DialHub.Content] = []
        let modes: [DialMode] = [.switchProject, .moveWindow, .recallProject]
        for name in names {
            for mode in modes {
                for isActive in [false, true] {
                    for count in ["Inga kopplingar", "3 kopplingar", "12 fönster"] {
                        let detail = mode.hubDetail(isActive: isActive, countLabel: count)
                        for hints in [[], KransView.recallHints] {
                            for page in [nil, page] {
                                contents.append(DialHub.Content(caption: mode.hubLabel(isActive: isActive), name: name,
                                                                detail: detail, hints: hints, page: page))
                            }
                        }
                    }
                }
            }
            contents.append(DialHub.Content(caption: "KOPPLA TILL", name: name, detail: "Inga kopplingar", page: page))
        }
        return contents
    }

    private func apps() -> [DialHub.Content] {
        var contents: [DialHub.Content] = []
        for workspace in names {
            for app in ["Text", "Kalkylen 2", "Microsoft Remote Desktop"] {
                for detail in ["", "Zon 2", "Zon 2 · Fäst · Inget kopplat fönster", "Stängd app"] {
                    for page in [nil, page] {
                        contents.append(DialHub.Content(caption: workspace, name: app, detail: detail, page: page,
                                                        app: true))
                    }
                }
            }
        }
        return contents
    }

    /// The reported fault: on a ring of 300 points the lines kept the sizes of the full ring, so that the hint was
    /// cut and the caption and the page button lay over the rim.
    @Test func everyLineStaysInsideTheHubOnEveryRing() {
        for diameter in rings {
            let radius = diameter * DialHub.share / 2
            for content in workspaces() + apps() {
                let hub = DialHub.fit(content, diameter: diameter)
                let context: Comment = "\(diameter) \(content)"
                #expect(hub.line(.title) != nil, context)
                #expect((hub.line(.page) != nil) == (content.page != nil), context)
                var bottom = -CGFloat.infinity
                for line in hub.lines {
                    let frame = line.frame
                    #expect(frame.width > 0 && frame.height > 0, context)
                    // No line over another, and the group is centred.
                    #expect(frame.minY >= bottom, context)
                    bottom = frame.maxY
                    #expect(abs(frame.midX) < 0.01, context)
                    if line.part == .page {
                        // A capsule: its ends are half circles.
                        let end = frame.height / 2, far = max(abs(frame.minY), abs(frame.maxY)) - end
                        #expect(hypot(frame.width / 2 - end, far) + end <= radius, context)
                    } else {
                        for corner in [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.maxY)] {
                            #expect(hypot(corner.x, corner.y) <= radius, "\(line.part) \(context)")
                        }
                    }
                    #expect(line.size >= 9, context)
                    // A fixed text is never cut. Only a name or an app's state may be shortened.
                    if !content.app && line.part != .title { #expect(line.whole, "\(line.part) \(line.text) \(context)") }
                    if line.part == .page { #expect(line.whole, context) }
                }
                let first = hub.lines[0].frame, last = hub.lines[hub.lines.count - 1].frame
                #expect(abs(first.minY + last.maxY) < 0.01, context)
            }
        }
    }

    @Test func aFullRingShowsEveryLineInItsFullSize() throws {
        for diameter in [400, RingGeometry.preferred] {
            let content = DialHub.Content(caption: "BYT TILL", name: "Studio", detail: "3 kopplingar",
                                          hints: KransView.recallHints, page: page)
            let hub = DialHub.fit(content, diameter: diameter)
            #expect(hub.lines.map(\.part) == [.caption, .title, .detail, .hint, .page])
            #expect(hub.lines.map(\.size) == [12, 25, 14, 12, 12])
            #expect(hub.lines.map(\.frame.height) == [15, 30, 17, 15, 23])
            #expect(hub.spacing == 5 && hub.line(.caption)?.tracking == 1.2)
            #expect(hub.line(.hint)?.text == "R · Granska arbetsyta")
            #expect(try #require(hub.line(.title)?.label) == DialLabel(lines: ["Studio"], size: 25, whole: true))
        }
    }

    @Test func aSmallRingHasSmallerTextsAndLeavesOutTheLeastNeededLineFirst() throws {
        let smallest = RingGeometry.smallest
        let metrics = DialHub.Metrics(diameter: smallest)
        #expect(metrics.scale == 0.75 && metrics.caption == 10 && metrics.title == 19 && metrics.detail == 11)
        #expect(metrics.hint == 10 && metrics.page == 10 && metrics.spacing == 4)

        // Four lines have room.
        let four = DialHub.fit(.init(caption: "BYT TILL", name: "Atlas", detail: "3 kopplingar",
                                     hints: KransView.recallHints), diameter: smallest)
        #expect(four.lines.map(\.part) == [.caption, .title, .detail, .hint])
        #expect(try #require(four.line(.title)?.label).size == 19)

        // With the page button the hint goes first, then the number of links. The action and the name stay.
        let five = DialHub.fit(.init(caption: "BYT ARBETSYTA", name: "Atlas", detail: "3 kopplingar",
                                     hints: KransView.recallHints, page: page), diameter: smallest)
        #expect(five.line(.hint) == nil)
        #expect(five.line(.caption) != nil && five.line(.title) != nil && five.line(.page) != nil)
        let order: [DialHub.Part] = [.caption, .title, .detail, .hint, .page]
        #expect(five.lines.map(\.part) == order.filter { five.line($0) != nil })
    }

    @Test func theWholeNameComesBeforeTheHintAndTheNumberOfLinks() throws {
        let name = "Kund Norra regionen"
        for diameter in rings {
            let hub = DialHub.fit(.init(caption: "BYT TILL", name: name, detail: "3 kopplingar",
                                        hints: KransView.recallHints, page: page), diameter: diameter)
            let label = try #require(hub.line(.title)?.label, "\(diameter)")
            #expect(label.whole && label.lines.joined(separator: " ") == name, "\(diameter)")
            #expect(hub.line(.caption) != nil, "\(diameter)")
        }
        // A name that two lines cannot hold is set in a block of three, and the other lines stay.
        let long = DialHub.fit(.init(caption: "BYT TILL", name: "Kvartalsrapport och budgetuppföljning Q4",
                                     detail: "3 kopplingar"), diameter: RingGeometry.smallest)
        let block = try #require(long.line(.title))
        #expect(block.label == nil && !block.whole && block.size == 15)
        #expect(block.frame.height == 3 * DialText.lineHeight(15))
        #expect(long.line(.caption) != nil && long.line(.detail) != nil)
    }

    @Test func anAppKeepsItsZoneAndShortensItsWorkspace() throws {
        let hub = DialHub.fit(.init(caption: "Kvartalsrapport och budgetuppföljning Q4", name: "Kalkylen 2",
                                    detail: "Zon 2 · Fäst", app: true), diameter: RingGeometry.smallest)
        #expect(hub.lines.map(\.part) == [.caption, .title, .detail])
        let caption = try #require(hub.line(.caption)), detail = try #require(hub.line(.detail))
        #expect(!caption.whole && caption.tracking == 0 && detail.whole && detail.text == "Zon 2 · Fäst")
        // Nothing to say below the app leaves no empty line.
        let bare = DialHub.fit(.init(caption: "Atlas", name: "Text", app: true), diameter: RingGeometry.smallest)
        #expect(bare.lines.map(\.part) == [.caption, .title])
    }

    @Test func theDialAsksForThePageButtonAndTheHint() throws {
        let book = try ProjectBook(names: (1...12).map { "Yta \($0)" })
        let items = book.projects.map { DialItem(project: $0, windows: [DialWindow(app: "Editor")], snapshot: true) }
        var state = Krans(ids: items.map(\.id), active: book.active, diameter: 300, opening: .zero,
                          windows: Array(repeating: 1, count: 12))
        state.step(backwards: false)
        state.step(backwards: false)
        let view = KransView(items: items, active: book.active, state: state, allowsRecall: true,
                             select: { _ in }, changePage: {}, cancel: {})
        let index = try #require(state.candidate)
        try #require(items[index].id != book.active)
        let content = view.hubContent(items[index])
        #expect(content == DialHub.Content(caption: "BYT TILL", name: items[index].project.name, detail: "1 koppling",
                                           hints: ["R · Granska arbetsyta", "R · Granska"], page: "Sida 1 av 2"))
        state.enterFan()
        let app = KransView(items: items, active: book.active, state: state, allowsRecall: true,
                            select: { _ in }, changePage: {}, cancel: {}).hubContent(items[index])
        #expect(app.app && app.caption == items[index].project.name && app.name == "Editor" && app.hints.isEmpty)
    }
}
