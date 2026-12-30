import AppKit
import RepriseCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum ResourcesEditor {
    static let title = "Arbetsytans resurser"
    static let documentPrompt = "Välj ett Word-dokument att länka till arbetsytan."

    static func run(initial: ProjectResources) -> ProjectResources? {
        let draft = Draft(initial: initial)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "Allt är valfritt. ⌘O väljer dokument, ⌘↩ sparar och Esc avbryter."
        let save = alert.addButton(withTitle: "Spara")
        // Plain Return must stay available for new lines in the address list.
        save.keyEquivalent = "\r"
        save.keyEquivalentModifierMask = .command
        alert.addButton(withTitle: "Avbryt").keyEquivalent = "\u{1b}"

        let host = NSHostingView(rootView: Form(draft: draft) { [weak save] in save?.isEnabled = $0 })
        host.setFrameSize(host.fittingSize)
        let container = EditingContainer(frame: host.frame)
        container.addSubview(host)
        alert.accessoryView = container
        alert.layout()
        alert.window.initialFirstResponder = host
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return draft.resources
    }

    /// Edits stay local until the alert is saved. ProjectResources owns the validation rules.
    @MainActor
    final class Draft: ObservableObject {
        static let maximumTabs = 8
        @Published var tabsText: String
        @Published var chatText: String
        @Published private(set) var document: URL?
        @Published private(set) var documentError: String?

        init(initial: ProjectResources) {
            tabsText = initial.tabs.joined(separator: "\n")
            chatText = initial.chat ?? ""
            document = initial.document
        }

        private var rows: [String] {
            tabsText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }

        private var chat: String? {
            let text = chatText.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }

        var resources: ProjectResources? {
            try? ProjectResources(tabs: rows.filter { !$0.isEmpty }, chat: chat, document: document)
        }

        var tabsError: String? {
            let rows = rows
            let count = rows.filter { !$0.isEmpty }.count
            if count > Self.maximumTabs { return "Högst \(Self.maximumTabs) flikar får plats. Listan har \(count)." }
            let invalid = rows.firstIndex {
                !$0.isEmpty && (try? ProjectResources(tabs: [$0], chat: nil, document: nil)) == nil
            }
            return invalid.map {
                "Rad \($0 + 1) kan inte sparas. Använd en https-adress utan ?, # och inloggningsuppgifter."
            }
        }

        var chatError: String? {
            guard let chat, (try? ProjectResources(tabs: [], chat: chat, document: nil)) == nil else { return nil }
            return "Använd https://chatgpt.com/c/ följt av chattens id."
        }

        func link(_ url: URL) {
            let file = URL(fileURLWithPath: url.path, isDirectory: false)
            guard (try? ProjectResources(tabs: [], chat: nil, document: file)) != nil else {
                documentError = "Filen kan inte länkas. Välj en .docx-fil. Den tidigare länken är oförändrad."
                return
            }
            document = file
            documentError = nil
        }

        func unlink() {
            document = nil
            documentError = nil
        }
    }

    /// Agent apps may lack an Edit menu, so the form supplies the standard editing shortcuts.
    private final class EditingContainer: NSView {
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let actions: [String: Selector] = [
                "x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)),
                "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:)),
                "z": Selector(("undo:"))
            ]
            if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased(),
               let action = actions[key], NSApp.sendAction(action, to: nil, from: self) { return true }
            return super.performKeyEquivalent(with: event)
        }
    }

    private struct Form: View {
        private enum Field { case tabs, chat }
        @ObservedObject var draft: Draft
        let validityChanged: (Bool) -> Void
        @FocusState private var focus: Field?

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                heading("Word-dokument")
                HStack {
                    Text(draft.document?.lastPathComponent ?? "Inget dokument valt")
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(draft.document == nil ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Välj fil…", action: chooseDocument).keyboardShortcut("o")
                    Button("Ta bort länk") { draft.unlink() }
                        .keyboardShortcut(.delete, modifiers: [.command, .shift])
                        .help("Tar bort länken men inte filen (⇧⌘⌫)")
                        .disabled(draft.document == nil)
                }
                note(draft.documentError, "Bara länken sparas. Filen ligger kvar även om du tar bort länken.")
                heading("Flikar")
                TextEditor(text: $draft.tabsText)
                    .font(.body.monospaced()).autocorrectionDisabled()
                    .focused($focus, equals: .tabs)
                    .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}"), .escape]) { press in
                        if press.key == .escape {
                            NSApp.stopModal(withCode: .alertSecondButtonReturn)
                        } else if press.modifiers.contains(.shift) {
                            NSApp.keyWindow?.selectPreviousKeyView(nil)
                        } else {
                            focus = .chat
                        }
                        return .handled
                    }
                    .frame(height: 104)
                    .overlay(RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(.secondary, lineWidth: focus == .tabs ? 2 : 1).allowsHitTesting(false))
                    .accessibilityLabel("Flikar, en https-adress per rad")
                note(draft.tabsError, "En https-adress per rad, högst \(Draft.maximumTabs). Ordningen uppifrån och ned behålls.")
                heading("ChatGPT-chatt")
                TextField("Länk till chatt", text: $draft.chatText, prompt: Text(verbatim: "https://chatgpt.com/c/..."))
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    .focused($focus, equals: .chat)
                note(draft.chatError, "Chatten öppnas på webben i arbetsytans egen Edge-profil.")
            }
            .padding(.vertical, 4)
            .frame(width: 460)
            .fixedSize(horizontal: false, vertical: true)
            .defaultFocus($focus, .tabs)
            .onAppear { focus = .tabs }
            .onChange(of: draft.resources != nil, initial: true) { _, valid in validityChanged(valid) }
        }

        private func heading(_ title: String) -> some View {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        }

        /// A fixed height keeps the alert still while errors come and go.
        private func note(_ error: String?, _ hint: String) -> some View {
            Group {
                if let error {
                    Label("Fel · \(error)", systemImage: "exclamationmark.triangle.fill").fontWeight(.semibold)
                } else {
                    Text(hint).foregroundStyle(.secondary)
                }
            }
            .font(.callout).lineLimit(2)
            .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .topLeading)
        }

        private func chooseDocument() {
            let editor = NSApp.modalWindow
            let panel = NSOpenPanel()
            panel.message = ResourcesEditor.documentPrompt
            panel.prompt = "Länka"
            panel.allowedContentTypes = [UTType(filenameExtension: "docx")].compactMap { $0 }
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            if panel.runModal() == .OK, let url = panel.url { draft.link(url) }
            editor?.makeKeyAndOrderFront(nil)
        }
    }
}
