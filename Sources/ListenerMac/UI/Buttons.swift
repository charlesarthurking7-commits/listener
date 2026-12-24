import SwiftUI

/// The one thing to do on a screen, in the text colour. The floating window is never key,
/// and macOS draws `.borderedProminent` grey in a window that is not key, so this keeps
/// its own fill.
struct MainButtonStyle: ButtonStyle {
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        WordButton(configuration: configuration, isMain: true, small: small)
    }
}

/// Every other button with a word on it.
struct QuietButtonStyle: ButtonStyle {
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        WordButton(configuration: configuration, isMain: false, small: small)
    }
}

private struct WordButton: View {
    let configuration: ButtonStyleConfiguration
    let isMain: Bool
    let small: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let isLit = configuration.isPressed || (hovering && isEnabled)
        configuration.label
            .labelStyle(TightLabelStyle())
            .font(small ? .detailStrong : .rowStrong)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(isMain ? Theme.onInk : Theme.text)
            .padding(.horizontal, small ? 11 : 14)
            .frame(height: small ? 26 : 30)
            .background(isMain ? Theme.text.opacity(isLit ? 0.85 : 1) : isLit ? Theme.fieldPressed : Theme.field)
            .clipShape(Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}

/// An icon alone, with a soft disc under it on hover.
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 28
    /// Drawn as switched on, e.g. the transcript while it shows.
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        IconButton(configuration: configuration, size: size, isOn: isOn)
    }
}

private struct IconButton: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let isLit = isEnabled && (hovering || configuration.isPressed)
        configuration.label
            .font(.system(size: size > 24 ? 13 : 11, weight: .medium))
            .foregroundStyle(isOn || isLit ? Theme.text : Theme.secondaryText)
            .frame(width: size, height: size)
            .background(isOn || isLit ? Theme.selection : .clear, in: Circle())
            .contentShape(Circle())
            .opacity(isEnabled ? 1 : 0.35)
            .onHover { hovering = $0 }
    }
}

/// Words that do something in the middle of other words, underlined rather than coloured.
struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.detailStrong)
            .foregroundStyle(Theme.text)
            .underline(color: Theme.tertiaryText)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

struct TightLabelStyle: LabelStyle {
    var spacing: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: spacing) {
            configuration.icon
                .imageScale(.small)
            configuration.title
        }
    }
}

/// The answer buttons and a list's rows: words on the page itself, which take a soft
/// ground on hover and keep it while picked.
struct RowButtonStyle: ButtonStyle {
    var isOn = false
    var radius = Theme.radius

    func makeBody(configuration: Configuration) -> some View {
        RowButton(configuration: configuration, isOn: isOn, radius: radius)
    }
}

private struct RowButton: View {
    let configuration: ButtonStyleConfiguration
    let isOn: Bool
    let radius: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .background(isOn ? Theme.selection : isEnabled && hovering ? Theme.hover : .clear, in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}

/// Copies something, and says so for a moment.
struct CopyButton: View {
    let title: String
    let copy: () -> Void
    @State private var copied = false

    var body: some View {
        Button {
            copy()
            copied = true
        } label: {
            // Both are laid out, so the button keeps its width.
            ZStack {
                Text(title)
                    .opacity(copied ? 0 : 1)
                Label("Copied", systemImage: "checkmark")
                    .opacity(copied ? 1 : 0)
            }
        }
        .buttonStyle(QuietButtonStyle(small: true))
        .accessibilityLabel(copied ? "Copied" : title)
        .task(id: copied) {
            if copied {
                try? await Task.sleep(for: .seconds(1.6))
                copied = false
            }
        }
    }
}
