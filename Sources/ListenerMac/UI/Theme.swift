import AppKit
import ListenerCore
import SwiftUI

/// The design tokens: a 4 pt grid, an ink sidebar beside white or near-black pages with
/// hairline edges, one electric blue for what Listener does, red only for recording and
/// amber only for what is meant for the user alone. Every colour follows light and dark
/// mode, and text colours pass 4.5:1 on the surfaces they sit on.
enum Theme {
    // MARK: Grounds

    /// The floating window's own ground when it is Solid.
    static let windowBackground = Color.adaptive(light: rgb(0xFCFCFD), dark: rgb(0x101217))
    /// The main window's sidebar: the app icon's ink in light and dark mode alike. Its
    /// content is laid out in dark mode, so every other token reads on it.
    static let sidebar = Color(nsColor: rgb(0x0B0C11))
    /// The column beside the sidebar: a list of calls, call types or settings pages.
    static let pane = Color.adaptive(light: rgb(0xF6F7F9), dark: rgb(0x0F1116))
    /// The page itself.
    static let canvas = Color.adaptive(light: rgb(0xFFFFFF), dark: rgb(0x13151A))
    /// A group of rows on the page, inside a hairline.
    static let tile = Color.adaptive(light: rgb(0xFFFFFF), dark: rgb(0x181B21))
    /// Cards and panels on the floating window.
    static let surface = Color.adaptive(light: rgb(0xFFFFFF), dark: rgb(0x181B21))
    /// What is picked: a list row, the on segment of a switch.
    static let raised = Color.adaptive(light: rgb(0xFFFFFF), dark: rgb(0x2A2E38))
    /// The face of a secondary button or a menu.
    static let control = Color.adaptive(light: rgb(0xFFFFFF), dark: rgb(0x1D2027))
    static let controlPressed = Color.adaptive(light: rgb(0xF0F1F4), dark: rgb(0x272B34))
    /// The track of a segmented control, a field or a block of code.
    static let well = Color.adaptive(light: rgb(0xF1F2F5), dark: rgb(0x0C0D11))
    static let hover = Color.adaptive(light: rgb(0x0B0D12, 0.04), dark: rgb(0xFFFFFF, 0.05))
    static let selection = Color.adaptive(light: rgb(0x0B0D12, 0.07), dark: rgb(0xFFFFFF, 0.09))

    // MARK: Edges

    static let border = Color.adaptive(light: rgb(0x0B0D12, 0.1), dark: rgb(0xFFFFFF, 0.09))
    static let hairline = Color.adaptive(light: rgb(0x0B0D12, 0.08), dark: rgb(0xFFFFFF, 0.07))
    /// The window's own edge: enough to separate it from a page of the same colour.
    static let windowEdge = Color.adaptive(light: rgb(0x0B0D12, 0.14), dark: rgb(0xFFFFFF, 0.1))

    // MARK: Text

    static let text = Color.adaptive(light: rgb(0x0B0D12), dark: rgb(0xECEEF2))
    /// Paragraphs: a touch softer than headings, so long text is easy on the eye.
    static let proseText = Color.adaptive(light: rgb(0x1D2028), dark: rgb(0xD3D6DD))
    static let secondaryText = Color.adaptive(light: rgb(0x4A5060), dark: rgb(0xA1A7B3))
    static let tertiaryText = Color.adaptive(light: rgb(0x687082), dark: rgb(0x8B92A0))

    /// The other side in a call's timeline, beside the user's in the text colour: lighter,
    /// so the two differ without colour and the accent is left for Listener's answers.
    static let otherSpeaker = Color.adaptive(light: rgb(0xC5C9D2), dark: rgb(0x4A4F5B))

    // MARK: Colour that means something

    /// What Listener does: the one button to press, a switch that is on, an answer.
    static let accent = Color.adaptive(light: rgb(0x2457FF), dark: rgb(0x3A66FF))
    static let onAccent = Color.white
    /// The accent as text or an icon on the window's ground.
    static let accentText = Color.adaptive(light: rgb(0x1E49E2), dark: rgb(0x8FB0FF))
    static let accentTint = Color.adaptive(light: rgb(0x2457FF, 0.08), dark: rgb(0x3A66FF, 0.18))
    static let recording = Color.adaptive(light: rgb(0xDC2626), dark: rgb(0xFF4D4F))
    static let recordingText = Color.adaptive(light: rgb(0xB91C1C), dark: rgb(0xFF8A8C))
    static let recordingTint = Color.adaptive(light: rgb(0xDC2626, 0.07), dark: rgb(0xFF4D4F, 0.12))
    static let ready = Color.adaptive(light: rgb(0x12A150), dark: rgb(0x3FCF8E))
    static let danger = Color.adaptive(light: rgb(0xDC2626), dark: rgb(0xFF6B6B))
    /// Notes meant only for the user, and the other side of the call.
    static let amber = Color.adaptive(light: rgb(0xB45309), dark: rgb(0xF2B36A))
    static let noteFill = Color.adaptive(light: rgb(0xFFF7EA), dark: rgb(0xF2B36A, 0.08))
    static let noteBorder = Color.adaptive(light: rgb(0xB45309, 0.18), dark: rgb(0xF2B36A, 0.18))
    /// Clear's whole background: dark enough under light text to read over video or a
    /// busy desktop, light enough to see through.
    static let clearTint = Color(nsColor: rgb(0x07080B, 0.46))

