import AppKit
import ListenerCore
import SwiftUI

/// Keys that work in any app.
struct ShortcutsPage: View {
    let model: SettingsModel

    var body: some View {
        OptionGroup(title: "Shortcuts", note: "Click one, then press the keys you want. Escape cancels.") {
            ForEach(HotkeyAction.allCases, id: \.self) { action in
                OptionRow(title: action.title.prefix(1).uppercased() + action.title.dropFirst()) {
                    HStack(spacing: 10) {
                        if model.call.activeHotkeys[action] == nil, model.recording != action {
                            Text("Taken by another app")
                                .font(.detail)
                                .foregroundStyle(Theme.warning)
                                .help(
                                    "macOS wouldn't give Listener this shortcut, usually because another app has it. Pick another."
                                )
                        }
                        ShortcutRecorder(model: model, action: action)
                    }
                }
            }
            OptionRow(title: "Dictate") {
                HStack(spacing: 3) {
                    Keycap(label: "fn")
                    Keycap(label: "fn")
                }
            }
        }
    }
}

/// Shows a shortcut, and records a new one when clicked.
private struct ShortcutRecorder: View {
    let model: SettingsModel
    let action: HotkeyAction
    @State private var monitor: Any?

    var body: some View {
        let isRecording = model.recording == action
        HStack(spacing: 4) {
            if model.settings.hotkeys.binding(for: action) != Settings().hotkeys.binding(for: action) {
                Button {
                    model.resetShortcut(action)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(IconButtonStyle(size: 24))
                .help("Back to the default")
                .accessibilityLabel("Reset \(action.title)")
            }
            Button {
                if isRecording {
                    model.stopRecording()
                } else {
                    model.startRecording(action)
                }
            } label: {
                if isRecording {
                    Text("Type the shortcut…")
                        .font(.detailStrong)
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .field(focused: true, radius: 6)
                } else if let hotkey = try? Hotkey(parsing: model.settings.hotkeys.binding(for: action)) {
                    HotkeyKeycaps(hotkey: hotkey)
                } else {
                    Text("None")
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
            .buttonStyle(RowButtonStyle(radius: 6))
            .accessibilityLabel("\(action.title) shortcut")
        }
        .onChange(of: isRecording, initial: true) { _, isRecording in
            if isRecording {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    model.record(keyCode: event.keyCode, modifiers: event.modifierFlags)
                    return nil
                }
            } else if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
        .onDisappear {
            if isRecording {
                model.stopRecording()
            }
        }
    }
}
