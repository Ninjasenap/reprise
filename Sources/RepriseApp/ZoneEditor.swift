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
        @Published var rows: Int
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
            rows = initial.rows
            widths = initial.widths
            percentagesAreValid = true
            percentageText = Self.split(initial.widths, separator: "/")
        }

        var template: ZoneTemplate? {
            guard percentagesAreValid,
                  let checked = try? ZoneTemplate(name: name, widths: widths, rows: rows) else { return nil }
            if checked.name == initial.name, widths == initial.widths, rows == initial.rows { return initial }
            return checked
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
            if saveOnly, replacement == template { return "Mallen är redan sparad." }
            if saveOnly, initial.presetLayout != nil {
                let key = template.name.lowercased()
                if ZoneLayout.allCases.contains(where: { ZoneTemplate.preset($0).name.lowercased() == key }) {
                    return "Ge mallen ett eget namn i fältet Namn."
                }
            }
            if template.presetLayout == nil, saved.count >= 12, replacement == nil {
                return "Du har redan 12 mallar. Ange ett befintligt namn för att ersätta en."
            }
            return nil
        }

        var choice: Choice? {
            guard let template, saveWarning == nil else { return nil }
            return Choice(template: template, displayOnly: effectiveDisplayOnly, saveOnly: saveOnly)
        }

        var saveAction: SaveAction {
            let title = if saveOnly {
                replacement == nil ? "Spara mall" : "Ersätt mall"
            } else {
                "Spara och använd"
            }
            return SaveAction(title: title, enabled: choice != nil)
        }

        var widthNote: String {
            if template?.presetLayout == .thirds { return "Tre lika delar. Ändringar använder hela procent." }
            if initial.presetLayout == .thirds, widths == initial.widths {
                return "Den egna mallen använder 33/34/33 %."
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
            case column(Int)
        }

        @ObservedObject var draft: Draft
        let update: (Draft.SaveAction) -> Void
        @State private var drag: (column: Int, origin: CGFloat)?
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
                    }.frame(width: 130)
                }
                .pickerStyle(.segmented)
                preview
                    .opacity(draft.percentagesAreValid ? 1 : 0.5)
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
                    Toggle("Spara bara som mall", isOn: $draft.saveOnly)
                        .toggleStyle(.checkbox)
                        .accessibilityHint("Sparar i arbetsytans mallar utan att byta layout.")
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
                } else if draft.template == nil {
                    warning("Ange ett synligt namn på högst 32 tecken och 128 byte i UTF-8.")
                } else if let message = draft.saveWarning {
                    warning(message)
                } else {
                    Text(draft.widthNote)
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
                let columns = draft.widths.count
                let grid = draft.template ?? (try? ZoneTemplate(name: "Zoner", widths: draft.widths, rows: draft.rows))
                let cells = grid?.frames(in: bounds) ?? []
                ZStack(alignment: .topLeading) {
                    Color(white: 0.095)
                    ForEach(cells.indices, id: \.self) { index in
                        let cell = cells[index]
                        let selected = focus == Field.column(index % columns)
                        RoundedRectangle(cornerRadius: 8)
                            .fill(LinearGradient(colors: [Color(white: 0.25), Color(white: 0.16)],
                                                 startPoint: .top, endPoint: .bottom))
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(selected ? peach : .white.opacity(0.35), lineWidth: selected ? 3 : 1))
                            .overlay(Text(String(index + 1)).font(.system(size: 17, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white))
                            .frame(width: max(0, cell.width - 6), height: max(0, cell.height - 6))
                            .position(x: cell.midX, y: bounds.maxY - cell.midY)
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
            .accessibilityLabel("Förhandsvisning med \(draft.widths.count) kolumner och \(draft.rows) rader")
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