    // MARK: Type

    static let transcriptFont = Font.geist(14)
    static let transcriptLineSpacing: CGFloat = 4
    static let answerSize: CGFloat = 17
    static let answerFont = Font.geist(answerSize)
    static let answerLineSpacing: CGFloat = 5
    static let metaFont = Font.geistMono(11)
    static let labelFont = Font.geistMono(10, .medium)

    // MARK: Layout

    static let gutter: CGFloat = 16
    /// What a page keeps clear at its sides, and a list column beside it.
    static let pageInset: CGFloat = 28
    static let paneInset: CGFloat = 18
    static let headerHeight: CGFloat = 52
    static let cardRadius: CGFloat = 10
    static let windowRadius: CGFloat = 14
    static let bannerRadius: CGFloat = 8
    static let controlRadius: CGFloat = 7
    static let cardInset: CGFloat = 10
    /// Pages kept for the next plan, in the window and the menu.
    static let keptPagesSymbol = "rectangle.stack"

    static let keycapFill = Color.adaptive(light: rgb(0xF1F2F5), dark: rgb(0xFFFFFF, 0.06))
    static let keycapEdge = Color.adaptive(light: rgb(0x0B0D12, 0.1), dark: rgb(0xFFFFFF, 0.1))

    private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension Color {
    /// A colour that follows the window's light or dark appearance.
    static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            })
    }
}

extension Speaker {
    /// The text colour for the user, amber for the other side.
    var tint: Color {
        switch self {
        case .me: Theme.text
        case .them: Theme.amber
        }
    }

    var spokenName: String {
        switch self {
        case .me: "You"
        case .them: "Them"
        }
    }
}

extension AnswerTier {
    var title: String {
        switch self {
        case .quick: "Quick"
        case .deep: "Deep"
        case .recap: "Recap"
        }
    }

    /// What the card holds, for help text and VoiceOver, e.g. "quick answer".
    var noun: String {
        switch self {
        case .quick: "quick answer"
        case .deep: "deep answer"
        case .recap: "recap"
        }
    }

    var symbol: String {
        switch self {
        case .quick: "bolt.fill"
        case .deep: "sparkles"
        case .recap: "list.bullet"
        }
    }

    /// One accent for every tier: the label and the icon tell them apart.
    var tint: Color { Theme.accentText }
}

/// The answers there is a button for: three from what was said, three from the screen.
enum AnswerKind: CaseIterable {
    case quick, deep, recap, plan, solution, screen

    init(_ card: AnswerCard) {
        self.init(tier: card.tier, screen: card.screen)
    }

    /// An answer saved before screen answers had kinds only says that it saw the screen.
    init(_ answer: AnswerRecord) {
        self.init(tier: answer.tier, screen: answer.screenAsk ?? (answer.sawScreen == true ? .question : nil))
    }

    private init(tier: AnswerTier, screen: ScreenAsk?) {
        self =
            switch (screen, tier) {
            case (.plan?, _): .plan
            case (.solution?, _): .solution
            case (.question?, _): .screen
            case (nil, .quick): .quick
            case (nil, .deep): .deep
            case (nil, .recap): .recap
            }
    }

    var screen: ScreenAsk? {
        switch self {
        case .plan: .plan
        case .solution: .solution
        case .screen: .question
        case .quick, .deep, .recap: nil
        }
    }

    var tier: AnswerTier {
        switch self {
        case .quick, .screen: .quick
        case .deep, .plan, .solution: .deep
        case .recap: .recap
        }
    }

    var hotkeyAction: HotkeyAction { screen?.hotkeyAction ?? tier.hotkeyAction }

    var title: String {
        switch self {
        case .plan: "Plan"
        case .solution: "Solution"
        case .screen: "Screen"
        case .quick, .deep, .recap: tier.title
        }
    }

    /// What the card holds, for help text and VoiceOver, e.g. "quick answer".
    var noun: String {
        switch self {
        case .plan: "plan"
        case .solution: "solution"
        case .screen: "screen answer"
        case .quick, .deep, .recap: tier.noun
        }
    }

    var symbol: String {
        switch self {
        case .plan: "list.number"
        case .solution: "chevron.left.forwardslash.chevron.right"
        case .screen: "display"
        case .quick, .deep, .recap: tier.symbol
        }
    }
}

/// A one-pixel separator at any display scale.
struct Hairline: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1 / displayScale)
            .accessibilityHidden(true)
    }
}

