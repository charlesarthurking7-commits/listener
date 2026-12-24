import SwiftUI

/// A group of settings: its name in the margin and its rows beside it, parted by lines.
struct OptionGroup<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        Entry(title: title, detail: note) {
            Group(subviews: content()) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id {
                        Hairline()
                            .padding(.vertical, 12)
                    }
                    row
                }
            }
        }
    }
}

/// A setting: its name with what it does under it, and its control at the end of the line.
struct OptionRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            OptionName(title: title, detail: detail)
                .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
    }
}

private struct OptionName: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.row)
                .foregroundStyle(Theme.text)
            if let detail {
                Text(detail)
                    .font(.detail)
                    .lineSpacing(2)
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A setting that is on or off.
struct OptionSwitch: View {
    let title: String
    var detail: String?
    let isOn: Bool
    let set: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { set($0) })) {
            OptionName(title: title, detail: detail)
        }
        .toggleStyle(SwitchStyle())
        .accessibilityLabel(title)
        .accessibilityHint(detail ?? "")
    }
}

/// A setting picked from a short list.
struct OptionMenu<Content: View>: View {
    let title: String
    var detail: String?
    let value: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        OptionRow(title: title, detail: detail) {
            SelectMenu(title: value, label: title, content: content)
                .fixedSize()
                // Its words end where a switch does.
                .padding(.trailing, -8)
        }
    }
}

/// A number picked on a slider, saved when the slider is let go.
struct OptionSlider: View {
    let title: String
    var detail: String?
    let value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String
    let set: (Double) -> Void
    @State private var dragging: Double?

    var body: some View {
        OptionRow(title: title, detail: detail) {
            HStack(spacing: 12) {
                Slider(value: Binding(get: { dragging ?? value }, set: { dragging = $0 }), in: range) { editing in
                    if !editing, let dragging {
                        set(dragging)
                        self.dragging = nil
                    }
                }
                .controlSize(.small)
                .tint(Theme.text)
                .frame(width: 150)
                .accessibilityLabel(title)
                Text(format(dragging ?? value))
                    .font(.clock)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 52, alignment: .trailing)
            }
        }
    }
}

/// A line of text, saved when Return is pressed or the field is left, by quitting too.
struct OptionField: View {
    let title: String
    let value: String
    let prompt: String
    let set: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        OptionRow(title: title) {
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.code)
                .focused($focused)
                .padding(.horizontal, 10)
                .frame(width: 240, height: 28)
                .field(focused: focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, isFocused in
                    if !isFocused {
                        commit()
                    }
                }
                .accessibilityLabel(title)
        }
        .onAppear { text = value }
        .onDisappear(perform: commit)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            commit()
        }
        .onChange(of: value) { _, new in
            if !focused {
                text = new
            }
        }
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed != value {
            set(trimmed)
        }
    }
}
