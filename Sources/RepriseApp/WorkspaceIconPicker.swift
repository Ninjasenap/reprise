import RepriseCore
import SwiftUI

/// Every icon that a workspace can have. A click applies it at once.
struct WorkspaceIconPicker: View {
    /// The icon that the name gives.
    let automatic: String
    let chosen: String?
    let choose: (String?) -> Void

    private let columns = Array(repeating: GridItem(.fixed(38), spacing: 6), count: 10)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { choose(nil) } label: {
                HStack(spacing: 8) {
                    Image(systemName: automatic).font(.system(size: 17)).frame(width: 26)
                    Text("Automatisk")
                    Text("Följer namnet").foregroundStyle(.secondary)
                    Spacer()
                    if chosen == nil { Image(systemName: "checkmark").fontWeight(.bold) }
                }
                .padding(.horizontal, 8).frame(height: 36)
                .overlay(outline(chosen == nil)).contentShape(Rectangle())
            }
            .accessibilityLabel("Automatisk, följer namnet")
            .accessibilityAddTraits(chosen == nil ? .isSelected : [])
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(WorkspaceIcon.choices) { icon in
                    let selected = icon.symbol == chosen
                    Button { choose(icon.symbol) } label: {
                        Image(systemName: icon.symbol).font(.system(size: 17)).frame(width: 38, height: 36)
                            .overlay(outline(selected))
                            .overlay(alignment: .topTrailing) {
                                if selected {
                                    Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).padding(3)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .help(icon.name)
                    .accessibilityLabel(icon.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .buttonStyle(.plain)
        .padding(14)
        .frame(width: 462)
    }

    private func outline(_ selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 8)
            .strokeBorder(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary), lineWidth: selected ? 2 : 1)
    }
}
