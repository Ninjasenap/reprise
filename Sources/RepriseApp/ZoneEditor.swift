import AppKit
import RepriseCore
import SwiftUI

@MainActor
enum ZoneEditor {
    struct Choice: Equatable {
        let template: ZoneTemplate
        let displayOnly: Bool
        let saveOnly: Bool
    }

    /// A saveOnly choice goes to the saved list without applying it to any layout.
    static func run(initial: ZoneTemplate, displayName: String?, displayOnly: Bool,
                    saved: [ZoneTemplate]) -> Choice? {
        present(Draft(initial: initial, displayName: displayName, displayOnly: displayOnly, saved: saved))
    }

    private static func present(_ draft: Draft) -> Choice? {
        let alert = NSAlert()
        alert.messageText = "Anpassa zoner"
        alert.informativeText = "Skriv kolumnernas bredd, till exempel 26/37/37 eller 26 %, 37 %, 37 %. Du kan också dra gränserna i förhandsvisningen eller justera med piltangenterna."
        // The default action has the longest title, so the alert reserves enough space.
        let save = alert.addButton(withTitle: draft.saveAction.title)
        save.isEnabled = draft.saveAction.enabled
        alert.addButton(withTitle: "Avbryt").keyEquivalent = "\u{1b}"
        alert.accessoryView = makeHost(draft) { [weak save] action in
            save?.title = action.title
            save?.isEnabled = action.enabled
        }
        // Reopen instead of discarding the draft if Save ever wins over a pending validity update.
        while alert.runModal() == .alertFirstButtonReturn {
            if let choice = draft.choice { return choice }
        }
        return nil
    }

    static func makeHost(_ draft: Draft, update: @escaping (Draft.SaveAction) -> Void) -> NSView {
        let host = NSHostingView(rootView: Editor(draft: draft, update: update))
        host.setFrameSize(host.fittingSize)
        return host
    }

    /// Keep edits local to the alert. A boundary only redistributes its two neighbours.
    @MainActor
    final class Draft: ObservableObject {
        static let maximumPercentagesLength = 64
        /// Shown when the name is refused. The limit in stored size is reached only by a name full of emoji.
        static let nameRule = "Ange ett synligt namn på högst \(ZoneTemplate.maximumNameLength) tecken. "
            + "Ett namn med många emojier kan behöva vara kortare."

        struct SaveAction: Equatable {
            let title: String
            let enabled: Bool
        }

        private let initial: ZoneTemplate
        private let saved: [ZoneTemplate]
        @Published var saveOnly = false
        let displayName: String?
        @Published var displayOnly: Bool
        @Published var name: String
        /// One or two equal rows, or 0 when every column uses its own heights.
        @Published var rows: Int {
            didSet {
                guard rows == 0, !hasCustomDraft, ZoneTemplate.rowRange.contains(oldValue) else { return }
                hasCustomDraft = true
                heightText = Self.uniformHeights(rows: oldValue, columns: widths.count)
            }
        }
        /// Custom heights as typed. Width and mode changes never rewrite an existing draft.
        @Published var heightText: String
        /// True once custom mode has been active, so later switches keep the typed text.
        private var hasCustomDraft: Bool
        /// Matches the byte limit of the height parser.
        private static let maximumHeightBytes = 256
        /// Always a valid split. Invalid text leaves the last valid widths in place.
        @Published private(set) var widths: [Int]
        @Published private(set) var percentagesAreValid: Bool
        @Published private var percentageText: String

        init(initial: ZoneTemplate, displayName: String?, displayOnly: Bool, saved: [ZoneTemplate] = []) {
            self.initial = initial
            self.saved = saved
            let label = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.displayName = label?.isEmpty == false ? label : nil
            self.displayOnly = label?.isEmpty == false && displayOnly
            name = initial.name
            rows = initial.hasIndependentSplits ? 0 : initial.rows
            hasCustomDraft = initial.hasIndependentSplits
            heightText = initial.heightText
            widths = initial.widths
            percentagesAreValid = true
            percentageText = Self.split(initial.widths, separator: "/")
        }