extension View {
    /// A rounded panel behind the view, `fill` inside a hairline `stroke`.
    func panel(
        _ fill: Color = Theme.surface, radius: CGFloat = Theme.cardRadius, stroke: Color = Theme.border,
        lineWidth: CGFloat = 1
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(fill, in: shape).overlay { shape.strokeBorder(stroke, lineWidth: lineWidth) }
    }
}

/// A small uppercase label in the fixed-width face, e.g. "FOR YOU".
struct SectionLabel: View {
    let text: String
    var tint = Theme.tertiaryText

    init(_ text: String, tint: Color = Theme.tertiaryText) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text)
            .font(Theme.labelFont)
            .tracking(0.3)
            .textCase(.uppercase)
            .foregroundStyle(tint)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A key drawn as a keycap, e.g. "⌥" or "⌃⌥L".
struct Keycap: View {
    let label: String
    var large = false
    /// On an accent button, where the usual keycap would be invisible.
    var onAccent = false

    var body: some View {
        Text(label)
            .font(.geist(large ? 12 : 11, .medium))
            .foregroundStyle(onAccent ? Color.white.opacity(0.92) : Theme.secondaryText)
            .padding(.horizontal, 5)
            .frame(minWidth: large ? 22 : 18, minHeight: large ? 22 : 18)
            .background(
                onAccent ? Color.white.opacity(0.17) : Theme.keycapFill,
                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
            )
            .overlay {
                if !onAccent {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.keycapEdge, lineWidth: 1)
                }
            }
    }
}

/// A shortcut as separate keycaps (large) or as one compact keycap.
struct HotkeyKeycaps: View {
    let hotkey: Hotkey
    var large = false
    var onAccent = false

    var body: some View {
        Group {
            if large {
                HStack(spacing: 3) {
                    ForEach(Array(hotkey.keycaps.enumerated()), id: \.offset) { _, key in
                        Keycap(label: key, large: true, onAccent: onAccent)
                    }
                }
            } else {
                Keycap(label: hotkey.displayString, onAccent: onAccent)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hotkey.spokenName)
    }
}

/// The answer's kind, as a small tinted chip with its icon.
struct KindBadge: View {
    let kind: AnswerKind

    var body: some View {
        Label(kind.title, systemImage: kind.symbol)
            .labelStyle(CompactLabelStyle(spacing: 5))
            .font(.geist(11.5, .medium))
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityLabel(kind.hotkeyAction.title)
    }
}

struct CompactLabelStyle: LabelStyle {
    var spacing: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: spacing) {
            configuration.icon
                .imageScale(.small)
            configuration.title
        }
    }
}

/// The one thing to do on a screen, in the accent. The floating window is never key, and
/// macOS draws `.borderedProminent` buttons grey in a window that is not key, so this
/// keeps its colour.
struct FilledButtonStyle: ButtonStyle {
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        ControlButton(configuration: configuration, filled: true, small: small)
    }
}

/// The quieter button for everything else, such as Stop or Show in Finder.
struct SoftButtonStyle: ButtonStyle {
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        ControlButton(configuration: configuration, filled: false, small: small)
    }
}

private struct ControlButton: View {
    let configuration: ButtonStyleConfiguration
    let filled: Bool
    let small: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: small ? 6 : Theme.controlRadius, style: .continuous)
        let lit = configuration.isPressed || (hovering && isEnabled)
        configuration.label
            .labelStyle(CompactLabelStyle(spacing: small ? 5 : 6))
            .font(.geist(small ? 12 : 12.5, .medium))
            .foregroundStyle(filled ? Theme.onAccent : Theme.text)
            .padding(.horizontal, small ? 9 : 12)
            .frame(height: small ? 26 : 30)
            .background(filled ? Theme.accent : lit ? Theme.controlPressed : Theme.control, in: shape)
            .overlay {
                if filled {
                    shape.fill(configuration.isPressed ? .black.opacity(0.16) : .white.opacity(hovering ? 0.1 : 0))
                } else {
                    shape.strokeBorder(Theme.border, lineWidth: 1)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovering = $0 }
    }
}

/// A square, borderless icon button that shows a soft fill on hover.
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 28
    /// Drawn as switched on, e.g. the transcript while it shows.
    var isOn = false
    /// Near the text colour, for a bar with no ground of its own under it.
    var strong = false

    func makeBody(configuration: Configuration) -> some View {
        HoverSquare(configuration: configuration, size: size, isOn: isOn, strong: strong)
    }
}

private struct HoverSquare: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    let isOn: Bool
    let strong: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size > 24 ? 7 : 6, style: .continuous)
        configuration.label
            .font(.system(size: size > 24 ? 12 : 11, weight: .medium))
            .foregroundStyle(isOn || hovering ? Theme.text : strong ? Theme.proseText : Theme.tertiaryText)
            .frame(width: size, height: size)
            .background(
                isOn || (isEnabled && (hovering || configuration.isPressed)) ? Theme.selection : .clear, in: shape
            )
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}

/// Text-only button in the accent colour, for actions inside banners and lists.
struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.geist(12, .medium))
            .foregroundStyle(Theme.accentText)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}
