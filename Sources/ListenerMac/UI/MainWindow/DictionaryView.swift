import ListenerCore
import SwiftUI

/// The words dictation spells exactly, and beside them how dictation behaves.
struct DictionaryView: View {
    @Bindable var model: DictionaryModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let message = model.message {
                    Message(text: message) { model.message = nil }
                }
                HStack(alignment: .top, spacing: 48) {
                    WordList(model: model)
                    DictationOptions(model: model, store: model.store)
                        .frame(width: 280)
                }
            }
            .frame(maxWidth: 980, alignment: .leading)
            .padding(.horizontal, Theme.pageInset)
            .padding(.top, 4)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity, alignment: .leading)
            .thinScrollBar()
        }
        .scrollBarClearOfCorner()
    }
}

struct DictionaryBarItems: View {
    @Bindable var model: DictionaryModel
    @State private var isAdding = false

    var body: some View {
        SearchField(prompt: "Find a word", text: $model.query)
            .frame(minWidth: 120, idealWidth: 180, maxWidth: 180)
        Button {
            isAdding = true
        } label: {
            Label("Add word", systemImage: "plus")
        }
        .buttonStyle(QuietButtonStyle())
        .popover(isPresented: $isAdding, arrowEdge: .bottom) {
            AddWord(model: model, isPresented: $isAdding)
        }
        MoreMenu {
            Button("Open dictionary.txt", action: model.openFile)
        }
    }
}

private struct WordList: View {
    @Bindable var model: DictionaryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.words.isEmpty {
                Placeholder(
                    title: "No words yet",
                    detail:
                        "Dictate with fn twice, then fix a name or term it got wrong in the text. A minute later it is here, and dictation spells it your way from then on. You can also add words yourself."
                )
                .padding(.top, 8)
            } else {
                Tabs(
                    tabs: [
                        .init(value: DictionaryModel.Filter.all, title: "All", count: model.words.count),
                        .init(value: .learned, title: "Learned", count: model.learnedCount),
                        .init(value: .added, title: "Added by you", count: model.words.count - model.learnedCount),
                    ], selection: $model.filter, label: "Show")
                LazyVStack(spacing: 0) {
                    ForEach(model.shown) { word in
                        WordRow(word: word) { model.remove(word) }
                        Hairline()
                    }
                }
                if model.shown.isEmpty {
                    Text(model.query.isEmpty ? "None yet." : "Nothing matches \u{201C}\(model.query)\u{201D}.")
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.top, 16)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct WordRow: View {
    let word: DictionaryModel.Word
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(word.term)
                .font(.rowStrong)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(origin)
                .foregroundStyle(Theme.tertiaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: remove) {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle(size: 22))
            .opacity(hovering ? 1 : 0.35)
            .help("Forget \(word.term)")
            .accessibilityLabel("Forget \(word.term)")
        }
        .lineLimit(1)
        .frame(height: 40)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    /// What dictation heard before it learned the word, or who put it there.
    private var origin: String {
        switch word.source {
        case .learned: "was \(word.heardAs.joined(separator: ", "))"
        case .added: "added by you"
        case .settings: "in settings.json"
        }
    }
}

private struct AddWord: View {
    let model: DictionaryModel
    @Binding var isPresented: Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Spell it exactly like this")
                .font(.heading)
            HStack(spacing: 8) {
                TextField("A name or term, e.g. Kestrelmoor", text: $text)
                    .textFieldStyle(.plain)
                    .font(.row)
                    .focused($focused)
                    .padding(.horizontal, 11)
                    .frame(width: 250, height: 30)
                    .field(focused: focused, radius: 15)
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(MainButtonStyle())
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
            Text("Several at once: separate them with commas.")
                .font(.detail)
                .foregroundStyle(Theme.tertiaryText)
        }
        .foregroundStyle(Theme.text)
        .padding(18)
    }

    private func add() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            return
        }
        model.add(text)
        isPresented = false
    }
}

/// Dictation's own settings, next to the words it uses.
private struct DictationOptions: View {
    let model: DictionaryModel
    let store: SettingsStore

    var body: some View {
        let dictation = store.settings.dictation
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 4) {
                Text("Dictation")
                    .font(.rowStrong)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Keycap(label: "fn")
                Keycap(label: "fn")
                Text("to start, fn to stop")
                    .font(.detail)
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.leading, 2)
            }
            .frame(height: 34)
            .overlay(alignment: .bottom) { Hairline() }
            .padding(.bottom, -4)
            OptionSwitch(
                title: "Tidy up with Claude",
                detail: "Fillers out, false starts fixed, set out the way you'd type it. About $0.003 each.",
                isOn: dictation.tidy
            ) { store.set($0, at: "dictation.tidy") }
            OptionMenu(
                title: "Prompt mode",
                detail: dictation.tidy
                    ? "In apps where you talk to AI agents, what you want done comes first."
                    : "Needs Tidy up with Claude.",
                value: promptApps(dictation.promptApps)
            ) {
                ForEach(model.promptAppChoices, id: \.self) { app in
                    Toggle(
                        app,
                        isOn: Binding(
                            get: { dictation.promptApps.contains { $0.lowercased() == app.lowercased() } },
                            set: { model.setPromptApp(app, on: $0) }))
                }
            }
            .disabled(!dictation.tidy)
            OptionSwitch(
                title: "Paste lists as lists",
                detail: "Real bullets and numbers in Outlook, Teams, Notes and Slack.",
                isOn: dictation.formattedLists
            ) { store.set($0, at: "dictation.formattedLists") }
            OptionSwitch(
                title: "Learn from my fixes",
                detail:
                    "For a minute after it types, a name you correct becomes a spelling. The text is read on this Mac only.",
                isOn: dictation.learnWords
            ) { store.set($0, at: "dictation.learnWords") }
            OptionSwitch(title: "Sounds", detail: "When it starts and stops.", isOn: dictation.sounds) {
                store.set($0, at: "dictation.sounds")
            }
            OptionMenu(
                title: "Microphone",
                detail: dictation.microphone == "built-in" ? "AirPods keep playing in full quality." : nil,
                value: dictation.microphone == "built-in" ? "Built-in" : "System default"
            ) {
                Button("Built-in") { store.set("built-in", at: "dictation.microphone") }
                Button("System default") { store.set("default", at: "dictation.microphone") }
            }
            OptionMenu(
                title: "Speech to text", detail: "On this Mac, free.",
                value: dictation.recognizer == "parakeet" ? "Parakeet" : "Apple"
            ) {
                Button("Parakeet (more accurate)") { store.set("parakeet", at: "dictation.recognizer") }
                Button("Apple") { store.set("apple", at: "dictation.recognizer") }
            }
            OptionSwitch(
                title: "Dictate with fn twice",
                detail: dictation.enabled == store.atLaunch.dictation.enabled
                    ? "Into any app, wherever the cursor is." : "Takes effect when Listener next starts.",
                isOn: dictation.enabled
            ) { store.set($0, at: "dictation.enabled") }
            if let message = store.message {
                Message(text: message)
            }
        }
    }

    private func promptApps(_ apps: [String]) -> String {
        switch apps.count {
        case 0: "Off"
        case 1: apps[0]
        default: "\(apps.count) apps"
        }
    }
}
