import SwiftUI

/// Picks one of a few: a segmented control on a track, or loose text tabs where there
/// may be more options than fit, as with call types.
struct Segments<Value: Hashable>: View {
    struct Option {
        var value: Value
        var title: String
        /// A count after the title, e.g. the number of answers.
        var count: Int?
    }

    let options: [Option]
    @Binding var selection: Value
    var label: String
    /// Without the track, each option stands alone and the row can scroll.
    var loose = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                Button {
                    selection = option.value
                } label: {
                    HStack(spacing: 6) {
                        Text(option.title)
                        if let count = option.count {
                            Text("\(count)")
                                .font(.geistMono(11))
                                .foregroundStyle(Theme.tertiaryText)
                        }
                    }
                }
                .buttonStyle(SegmentStyle(isOn: option.value == selection, loose: loose))
                .accessibilityAddTraits(option.value == selection ? .isSelected : [])
            }
        }
        .padding(loose ? 0 : 2)
        .background(loose ? .clear : Theme.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

private struct SegmentStyle: ButtonStyle {
    let isOn: Bool
    let loose: Bool

    func makeBody(configuration: Configuration) -> some View {
        Segment(configuration: configuration, isOn: isOn, loose: loose)
    }
}

private struct Segment: View {
    let configuration: ButtonStyleConfiguration
    let isOn: Bool
    let loose: Bool
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        configuration.label
            .font(.geist(12.5, .medium))
            .foregroundStyle(isOn || hovering ? Theme.text : Theme.secondaryText)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(fill, in: shape)
            .overlay {
                if isOn && !loose {
                    shape.strokeBorder(Theme.border, lineWidth: 1)
                }
            }
            .contentShape(shape)
            .onHover { hovering = $0 }
    }

    private var fill: Color {
        if isOn {
            return loose ? Theme.selection : Theme.raised
        }
        return loose && (hovering || configuration.isPressed) ? Theme.hover : .clear
    }
}

extension View {
    /// A group of rows on the page: the tile colour inside a hairline.
    func tile(radius: CGFloat = Theme.cardRadius) -> some View {
        panel(Theme.tile, radius: radius, stroke: Theme.border)
    }

    /// Set as a title or heading: medium Geist, tighter the larger it is.
    func heading(_ size: CGFloat) -> some View {
        font(.geist(size, .medium)).tracking(-size * 0.02)
    }
}

/// A heading over a group, with a count or a button on the right.
struct SectionHeading<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .heading(15)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            accessory()
                .font(.geist(12.5))
                .foregroundStyle(Theme.tertiaryText)
        }
        .padding(.bottom, 10)
    }
}

