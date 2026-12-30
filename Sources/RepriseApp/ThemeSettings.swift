import RepriseCore
import SwiftUI

/// Standalone theme settings. Embed directly in a settings tab.
struct ThemeSettingsView: View {
    private let library: ThemeLibrary
    @State private var draft: DialTheme?
    @State private var showsHighContrast = false
    @State private var confirmsDeletion = false
    @State private var failure: String?

    init(library: ThemeLibrary? = nil) {
        self.library = library ?? .shared
    }

    private var shown: DialTheme { draft ?? library.current }
    private var selectedCustom: DialTheme? {
        library.state.custom.first { $0.id == library.state.selected }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if let message = failure ?? library.loadError?.localizedDescription {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if draft == nil { gallery } else { editor }
                preview
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 500, minHeight: 420)
        .confirmationDialog("Ta bort temat \(selectedCustom?.name ?? "")?", isPresented: $confirmsDeletion) {
            if let theme = selectedCustom {
                Button("Ta bort", role: .destructive) { perform { try library.delete(theme.id) } }
            }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Reprise går tillbaka till standardtemat. Det går inte att ångra.")
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Tema").font(.title2.weight(.semibold))
                Text("Färger för Krans").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Läs in igen", systemImage: "arrow.clockwise", action: reload)
                .help("Läs in sparade teman och återställ osparade ändringar")
        }
    }

    // MARK: Gallery

    private var gallery: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                ForEach(library.state.themes) { theme in
                    ThemeCard(theme: theme, isSelected: theme.id == library.current.id) {
                        perform { try library.select(theme.id) }
                    }
                }
            }
            HStack {
                Button("Skapa eget tema", systemImage: "plus") { edit(library.current.copy()) }
                    .help("Utgå från det valda temat")
                if let theme = selectedCustom {
                    Button("Redigera", systemImage: "slider.horizontal.3") { edit(theme) }
                    Button("Ta bort", systemImage: "trash", role: .destructive) { confirmsDeletion = true }
                }
            }
        }
    }

    // MARK: Editor

    private var editor: some View {
        let issues = library.state.issues(for: shown.trimmed)
        return VStack(alignment: .leading, spacing: 14) {
            TextField("Namn", text: Binding(get: { draft?.name ?? "" }, set: { draft?.name = $0 }))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 300)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 20)], alignment: .leading, spacing: 10) {
                ForEach(ThemeRole.allCases) { role in
                    ColorPicker(selection: color(role), supportsOpacity: false) {
                        Text(role.label).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if issues.isEmpty {
                Label("Kontrasten är godkänd", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(issues, id: \.self) { issue in
                        Label(issue.message, systemImage: "exclamationmark.triangle")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.callout)
            }
            HStack {
                Button("Avbryt", role: .cancel) { edit(nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Spara tema") {
                    guard let draft else { return }
                    perform {
                        try library.save(draft)
                        self.draft = nil
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!issues.isEmpty)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private func color(_ role: ThemeRole) -> Binding<Color> {
        Binding(get: { shown.colors[role].color }, set: { value in
            guard let color = ThemeColor(value) else { return }
            draft?.colors[role] = color
        })
    }

    // MARK: Preview

    /// What the preview shows besides colour. The dial tests check both halves against what is drawn.
    static let previewCaption = "Aktiv arbetsyta har även en bock. Markerat val har även en kraftig kontur."

    /// This switch changes the picture below it and nothing else. High contrast in the dial itself is chosen for
    /// each workspace, by the switch at the bottom of the tab.
    static let previewContrastLabel = "Förhandsvisa hög kontrast"
    static let previewContrastHelp = "Ändrar bara bilden här. Hög kontrast i Krans väljer du för varje arbetsyta, "
        + "längst ned på fliken."

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Förhandsvisning").font(.headline)
                Spacer()
                Toggle(Self.previewContrastLabel, isOn: $showsHighContrast).toggleStyle(.switch).controlSize(.small)
                    .help(Self.previewContrastHelp)
                    .accessibilityHint(Self.previewContrastHelp)
            }
            ThemePreview(theme: shown, highContrast: showsHighContrast)
            Text(Self.previewCaption).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Actions

    private func edit(_ theme: DialTheme?) {
        failure = nil
        draft = theme
    }

    private func reload() {
        failure = nil
        library.reload()
        // Restore a saved theme's editor. A theme that was never saved has nothing to restore.
        if let id = draft?.id, let saved = library.state.custom.first(where: { $0.id == id }) { draft = saved }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

private struct ThemeCard: View {
    let theme: DialTheme
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        let palette = DialPalette(theme: theme, highContrast: false)
        Button(action: select) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 5) {
                    ForEach([ThemeRole.panel, .active, .candidate]) { role in
                        Circle().fill(theme.colors[role].color)
                            .overlay(Circle().strokeBorder(palette.stroke.color, lineWidth: 1))
                            .frame(width: 18, height: 18)
                    }
                    Spacer(minLength: 0)
                    if isSelected { Image(systemName: "checkmark.circle.fill").font(.system(size: 16)) }
                }
                Text(theme.name).font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
            }
            .foregroundStyle(palette.paper.color)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.base.color, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isSelected ? palette.paper.color : palette.stroke.color, lineWidth: isSelected ? 2.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tema \(theme.name)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The real dial views with synthetic projects, so the preview cannot drift from the app.
struct ThemePreview: View {
    nonisolated static let names = ["Atlas", "Studio", "Analys", "Skriva"]

    let theme: DialTheme
    let highContrast: Bool

    private struct Sample {
        let items: [DialItem]
        let active: UUID
        let state: Krans

        init?(highContrast: Bool) {
            guard var book = try? ProjectBook(names: ThemePreview.names) else { return nil }
            for project in book.projects {
                var options = project.options
                options.highContrast = highContrast
                guard (try? book.setOptions(options, for: project.id)) != nil else { return nil }
            }
            items = book.projects.map { DialItem(project: $0, windows: [
                DialWindow(app: "Webbläsare", zone: 1, handle: NSObject()),
                DialWindow(app: "Dokument", zone: 2, handle: NSObject()),
                DialWindow(app: "Musik")
            ]) }
            active = book.active
            var state = Krans(ids: items.map(\.id), active: book.active, diameter: 392,
                              opening: CGPoint(x: 196, y: 196), windows: items.map(\.windows.count))
            // Point at the left sector, which is never the active first project.
            state.point(CGPoint(x: 60, y: 196), at: .zero)
            self.state = state
        }
    }

    private static let normal = Sample(highContrast: false)
    private static let strong = Sample(highContrast: true)

    var body: some View {
        if let sample = highContrast ? Self.strong : Self.normal {
            DialView(ring: KransView(items: sample.items, active: sample.active, state: sample.state, theme: theme,
                                     select: { _ in }, changePage: {}, cancel: {}),
                     frame: CGRect(x: 146, y: 0, width: 392, height: 392)) { _, _ in }
                .frame(width: 540, height: 392)
                .scaleEffect(0.6)
                .frame(width: 324, height: 236)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Förhandsvisning av temat \(theme.name)")
            .accessibilityAddTraits(.isImage)
        }
    }
}
