import SwiftUI

/// The sidebar on the window's frame, and one sheet with the section it picks. The bar
/// across the sheet is the same everywhere: the section's name, what it offers, then the
/// call.
struct MainWindowView: View {
    let model: MainWindowModel

    var body: some View {
        let sheet = RoundedRectangle(cornerRadius: Theme.sheetRadius, style: .continuous)
        HStack(spacing: 0) {
            Sidebar(model: model)
                .frame(width: Theme.sidebarWidth)
            VStack(spacing: 0) {
                SheetBar(model: model)
                section
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.sheet)
            .clipShape(sheet)
            .overlay {
                sheet.strokeBorder(Theme.edge, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .padding([.vertical, .trailing], Theme.sheetInset)
        }
        .background(Theme.frame)
        .foregroundStyle(Theme.text)
        .font(.row)
        .tint(Theme.accent)
    }

    @ViewBuilder private var section: some View {
        switch model.section {
        case .calls: CallsView(model: model.calls)
        case .recordings: CallsView(model: model.recordings)
        case .callTypes: CallTypesView(model: model.callTypes)
        case .dictionary: DictionaryView(model: model.dictionary)
        case .insights: InsightsView(model: model.insights)
        case .settings: SettingsView(model: model.settings)
        }
    }
}

private struct SheetBar: View {
    let model: MainWindowModel

    var body: some View {
        HStack(spacing: 10) {
            Text(model.section.title)
                .font(.heading)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            switch model.section {
            case .calls:
                CallTypeFilter(model: model.calls)
                Spacer(minLength: 12)
                CallSearch(model: model.calls)
            case .recordings:
                Spacer(minLength: 12)
                CallSearch(model: model.recordings)
                ImportButton(imports: model.recordings.imports)
            case .callTypes:
                Spacer(minLength: 12)
                Button(action: model.callTypes.create) {
                    Label("New call type", systemImage: "plus")
                }
                .buttonStyle(QuietButtonStyle())
            case .dictionary:
                Spacer(minLength: 12)
                DictionaryBarItems(model: model.dictionary)
            case .insights:
                Spacer(minLength: 12)
            case .settings:
                Spacer(minLength: 12)
                Button("Open settings.json", action: model.settings.openSettingsFile)
                    .buttonStyle(QuietButtonStyle())
                    .help(model.store.file.path)
            }
            CallControl(model: model)
                .padding(.leading, 6)
        }
        .padding(.leading, Theme.pageInset - 8)
        .padding(.trailing, 14)
        .frame(height: Theme.barHeight)
        .background(WindowDragArea())
    }
}