extension SectionHeading where Accessory == EmptyView {
    init(_ title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// An icon on a small square at the start of a row.
struct Glyph: View {
    let symbol: String
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(Theme.secondaryText)
            .frame(width: size, height: size)
            .background(Theme.well, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension View {
    /// A list row's ground: a soft fill while it is picked, a fainter one on hover.
    func rowBackground(isOn: Bool, hovering: Bool, radius: CGFloat = 8) -> some View {
        background(
            isOn ? Theme.selection : hovering ? Theme.hover : .clear,
            in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// A square tick box, filled with the accent once ticked.
struct Checkbox: View {
    let isOn: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
        shape
            .fill(isOn ? Theme.accent : .clear)
            .overlay {
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                } else {
                    shape.strokeBorder(Theme.tertiaryText.opacity(0.7), lineWidth: 1.25)
                }
            }
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

/// An on and off switch in the accent.
struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .top, spacing: 14) {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
                Capsule()
                    .fill(configuration.isOn ? Theme.accent : Theme.tertiaryText.opacity(0.35))
                    .frame(width: 30, height: 18)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(.white)
                            .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                            .padding(2)
                    }
                    .animation(.snappy(duration: 0.15), value: configuration.isOn)
                    .padding(.top, 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// A pop-up menu drawn like the window's other controls: its value and a chevron.
struct SelectMenu<Content: View>: View {
    let title: String
    let label: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        Menu(content: content) {
            HStack(spacing: 6) {
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(SelectButtonStyle())
        .accessibilityLabel(label)
        .accessibilityValue(title)
    }
}

private struct SelectButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        configuration.label
            .font(.geist(12.5, .medium))
            .foregroundStyle(Theme.text)
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .frame(height: 28)
            .background(
                configuration.isPressed || (hovering && isEnabled) ? Theme.controlPressed : Theme.control, in: shape
            )
            .overlay { shape.strokeBorder(Theme.border, lineWidth: 1) }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

/// A text field with a magnifying glass and a clear button.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var shortcut: String?
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(focused ? Theme.secondaryText : Theme.tertiaryText)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.geist(13))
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
            } else if let shortcut {
                Keycap(label: shortcut)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: 32)
        .background(Theme.control, in: shape)
        .overlay { shape.strokeBorder(focused ? Theme.accent.opacity(0.7) : Theme.border, lineWidth: 1) }
        .animation(.easeOut(duration: 0.12), value: focused)
    }
}

/// Multi-line text that saves as it is typed.
struct TextArea: View {
    @Binding var text: String
    var label: String
    var prompt: String?
    var minHeight: CGFloat = 96
    var font: Font = .geist(13.5)
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        TextEditor(text: $text)
            .font(font)
            .foregroundStyle(Theme.text)
            .lineSpacing(3)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.automatic)
            .focused($focused)
            .padding(.horizontal, 9)
            .padding(.vertical, 12)
            .frame(minHeight: minHeight)
            .background(Theme.tile, in: shape)
            .overlay(alignment: .topLeading) {
                if let prompt, text.isEmpty {
                    Text(prompt)
                        .font(font)
                        .lineSpacing(3)
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
            }
            .overlay { shape.strokeBorder(focused ? Theme.accent.opacity(0.7) : Theme.border, lineWidth: 1) }
            .accessibilityLabel(label)
    }
}

extension View {
    /// A card on the window: the surface colour inside a hairline, with rounded corners.
    func card(radius: CGFloat = Theme.cardRadius) -> some View {
        panel(Theme.surface, radius: radius, stroke: Theme.border)
    }
}

/// Listener's mark, as the app icon draws it at 32 px (scripts/make-icon.py): an L with
/// a cursor waiting after it in the accent. Drawn rather than an image so it stays sharp
/// at any size. On the sidebar, which is the icon's own ink, it goes without its tile:
/// `size` is then the height of the L.
struct AppMark: View {
    var size: CGFloat = 22
    var tile = true

    private static let ink = Color(.sRGB, red: 0x0B / 255, green: 0x0C / 255, blue: 0x11 / 255)
    private static let line = Color(.sRGB, red: 0xF4 / 255, green: 0xF5 / 255, blue: 0xF7 / 255)
    private static let cursor = Color(.sRGB, red: 0x4D / 255, green: 0x7C / 255, blue: 0xFF / 255)

    var body: some View {
        if tile {
            let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            // On a 32-unit tile the glyph is 15 by 12, a unit left of centre.
            glyph(unit: size / 32)
                .offset(x: -size / 64)
                .frame(width: size, height: size)
                .background(Self.ink, in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.1), lineWidth: 1) }
        } else {
            glyph(unit: size / 12)
        }
    }

    /// Strokes 3 units thick: the L 12 high with a foot of 7, then a gap of 2 and a
    /// cursor 6 long on the same line.
    private func glyph(unit: CGFloat) -> some View {
        Canvas { context, _ in
            let bars: [(CGRect, Color)] = [
                (CGRect(x: 0, y: 0, width: 3, height: 12), Self.line),
                (CGRect(x: 0, y: 9, width: 7, height: 3), Self.line),
                (CGRect(x: 9, y: 9, width: 6, height: 3), Self.cursor),
            ]
            for (bar, color) in bars {
                context.fill(Path(bar.applying(.init(scaleX: unit, y: unit))), with: .color(color))
            }
        }
        .frame(width: 15 * unit, height: 12 * unit)
        .accessibilityHidden(true)
    }
}

/// A fenced block of code on a quiet tile, in a fixed width. A line too long for the
/// card wraps under its own first character, so the indentation still reads.
struct CodeBlock: View {
    let code: String
    /// Off in the floating window, which never takes the keyboard.
    var selectable = false

    private static let size: CGFloat = 12.5
    /// One character's width, for indenting a line by its leading spaces.
    private static let characterWidth: CGFloat = {
        let font =
            NSFont(name: "GeistMono-Regular", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        return ("0" as NSString).size(withAttributes: [.font: font]).width
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                let indent = line.prefix { $0 == " " }.count
                Text(line.isEmpty ? " " : String(line.dropFirst(indent)))
                    .textSelection(selectable)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, CGFloat(indent) * Self.characterWidth)
            }
        }
        .font(.geistMono(Self.size))
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .panel(Theme.well, radius: 8, stroke: Theme.border)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Code: \(code)")
    }

    private var lines: [Substring] {
        code.replacing("\t", with: "    ").split(separator: "\n", omittingEmptySubsequences: false)
    }
}

extension View {
    @ViewBuilder
    fileprivate func textSelection(_ isOn: Bool) -> some View {
        if isOn {
            textSelection(.enabled)
        } else {
            textSelection(.disabled)
        }
    }
}
