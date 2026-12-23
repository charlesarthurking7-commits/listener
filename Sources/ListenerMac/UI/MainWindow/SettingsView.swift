import ListenerCore
import SwiftUI

/// Settings, a page at a time. Every change is saved to settings.json at once; the
/// floating window's own looks are kept with the app's preferences.
struct SettingsView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Page {
            Tabs(
                tabs: SettingsModel.Page.allCases.map { .init(value: $0, title: $0.title) }, selection: $model.page,
                label: "Settings page"
            )
            .padding(.top, -8)
            .padding(.bottom, 28)
            if let problem = model.store.problem {
                Message(
                    text: "settings.json can't be read, so nothing here is saved until it is fixed: \(problem)"
                )
                .padding(.bottom, 24)
            }
            if let message = model.store.message {
                Message(text: message) { model.store.message = nil }
                    .padding(.bottom, 24)
            }
            VStack(alignment: .leading, spacing: 40) {
                switch model.page {
                case .general: GeneralPage(model: model)
                case .answers: AnswersSettingsPage(model: model)
                case .speech: SpeechPage(model: model)
                case .shortcuts: ShortcutsPage(model: model)
                case .storage: StoragePage(model: model)
                case .apiKey: KeyPage(model: model)
                }
            }
            Text("Listener \(AppVersion.text)")
                .font(.small)
                .foregroundStyle(Theme.tertiaryText)
                .textSelection(.enabled)
                .padding(.top, 48)
        }
        .onDisappear(perform: model.saveContext)
    }
}

private struct GeneralPage: View {
    let model: SettingsModel

    var body: some View {
        let window = model.settings.window
        let call = model.call
        OptionGroup(title: "Floating window") {
            OptionMenu(title: "Look", detail: lookDetail(call.transparency), value: call.transparency.title) {
                ForEach(WindowTransparency.allCases, id: \.self) { look in
                    Button(look.title) { call.setTransparency(look) }
                }
            }
            OptionSlider(
                title: "Opacity", value: window.opacity, range: 0.2...1, format: { "\(Int(($0 * 100).rounded()))%" }
            ) { model.store.set(($0 * 100).rounded() / 100, at: "window.opacity") }
            OptionSwitch(
                title: "Always on top", detail: "Stays above other windows, full-screen calls included.",
                isOn: window.alwaysOnTop
            ) { model.store.set($0, at: "window.alwaysOnTop") }
            OptionSwitch(
                title: "Show the transcript during calls",
                detail: "Off, a call is just the bar and the answer, so it stays out of the way.",
                isOn: call.showsTranscriptInCall
            ) { _ in call.toggleTranscriptInCall() }
        }
        OptionGroup(title: "App") {
            OptionMenu(
                title: "Show Listener in the Dock", detail: dockDetail(window.showDockIcon),
                value: dockTitle(window.showDockIcon)
            ) {
                ForEach(DockIcon.allCases, id: \.self) { choice in
                    Button(dockTitle(choice)) { model.store.set(choice.rawValue, at: "window.showDockIcon") }
                }
            }
            OptionSwitch(
                title: "Show Listener in the menu bar",
                detail: "Off, opening Listener again from Spotlight or Finder brings this window back.",
                isOn: window.showMenuBarIcon
            ) { model.store.set($0, at: "window.showMenuBarIcon") }
        }
    }

    private func dockTitle(_ choice: DockIcon) -> String {
        switch choice {
        case .always: "Always"
        case .whileOpen: "While this window is open"
        case .never: "Never"
        }
    }

    private func dockDetail(_ choice: DockIcon) -> String {
        switch choice {
        case .always: "Listener stays in the Dock and the app switcher."
        case .whileOpen: "Listener leaves the Dock when this window closes."
        case .never: "Listener stays out of the Dock and the app switcher."
        }
    }

    private func lookDetail(_ look: WindowTransparency) -> String {
        switch look {
        case .solid: "Opaque, the easiest to read."
        case .glass: "Blurs what is behind it."
        case .clear: "See-through, and fades between answers in a call."
        }
    }
}

private struct StoragePage: View {
    let model: SettingsModel

    var body: some View {
        let storage = model.settings.storage
        OptionGroup(title: "Calls") {
            OptionMenu(
                title: "Keep calls for",
                detail: "Older calls are deleted when Listener starts, and older recordings with them.",
                value: storage.retentionDays <= 0 ? "Forever" : "\(storage.retentionDays) days"
            ) {
                ForEach([7, 14, 30, 90, 365], id: \.self) { days in
                    Button("\(days) days") { model.store.set(days, at: "storage.retentionDays") }
                }
                Divider()
                Button("Forever") { model.store.set(0, at: "storage.retentionDays") }
            }
            OptionSwitch(
                title: "Keep the audio",
                detail: "Saves both sides as WAV files with each call. Off, only the words are kept.",
                isOn: storage.saveAudio
            ) { model.store.set($0, at: "storage.saveAudio") }
            VStack(alignment: .leading, spacing: 10) {
                OptionRow(title: "Folder", detail: model.sessionsFolder) { EmptyView() }
                HStack(spacing: 8) {
                    Button("Change…", action: model.chooseSessionsFolder)
                    if storage.directory != nil {
                        Button("Use the default", action: model.resetSessionsFolder)
                    }
                    Button("Show in Finder", action: model.call.openSessionsFolder)
                }
                .buttonStyle(QuietButtonStyle(small: true))
            }
        }
        OptionGroup(title: "Screen sharing") {
            OptionSwitch(
                title: "Hide the floating window when sharing",
                detail: "Leaves it out of whole-screen shares in browser calls such as Google Meet, and out of "
                    + "screenshots. Some apps still show it.",
                isOn: model.call.hidesFromScreenSharing
            ) { _ in model.call.toggleHidingFromScreenSharing() }
        }
    }
}

private struct KeyPage: View {
    let model: SettingsModel
    @State private var key = ""
    @FocusState private var focused: Bool

    var body: some View {
        Entry(title: "Anthropic") {
            VStack(alignment: .leading, spacing: 16) {
                OptionRow(
                    title: model.keySource == nil ? "No API key" : "API key found",
                    detail: model.keySource.map { "In \($0)." } ?? "Answers, summaries and tidied dictation need one."
                ) {
                    if model.keySource == "Keychain" {
                        Button("Remove…", action: model.removeKey)
                            .buttonStyle(QuietButtonStyle(small: true))
                    }
                }
                HStack(spacing: 8) {
                    SecureField(
                        model.keySource == nil ? "Paste your key, sk-ant-…" : "Paste a new key to replace it",
                        text: $key
                    )
                    .textFieldStyle(.plain)
                    .font(.code)
                    .focused($focused)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .field(focused: focused, radius: 15)
                    .onSubmit(save)
                    Button("Save", action: save)
                        .buttonStyle(MainButtonStyle())
                        .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let problem = model.keyProblem {
                    Message(text: problem)
                } else if let note = model.keyNote {
                    Text(note)
                        .foregroundStyle(Theme.secondaryText)
                }
                Text("Listener keeps the key in your login Keychain and sends it only to Anthropic, with each request.")
                    .font(.detail)
                    .lineSpacing(2)
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Get a key from the Anthropic Console", action: model.openConsole)
                    .buttonStyle(LinkButtonStyle())
            }
        }
    }

    private func save() {
        if model.saveKey(key) {
            key = ""
        }
    }
}