        var template: ZoneTemplate? {
            guard percentagesAreValid, let checked = grid(named: name) else { return nil }
            if checked.name == initial.name, widths == initial.widths, checked.heights == initial.heights {
                return initial
            }
            return checked
        }

        private func grid(named label: String) -> ZoneTemplate? {
            guard rows == 0 else { return try? ZoneTemplate(name: label, widths: widths, rows: rows) }
            guard let heights = ZoneTemplate.parseHeights(heightText, columns: widths.count) else { return nil }
            return try? ZoneTemplate(name: label, widths: widths, heights: heights)
        }

        /// Falls back to undivided columns while the custom heights are invalid.
        var previewTemplate: ZoneTemplate? {
            template ?? grid(named: "Zoner") ?? (try? ZoneTemplate(name: "Zoner", widths: widths, rows: 1))
        }

        var heightsAreValid: Bool {
            rows != 0 || grid(named: "Zoner") != nil
        }

        var heightWarning: String? {
            guard !heightsAreValid else { return nil }
            guard heightText.utf8.prefix(Self.maximumHeightBytes + 1).count <= Self.maximumHeightBytes else {
                return "För många tecken i höjderna. Korta ner texten."
            }
            var semicolons = 0
            var pipes = 0
            for byte in heightText.utf8 {
                if byte == UInt8(ascii: ";") { semicolons += 1 }
                if byte == UInt8(ascii: "|") { pipes += 1 }
            }
            let isMixed = semicolons > 0 && pipes > 0
            if isMixed || semicolons + pipes + 1 != widths.count {
                return "Ange höjder för \(widths.count) kolumner, åtskilda med semikolon."
            }
            return "Minst \(ZoneTemplate.minimumHeight) % per zon, summa 100 per kolumn. Högst \(ZoneTemplate.maximumSplits) per kolumn, \(ZoneTemplate.maximumZones) totalt."
        }

        /// The height field shows the equal split in uniform mode and is editable only in custom mode.
        var heightInput: String {
            get { rows == 0 ? heightText : Self.uniformHeights(rows: rows, columns: widths.count) }
            set { if rows == 0 { heightText = newValue } }
        }

        private static func uniformHeights(rows: Int, columns: Int) -> String {
            Array(repeating: rows == 2 ? "50/50" : "100", count: columns).joined(separator: ";")
        }

        /// Keep the previous display preference even if a disabled control sends a stale edit.
        var effectiveDisplayOnly: Bool {
            get { displayName != nil && displayOnly && !saveOnly }
            set { if displayName != nil && !saveOnly { displayOnly = newValue } }
        }

        private var replacement: ZoneTemplate? {
            guard let template, template.presetLayout == nil else { return nil }
            let key = template.name.lowercased()
            return saved.first { $0.name.lowercased() == key }
        }

        var saveWarning: String? {
            guard let template else { return nil }
            if saveOnly, replacement == template { return "Layouten är redan sparad." }
            if saveOnly, initial.presetLayout != nil {
                let key = template.name.lowercased()
                if ZoneLayout.allCases.contains(where: { ZoneTemplate.preset($0).name.lowercased() == key }) {
                    return "Ge layouten ett eget namn i fältet Namn."
                }
            }
            if template.presetLayout == nil, saved.count >= 12, replacement == nil {
                return "Du har redan 12 sparade layouter. Ange ett befintligt namn för att ersätta en."
            }
            return nil
        }

        var choice: Choice? {
            guard let template, saveWarning == nil else { return nil }
            return Choice(template: template, displayOnly: effectiveDisplayOnly, saveOnly: saveOnly)
        }

        var saveAction: SaveAction {
            let title = if saveOnly {
                replacement == nil ? "Spara i listan" : "Ersätt i listan"
            } else {
                "Spara och använd"
            }
            return SaveAction(title: title, enabled: choice != nil)
        }

