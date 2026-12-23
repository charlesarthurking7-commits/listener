import ListenerCore
import SwiftUI

/// Pages of one thing, as words over a line with the one on screen underlined.
struct Tabs<Value: Hashable>: View {
    struct Tab {
        var value: Value
        var title: String
        var count: Int?
    }

    let tabs: [Tab]
    @Binding var selection: Value
    let label: String
    @Namespace private var underline
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 24) {
            ForEach(tabs, id: \.value) { tab in
                let isOn = tab.value == selection
                Button {
                    selection = tab.value
                } label: {
                    TabTitle(title: tab.title, count: tab.count, isOn: isOn)
                        .overlay(alignment: .bottom) {
                            if isOn {
                                Theme.text
                                    .frame(height: 2)
                                    .matchedGeometryEffect(id: "underline", in: underline)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottom) { Hairline() }
        .animation(reduceMotion ? nil : Theme.settle, value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

private struct TabTitle: View {
    let title: String
    let count: Int?
    let isOn: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .foregroundStyle(isOn || hovering ? Theme.text : Theme.secondaryText)
            if let count {
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .font(.rowStrong)
        .fixedSize()
        .frame(height: 34)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// A pop-up menu: its value and a pair of chevrons, on the page itself until the pointer
/// is over it.
struct SelectMenu<Content: View>: View {
    let title: String
    let label: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        Menu(content: content) {
            Text(title)
                .font(.row)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .padding(.trailing, 14)
                // Beside the text it would lift the baseline a row lines up on.
                .overlay(alignment: .trailing) {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.tertiaryText)
                }
                .padding(.leading, 10)
                .padding(.trailing, 8)
                .frame(height: 28)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(RowButtonStyle(radius: 14))
        .accessibilityLabel(label)
        .accessibilityValue(title)
    }
}

/// What else can be done, behind three dots.
struct MoreMenu<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        Menu(content: content) {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(IconButtonStyle())
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }
}

/// An on and off switch in the text colour.
struct SwitchStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
                Capsule()
                    .fill(configuration.isOn ? Theme.text : Theme.otherSide)
                    .frame(width: 30, height: 18)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(configuration.isOn ? Theme.onInk : .white)
                            .padding(2)
                    }
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                    .animation(reduceMotion ? nil : Theme.quick, value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// A round tick box: an outline in the accent while it is the user's to do.
struct Checkbox: View {
    let isOn: Bool
    let isMine: Bool

    var body: some View {
        let tint = isMine ? Theme.accent : Theme.otherSide
        Circle()
            .strokeBorder(tint, lineWidth: 1.5)
            .overlay {
                if isOn {
                    Circle()
                        .fill(tint)
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(Theme.sheet)
                }
            }
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.row)
                .foregroundStyle(Theme.text)
                .focused($focused)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.tertiaryText)
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 30)
        .field(focused: focused, radius: 15)
    }
}

/// Multi-line text that saves as it is typed.
struct TextArea: View {
    @Binding var text: String
    let label: String
    var prompt: String?
    var minHeight: CGFloat = 96
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(.prose)
            .foregroundStyle(Theme.text)
            .lineSpacing(4)
            .scrollContentBackground(.hidden)
            .focused($focused)
            .padding(.horizontal, 9)
            .padding(.vertical, 12)
            .frame(minHeight: minHeight)
            .background(alignment: .topLeading) {
                if let prompt, text.isEmpty {
                    Text(prompt)
                        .font(.prose)
                        .lineSpacing(4)
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .accessibilityHidden(true)
                }
            }
            .field(focused: focused, radius: 10)
            .accessibilityLabel(label)
    }
}

extension View {
    /// The ground of anything that takes typing, with a ring while it does.
    func field(focused: Bool = false, radius: CGFloat = Theme.radius) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Theme.field, in: shape)
            .overlay { shape.strokeBorder(Theme.accent, lineWidth: 1.5).opacity(focused ? 1 : 0) }
            .animation(Theme.quick, value: focused)
    }
}

/// A key as it is on the keyboard, e.g. "⌥".
struct Keycap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.detailStrong)
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 6)
            .frame(minWidth: 22, minHeight: 22)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

struct HotkeyKeycaps: View {
    let hotkey: Hotkey

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(hotkey.keycaps.enumerated()), id: \.offset) { _, key in
                Keycap(label: key)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hotkey.spokenName)
    }
}

/// A thin bar filled to `fraction` of its track.
struct Meter: View {
    let fraction: Double
    var tint = Theme.text
    var height: CGFloat = 3

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(Theme.selection)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(tint)
                        .frame(width: fraction > 0 ? max(height, proxy.size.width * min(fraction, 1)) : 0)
                }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
