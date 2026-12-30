import AppKit
import RepriseCore
import SwiftUI

/// The guide for a new user, one step at a time. Every state has a symbol with its own outline and the words
/// beside it, so nothing rests on colour.
@MainActor
struct FirstRunView: View {
    /// With its title bar the window fits the visible area of a 1280 by 800 display, also with the Dock in view.
    static let size = CGSize(width: 660, height: 612)
    static let headerHeight: CGFloat = 68
    static let footerHeight: CGFloat = 56
    /// What a step has between the header and the footer, with a line above and below.
    static let stepHeight = size.height - headerHeight - footerHeight - 2

    let model: FirstRunModel

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: Self.headerHeight)
            Divider()
            // Every step fits without scrolling at the ordinary text size. A larger one can still reach it all.
            ScrollView { FirstRunStepView(model: model) }
                .frame(height: Self.stepHeight)
            Divider()
            footer.frame(height: Self.footerHeight)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.step.position)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(model.step.title)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 12)
            // The words above say the same, so this row is for the eye only.
            HStack(spacing: 6) {
                ForEach(FirstRun.Step.allCases, id: \.self) { step in
                    Image(systemName: step == model.step ? "circle.inset.filled"
                        : step.rawValue < model.step.rawValue ? "circle.fill" : "circle")
                        .font(.system(size: step == model.step ? 12 : 8))
                }
            }
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 24)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("Stäng") { model.close() }
                .keyboardShortcut(.cancelAction)
                .help("Stänger guiden. Det du har sparat finns kvar. Esc gör samma sak.")
            Spacer(minLength: 12)
            Button("Föregående") { model.back() }
                .disabled(model.step.previous == nil)
            Button(model.step.next == nil ? "Klar" : "Nästa") { model.next() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
    }
}

/// The body of the step that the model shows.
@MainActor
struct FirstRunStepView: View {
    let model: FirstRunModel

    /// The one thing a step can do besides reading. Command + Return presses it.
    private static let actionHelp = "Kommando + Retur gör samma sak."
    /// Where the guide is found again. Names the tab of the settings that holds the button.
    static let reopen = "Du kan stänga guiden när du vill. Du öppnar den igen med Visa guiden under Inställningar, "
        + "fliken Allmänt."

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.step {
            case .welcome: welcome
            case .access: access
            case .workspaces: workspaces
            case .shortcuts: shortcuts
            case .tryIt: tryIt
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func text(_ value: String) -> some View {
        Text(value).fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ value: String) -> some View {
        Text(value)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A state in words, with a symbol that has its own outline.
    private func state(_ symbol: String, _ value: String) -> some View {
        Label(value, systemImage: symbol)
            .font(.callout.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func feedback(_ value: FirstRunModel.Feedback?) -> some View {
        Group {
            if let value { state(value.symbol, value.text) }
        }
    }

    // MARK: Welcome

    private static let overview: [(symbol: String, text: String)] = [
        ("macwindow.on.rectangle", "Fönsterstyrning: varför Reprise behöver en behörighet i macOS, innan macOS frågar."),
        ("rectangle.3.group", "Arbetsytor: ge de första arbetsytorna egna namn."),
        ("keyboard", "Kortkommandon: välj vilka tangenter du håller ned."),
        ("hand.point.up.left", "Prova: koppla ett fönster, byt arbetsyta och dra ett fönster till en zon.")
    ]

    @ViewBuilder private var welcome: some View {
        text("Reprise ger varje arbetsyta sina egna fönster och sina egna zoner på skärmen. När du byter arbetsyta "
            + "tas dess fönster fram och läggs på plats, och de andra läggs undan utan att stängas.")
        HStack(alignment: .center, spacing: 12) {
            Image(nsImage: MenuBarMark.make())
                .renderingMode(.template)
                .resizable()
                .frame(width: 28, height: 28)
                .accessibilityLabel("Symbolen är en ring i delar med en kompassnål.")
            text("Reprise finns i menyraden längst upp på skärmen, med den här symbolen, och har ingen symbol i "
                + "Dock. I menyn finns alla kommandon och Inställningar.")
        }
        text("Guiden har fyra steg till och ändrar bara det du själv väljer:")
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Self.overview, id: \.text) { row in
                // The symbols differ in width, and the texts begin on one line all the same.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: row.symbol)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    text(row.text)
                }
            }
        }
        note(Self.reopen)
    }

    // MARK: Access

    @ViewBuilder private var access: some View {
        text("För att ta fram, flytta och lägga undan fönster i andra appar behöver Reprise en behörighet i macOS. "
            + "Utan den fungerar Krans, sökningen och inställningarna, men inga fönster styrs.")
        text("Behörigheten är bred och kan ge åtkomst till alla dina data, så godkänn bara en version av Reprise som "
            + "du litar på. Reprise använder den till att se vilka fönster som finns, var de ligger och vilket som "
            + "ligger främst, och till att flytta, visa och lägga undan dem. Reprise sparar inga fönstertitlar, inga "
            + "skärmbilder och ingen historik över tangenttryckningar.")
        if !model.granted {
            text("Knappen här under låter macOS visa sin egen fråga. Välj att öppna Systeminställningar i den och "
                + "slå på Reprise i listan. Sidan heter Förbigå skydd för system och appar i nyare versioner av "
                + "macOS och Hjälpmedel i äldre. Full skivtillgång behövs inte.")
        }
        let current = model.accessState
        state(current.symbol, current.text)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        if let title = model.accessButton {
            Button(title) { model.requestAccess() }
                .keyboardShortcut(.return, modifiers: .command)
                .help(Self.actionHelp)
        }
        note(model.granted
            ? "Behörigheten är given. Du kan ta tillbaka den när du vill i Systeminställningar."
            : "Reprise märker själv när du är klar, och raden ovanför ändras då. Du kan också gå vidare utan "
                + "behörigheten och ge den senare med Aktivera fönsterstyrning i Reprise-menyn.")
    }

    // MARK: Workspaces

    @ViewBuilder private var workspaces: some View {
        text("Reprise har \(model.total) arbetsytor. Här är de första med de namn de har nu. Från början är namnen "
            + "bara förslag, så ge dem namn efter det du arbetar med, till exempel ett uppdrag, en kurs eller ett "
            + "ämne.")
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            ForEach(Array(model.workspaces.enumerated()), id: \.element.id) { index, workspace in
                GridRow {
                    Text("Arbetsyta \(index + 1)")
                        .gridColumnAlignment(.trailing)
                        .accessibilityHidden(true)
                    TextField("Namn på arbetsyta \(index + 1)", text: Binding(
                        get: { model.name(of: workspace) },
                        set: { model.setName($0, of: workspace) }))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 320)
                }
            }
        }
        HStack(spacing: 12) {
            Button("Spara namn") { model.saveNames() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(model.pendingNames.isEmpty)
                .help(Self.actionHelp)
            feedback(model.namesFeedback)
        }
        note("Ett namn får ha högst \(ProjectBook.maximumNameLength) tecken, och två arbetsytor kan inte heta lika. "
            + "Ett tomt fält behåller namnet. Nästa sparar också namnen. Under Inställningar, fliken Arbetsytor, "
            + "byter du namn på de övriga, lägger till arbetsytor och tar bort dem. Antalet kan vara mellan två och "
            + "tolv.")
    }