        var widthNote: String {
            if template?.presetLayout == .thirds { return "Tre lika delar. Ändringar använder hela procent." }
            if initial.presetLayout == .thirds, widths == initial.widths {
                return "Den egna layouten använder 33/34/33 %."
            }
            return "Varje kolumn får minst 10 %."
        }

        /// The text as typed. Valid text updates the widths, invalid text stays visible and blocks saving.
        var percentages: String {
            get { percentageText }
            set {
                let parsed = Self.validWidths(newValue)
                percentageText = String(newValue.prefix(Self.maximumPercentagesLength))
                percentagesAreValid = parsed != nil
                if let parsed { apply(parsed) }
            }
        }

        /// Replace the text with the last valid widths.
        func restorePercentages() {
            percentageText = Self.split(widths, separator: "/")
            percentagesAreValid = true
        }

        func distribute(_ columns: Int) {
            guard ZoneTemplate.columnRange.contains(columns) else { return }
            let cuts = (0...columns).map { ($0 * 100 + columns / 2) / columns }
            apply(zip(cuts, cuts.dropFirst()).map { $1 - $0 })
            restorePercentages()
        }

        private func neighbour(of column: Int) -> Int {
            column + 1 < widths.count ? column + 1 : column - 1
        }

        func range(for column: Int) -> ClosedRange<Int> {
            guard widths.indices.contains(column) else { return 0...0 }
            let adjacent = neighbour(of: column)
            let minimum = ZoneTemplate.minimumWidth
            return minimum...(widths[column] + widths[adjacent] - minimum)
        }

        func setWidth(_ requested: Int, at column: Int) {
            guard widths.indices.contains(column) else { return }
            let adjacent = neighbour(of: column)
            let limits = range(for: column)
            let value = min(limits.upperBound, max(limits.lowerBound, requested))
            var next = widths
            next[adjacent] += next[column] - value
            next[column] = value
            apply(next)
            restorePercentages()
        }

        func moveDivider(after column: Int, x: CGFloat, width: CGFloat) {
            guard widths.indices.dropLast().contains(column), x.isFinite, width.isFinite, width > 0 else { return }
            let position = Int((min(1, max(0, x / width)) * 100).rounded())
            setWidth(position - widths.prefix(column).reduce(0, +), at: column)
        }

        /// The custom grid with one boundary moved, or nil when the draft or the request is invalid.
        func movingHorizontalDivider(column: Int, after row: Int, y: CGFloat, height: CGFloat) -> ZoneTemplate? {
            guard rows == 0, percentagesAreValid, y.isFinite, height.isFinite, height > 0,
                  var heights = grid(named: "Zoner")?.heights,
                  heights.indices.contains(column),
                  heights[column].indices.dropLast().contains(row) else { return nil }
            let position = Int((min(1, max(0, y / height)) * 100).rounded())
            let start = heights[column].prefix(row).reduce(0, +)
            let total = heights[column][row] + heights[column][row + 1]
            let minimum = ZoneTemplate.minimumHeight
            let value = min(total - minimum, max(minimum, position - start))
            heights[column][row] = value
            heights[column][row + 1] = total - value
            return try? ZoneTemplate(name: "Zoner", widths: widths, heights: heights)
        }

        /// `y` is measured from the top. Typed text is kept as is when the heights do not change.
        func moveHorizontalDivider(column: Int, after row: Int, y: CGFloat, height: CGFloat) {
            guard let moved = movingHorizontalDivider(column: column, after: row, y: y, height: height),
                  moved.heights != grid(named: "Zoner")?.heights else { return }
            heightText = moved.heightText
        }

        private func apply(_ next: [Int]) {
            guard next != widths else { return }
            if nameFollowsWidths { name = automaticName(for: next) }
            widths = next
        }

        /// Preset names and names that spell out the current split follow the widths. Custom names stay.
        private var nameFollowsWidths: Bool {
            let label = name.trimmingCharacters(in: .whitespaces)
            let presets: [ZoneLayout] = [.focus, .halves, .thirds]
            if presets.contains(where: { ZoneTemplate.preset($0).name == label }) { return true }
            return label.filter { !$0.isWhitespace } == Self.split(widths, separator: "/")
        }

        private func automaticName(for next: [Int]) -> String {
            if initial.presetLayout != nil, next == initial.widths { return initial.name }
            return Self.split(next, separator: "/")
        }

        private static func split(_ widths: [Int], separator: String) -> String {
            widths.map { String($0) }.joined(separator: separator)
        }

        private static func validWidths(_ raw: String) -> [Int]? {
            guard raw.count <= maximumPercentagesLength,
                  let parsed = ZoneTemplate.parseHumanWidths(raw),
                  (try? ZoneTemplate(name: "Zoner", widths: parsed, rows: 1)) != nil else { return nil }
            return parsed
        }
    }

    private struct Editor: View {
        private enum Field: Hashable {
            case name
            case percentages
            case heights
            case column(Int)
        }

        @ObservedObject var draft: Draft
        let update: (Draft.SaveAction) -> Void
        @State private var drag: (column: Int, origin: CGFloat)?
        /// Preview only. SwiftUI resets it when the drag ends or is cancelled.
        private struct HeightDrag {
            let column: Int
            let row: Int
            let y: CGFloat
            let source: String
        }

        @GestureState private var heightDrag: HeightDrag? = nil
        @State private var didSetInitialFocus = false
        @FocusState private var focus: Field?
        private let peach = Color(red: 1, green: 0.81, blue: 0.62)

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    fields
                    status
                }
                HStack(spacing: 16) {
                    Picker("Kolumner", selection: Binding(get: { draft.widths.count }, set: { draft.distribute($0) })) {
                        ForEach(ZoneTemplate.columnRange, id: \.self) { Text(String($0)).tag($0) }
                    }
                    .disabled(!draft.percentagesAreValid)
                    Picker("Rader", selection: $draft.rows) {
                        ForEach(ZoneTemplate.rowRange, id: \.self) { Text(String($0)).tag($0) }
                        Text("Egna").tag(0)
                    }.frame(width: 170)
                }
                .pickerStyle(.segmented)
                preview
                    .opacity(draft.percentagesAreValid && draft.heightsAreValid ? 1 : 0.5)
                    .disabled(!draft.percentagesAreValid)
                HStack(spacing: 5) {
                    ForEach(draft.widths.indices, id: \.self) { column in
                        widthControl(column)
                    }
                }
                .disabled(!draft.percentagesAreValid)
                if let display = draft.displayName {
                    Toggle("Endast på \(display)", isOn: $draft.effectiveDisplayOnly)
                        .toggleStyle(.checkbox).lineLimit(1).truncationMode(.middle)
                        .disabled(draft.saveOnly)
                }
                HStack(spacing: 10) {
                    Toggle("Spara bara i listan", isOn: $draft.saveOnly)
                        .toggleStyle(.checkbox)
                        .accessibilityHint("Sparar bland arbetsytans sparade layouter utan att byta layout.")
                    Text(draft.saveOnly ? "Nuvarande layout behålls." : "Layouten används när du sparar.")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
            }
            .padding(.vertical, 4)
            .frame(width: 460)
            .fixedSize(horizontal: false, vertical: true)
            .defaultFocus($focus, .percentages)
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                // The alert picks its own first responder, so claim focus once it is key.
                guard !didSetInitialFocus else { return }
                didSetInitialFocus = true
                focus = .percentages
            }
            .onChange(of: draft.widths.count) { drag = nil }
            .onChange(of: draft.saveAction, initial: true) { _, action in update(action) }
        }

        private var fields: some View {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Namn")
                    TextField("Layoutens namn", text: $draft.name)
                        .textFieldStyle(.roundedBorder)
                        .focused($focus, equals: Field.name)
                        .accessibilityLabel("Layoutens namn")
                }
                GridRow {
                    Text("Bredd i procent")
                    TextField("26/37/37", text: $draft.percentages)
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                        .autocorrectionDisabled()
                        .focused($focus, equals: Field.percentages)
                        .accessibilityLabel("Kolumnernas bredd i procent")
                        .accessibilityHint("Skriv heltal med snedstreck eller kommatecken emellan. Summan ska bli 100.")
                }
                // Always present, so the fixed accessory view never needs to grow.
                GridRow {
                    Text("Höjd i procent")
                    TextField("30/70;100;20/30/50", text: $draft.heightInput)
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                        .autocorrectionDisabled()
                        .focused($focus, equals: Field.heights)
                        .disabled(draft.rows != 0)
                        .help("Välj Egna under Rader och skriv till exempel 30/70;100;20/30/50. Ange höjder uppifrån och ned med semikolon mellan kolumnerna.")
                        .accessibilityLabel("Zonernas höjd i procent per kolumn")
                        .accessibilityHint("Välj Egna under Rader för att redigera. Skriv höjder uppifrån och ned med snedstreck emellan och semikolon mellan kolumnerna. Summan ska bli 100 i varje kolumn.")
                }
            }
        }

        /// One row of fixed height, because the alert does not resize its accessory view.
        private var status: some View {
            HStack {
                if !draft.percentagesAreValid {
                    warning("Ange \(ZoneTemplate.columnRange.lowerBound) till \(ZoneTemplate.columnRange.upperBound) heltal, minst \(ZoneTemplate.minimumWidth) vardera. Summan ska bli 100.")
                    Spacer()
                    Button("Återställ") { draft.restorePercentages() }
                        .buttonStyle(.link)
                        .accessibilityLabel("Återställ senast giltiga bredder")
                } else if let message = draft.heightWarning {
                    warning(message)
                } else if draft.template == nil {
                    warning(Draft.nameRule)
                } else if let message = draft.saveWarning {
                    warning(message)
                } else {
                    Text(draft.rows == 0 ? "Höjd uppifrån och ned, semikolon mellan kolumner." : draft.widthNote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Fördela jämnt") { draft.distribute(draft.widths.count) }.buttonStyle(.link)
                }
            }
            .font(.callout)
            .frame(height: 20)
        }

        private func warning(_ message: String) -> some View {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }

        private func widthControl(_ column: Int) -> some View {
            let width = Binding(get: { draft.widths.indices.contains(column) ? draft.widths[column] : 0 },
                                set: { draft.setWidth($0, at: column) })
            return VStack(spacing: 3) {
                Text("Kol. \(column + 1)").font(.caption).foregroundStyle(.secondary)
                Stepper(value: width, in: draft.range(for: column)) {
                    Text("\(width.wrappedValue) %").monospacedDigit()
                }
                .fixedSize()
                .accessibilityLabel("Kolumn \(column + 1)")
                .accessibilityValue("\(width.wrappedValue) procent")
                .focusable()
                .focused($focus, equals: Field.column(column))
                .onKeyPress(.leftArrow) { width.wrappedValue -= 1; return .handled }
                .onKeyPress(.rightArrow) { width.wrappedValue += 1; return .handled }
            }
            .frame(maxWidth: .infinity)
        }

        private var preview: some View {
            GeometryReader { proxy in
                let bounds = CGRect(origin: .zero, size: proxy.size)
                let committed = draft.previewTemplate
                let grid = liveTemplate(height: bounds.height) ?? committed
                let cells = grid?.frames(in: bounds) ?? []
                let cellColumns = grid?.columnIndices ?? []
                ZStack(alignment: .topLeading) {
                    Color(white: 0.095)
                    ForEach(cells.indices, id: \.self) { index in
                        let cell = cells[index]
                        let selected = focus == Field.column(cellColumns[index])
                        // Low cells get a smaller gap, radius and label so that they stay readable.
                        let height = max(0, cell.height - min(6, cell.height * 0.25))
                        let radius = min(8, height / 3)
                        let labelSize = max(1, min(17, height * 0.75))
                        RoundedRectangle(cornerRadius: radius)
                            .fill(LinearGradient(colors: [Color(white: 0.25), Color(white: 0.16)],
                                                 startPoint: .top, endPoint: .bottom))
                            .overlay(RoundedRectangle(cornerRadius: radius)
                                .strokeBorder(selected ? peach : .white.opacity(0.35), lineWidth: selected ? 3 : 1))
                            .overlay(Text(String(index + 1)).font(.system(size: labelSize, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white))
                            .frame(width: max(0, cell.width - 6), height: height)
                            .position(x: cell.midX, y: bounds.maxY - cell.midY)
                    }
                    if draft.rows == 0, draft.percentagesAreValid, draft.heightsAreValid, let committed, let grid {
                        ForEach(committed.heights.indices, id: \.self) { column in
                            if cells.indices.contains(column) {
                                ForEach(committed.heights[column].indices.dropLast(), id: \.self) { row in
                                    heightDivider(column, after: row, committed: committed.heights[column],
                                                  live: grid.heights[column], cell: cells[column], bounds: bounds)
                                }
                            }
                        }
                    }
                    ForEach(draft.widths.indices.dropLast(), id: \.self) { column in
                        if cells.indices.contains(column) {
                            divider(column, x: cells[column].maxX, bounds: bounds)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 11))
            }
            .frame(height: 154)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(previewLabel)
            .accessibilityHint("Välj Egna under Rader och ange exakta höjder i fältet Höjd i procent.")
        }

        private var previewLabel: String {
            let columns = "Förhandsvisning med \(draft.widths.count) kolumner"
            guard draft.rows == 0 else { return "\(columns) och \(draft.rows) rader" }
            guard draft.heightsAreValid, let grid = draft.previewTemplate else {
                return "\(columns). Höjderna behöver rättas."
            }
            return "\(columns) och \(grid.zoneCount) zoner med egna höjder"
        }

        /// Ignores a drag that started from other height text.
        private func liveTemplate(height: CGFloat) -> ZoneTemplate? {
            guard let heightDrag, heightDrag.source == draft.heightText else { return nil }
            return draft.movingHorizontalDivider(column: heightDrag.column, after: heightDrag.row,
                                                 y: heightDrag.y, height: height)
        }

        private func heightDivider(_ column: Int, after row: Int, committed: [Int], live: [Int],
                                   cell: CGRect, bounds: CGRect) -> some View {
            let source = draft.heightText
            let active = heightDrag?.column == column && heightDrag?.row == row
            let origin = CGFloat(committed.prefix(row + 1).reduce(0, +)) / 100 * bounds.height
            let y = CGFloat(live.prefix(row + 1).reduce(0, +)) / 100 * bounds.height
            // Stay clear of the vertical grips and of the neighbouring boundaries.
            let hitWidth = max(0, cell.width - 28)
            let hitHeight = min(20, CGFloat(min(committed[row], committed[row + 1])) / 100 * bounds.height)
            return Capsule()
                .fill(active ? .white : peach)
                .frame(width: min(28, hitWidth), height: 4)
                .frame(width: hitWidth, height: hitHeight)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($heightDrag) { value, state, _ in
                        state = HeightDrag(column: column, row: row,
                                           y: origin + value.translation.height, source: source)
                    }
                    .onEnded { value in
                        guard draft.heightText == source else { return }
                        draft.moveHorizontalDivider(column: column, after: row,
                                                    y: origin + value.translation.height, height: bounds.height)
                    })
                .position(x: cell.midX, y: y)
                // New height text replaces the grip, which cancels a stale drag.
                .id(source)
        }

        private func divider(_ column: Int, x: CGFloat, bounds: CGRect) -> some View {
            let active = drag?.column == column
            return Image(systemName: "arrow.left.and.right")
                .font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                .frame(width: active ? 28 : 23, height: 24)
                .background(active ? .white : peach, in: Capsule())
                .frame(width: 28, height: bounds.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let origin = drag?.column == column ? drag?.origin ?? x : x
                        drag = (column, origin)
                        draft.moveDivider(after: column, x: origin + value.translation.width, width: bounds.width)
                    }
                    .onEnded { _ in drag = nil })
                .position(x: x, y: bounds.midY)
        }
    }
}