    // MARK: Shortcuts

    @ViewBuilder private var shortcuts: some View {
        text("Reprise styrs med kortkommandon som fungerar i alla appar: några tangenter som du håller ned, "
            + "modifierare, tillsammans med en bokstav, en siffra eller Tab. Här byter du modifierare för alla "
            + "kortkommandon på en gång. Bokstäverna ändras inte.")
        Picker("Modifierare för alla kortkommandon", selection: Binding(
            get: { model.modifiers }, set: { model.choose($0) })) {
            ForEach(ShortcutSettings.Modifiers.allCases, id: \.self) { value in
                Text(Self.example(value)).tag(value)
            }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .disabled(model.shortcuts.unreadable)
        // Says what the choice costs either way, and nothing about which keys other apps use.
        note(ShortcutSettings.hyperExplanation + " Fyra tangenter är svåra att hålla ned, om du inte har lagt Hyper "
            + "på en egen tangent med ett annat program. Med färre tangenter ökar risken att en annan app använder "
            + "samma kortkommando.")
        if model.shortcuts.unreadable {
            state("exclamationmark.triangle.fill", "De sparade kortkommandona kunde inte läsas in, så de går inte "
                + "att ändra här. Se Inställningar, fliken Kortkommandon.")
        } else {
            HStack(spacing: 12) {
                Button("Använd för alla kortkommandon") { model.applyModifiers() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.proposedShortcuts == nil)
                    .help(Self.actionHelp)
                Text(model.shortcutSummary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            feedback(model.shortcutFeedback)
        }
        note(FirstRunModel.clashNote + " Enskilda kortkommandon ändrar du under Inställningar, fliken "
            + "Kortkommandon.")
    }

    /// Such as "Control + Option, till exempel Control + Option + W".
    static func example(_ modifiers: ShortcutSettings.Modifiers) -> String {
        "\(modifiers.label), till exempel \(modifiers.label) + W"
    }

    // MARK: Trying

    @ViewBuilder private var tryIt: some View {
        if !model.granted {
            state("exclamationmark.triangle.fill", "Fönsterstyrning är inte aktiv, så Reprise kan inte koppla eller "
                + "flytta fönster ännu. Gå tillbaka till steg 2 för att ge behörigheten.")
        }
        exercise("1. Koppla ett fönster", model.tryLink, model.progress.linkState)
        exercise("2. Byt arbetsyta", model.trySwitch, model.progress.switchState)
        exercise("3. Dra ett fönster till en zon", model.tryZone, model.progress.zoneState)
        note("Guiden ligger kvar överst medan du provar och hör inte till någon arbetsyta. Flytta den om den är i "
            + "vägen. Raderna med symbol visar vad Reprise ser just nu.")
    }

    private func exercise(_ title: String, _ how: String, _ result: (done: Bool, text: String)) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            text(how)
            state(FirstRun.symbol(done: result.done), result.text)
        }
    }
}
