import AppKit
import SwiftUI

/// The design tokens; docs/PLAN.md has the reasoning. A solid frame around one sheet that
/// holds everything, structure from type and space, and three colours that each mean one
/// thing: the accent is the user's side of a call, red is recording and amber is a problem.
/// Text passes 4.5:1 on every surface it sits on; the floating window, which has any page
/// behind it, leaves out the tertiary one.
enum Theme {
    // MARK: Surfaces

    /// The main window around its sheet, which is also the sidebar's ground.
    static let frame = adaptive(light: 0xE8EAED, dark: 0x08090A)
    /// What everything is read on: the main window's page, a popover, the solid window.
    static let sheet = adaptive(light: 0xFFFFFF, dark: 0x131518)
    /// Under anything that takes typing, a quiet button and code.
    static let field = adaptive(light: 0xF2F3F5, dark: 0x1F2226)
    static let fieldPressed = adaptive(light: 0xE6E8EB, dark: 0x2A2E33)
    static let hover = adaptive(light: 0x101214, dark: 0xFFFFFF, alpha: (0.035, 0.045))
    static let selection = adaptive(light: 0x101214, dark: 0xFFFFFF, alpha: (0.06, 0.08))
    /// Between the glass and the words on it. Glass can go mid-grey over a page of the
    /// opposite colour, and any thinner than this small text falls below 4.5:1 there.
    static let glassGround = adaptive(light: 0xFFFFFF, dark: 0x0E1013, alpha: (0.84, 0.8))
    /// Clear's whole background. Nothing behind it is blurred, so any lighter and words on a
    /// page behind run into the answer's.
    static let clearTint = Color(nsColor: rgb(0x07080B, 0.84))
    /// The dictation pill, dark over any app.
    static let pill = Color(nsColor: rgb(0x0E1012))

    // MARK: Lines

    static let line = adaptive(light: 0x101214, dark: 0xFFFFFF, alpha: (0.1, 0.09), contrast: (0.35, 0.35))
    /// Around a window or a sheet, to part it from what is behind.
    static let edge = adaptive(light: 0x101214, dark: 0xFFFFFF, alpha: (0.13, 0.12), contrast: (0.5, 0.5))

    /// A scroll bar that is always in view: 3:1 on the sheet.
    static let scrollBar = adaptive(light: 0x101214, dark: 0xFFFFFF, alpha: (0.46, 0.36), contrast: (0.7, 0.7))

    // MARK: Text

    static let text = adaptive(light: 0x121417, dark: 0xECEEF1)
    static let secondaryText = adaptive(light: 0x50565F, dark: 0xA9AFB9)
    static let tertiaryText = adaptive(light: 0x636973, dark: 0x8E95A0, contrast: (0x474C55, 0xB4BAC4))
    /// Words on a button filled with the text colour.
    static let onInk = adaptive(light: 0xFFFFFF, dark: 0x121417)

    // MARK: Meaning

    /// What the user said, has to do, or could say.
    static let accent = adaptive(light: 0x00A3BF, dark: 0x35BDD4)
    static let accentText = adaptive(light: 0x00708A, dark: 0x5BD3E6)
    /// The other side of a call, in a picture of it.
    static let otherSide = adaptive(light: 0x8F96A1, dark: 0x5F6772)
    static let recording = adaptive(light: 0xDB2B23, dark: 0xF23B30)
    static let warning = adaptive(light: 0x8F5200, dark: 0xF0B45F)
    /// A word a search found.
    static let found = adaptive(light: 0xFFD84D, dark: 0xF0B45F, alpha: (0.5, 0.3))

    // MARK: Layout

    static let sidebarWidth: CGFloat = 204
    static let sheetInset: CGFloat = 8
    static let listWidth: CGFloat = 300
    /// Around a list's rows, whose words are a further `rowInset` in: level with the page's.
    static let listInset = pageInset - rowInset
    static let rowInset: CGFloat = 12
    static let barHeight: CGFloat = 52
    /// What a page keeps clear at its sides.
    static let pageInset: CGFloat = 28
    /// The widest a page's text runs, its margin included.
    static let pageWidth: CGFloat = 760
    /// What the floating window keeps clear at its sides.
    static let windowInset: CGFloat = 18
    static let radius: CGFloat = 8
    static let windowRadius: CGFloat = 18

    /// macOS 26 rounds its windows more, and the sheet follows their corner.
    static let sheetRadius: CGFloat = {
        if #available(macOS 26.0, *) {
            return 16
        }
        return 8
    }()

    // MARK: Motion

    static let quick = Animation.easeOut(duration: 0.14)
    static let settle = Animation.spring(duration: 0.28, bounce: 0)

    /// A colour for light and dark mode, and a stronger one for Increase Contrast.
    private static func adaptive(light: UInt32, dark: UInt32, contrast: (UInt32, UInt32)? = nil) -> Color {
        adaptive(
            light: rgb(light), dark: rgb(dark), strongLight: rgb(contrast?.0 ?? light),
            strongDark: rgb(contrast?.1 ?? dark))
    }

    private static func adaptive(
        light: UInt32, dark: UInt32, alpha: (CGFloat, CGFloat), contrast: (CGFloat, CGFloat)? = nil
    ) -> Color {
        adaptive(
            light: rgb(light, alpha.0), dark: rgb(dark, alpha.1), strongLight: rgb(light, (contrast ?? alpha).0),
            strongDark: rgb(dark, (contrast ?? alpha).1))
    }

    private static func adaptive(light: NSColor, dark: NSColor, strongLight: NSColor, strongDark: NSColor) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                switch appearance.bestMatch(from: [
                    .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
                ]) {
                case .darkAqua?: dark
                case .accessibilityHighContrastAqua?: strongLight
                case .accessibilityHighContrastDarkAqua?: strongDark
                default: light
                }
            })
    }

    private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// The type scale: the system face in a few sizes, with figures set wide like a readout.
extension Font {
    /// A page's own title.
    static let display = Font.system(size: 26, weight: .semibold)
    /// The section's name in the bar, and a sheet's title.
    static let heading = Font.system(size: 15, weight: .semibold)
    /// A summary, a transcript and anything else read at length.
    static let prose = Font.system(size: 14)
    static let row = Font.system(size: 13)
    static let rowStrong = Font.system(size: 13, weight: .medium)
    /// What is under or beside a row's title.
    static let detail = Font.system(size: 12)
    static let detailStrong = Font.system(size: 12, weight: .medium)
    static let small = Font.system(size: 11)
    /// Times and counts, which line up from one row to the next.
    static let clock = Font.system(size: 12).monospacedDigit()
    /// Figures that stand alone, so each digit has its own width.
    static let readout = Font.system(size: 19, weight: .medium).width(.expanded)
    static let largeReadout = Font.system(size: 30, weight: .medium).width(.expanded)
    static let code = Font.system(size: codeSize, design: .monospaced)

    static let codeSize: CGFloat = 12.5
    static let answerSize: CGFloat = 17
    /// An answer on the floating window, read at a glance while talking.
    static let answer = Font.system(size: answerSize)
}

/// A one-pixel line across, at any display scale.
struct Hairline: View {
    var color = Theme.line
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        color
            .frame(height: 1 / displayScale)
            .accessibilityHidden(true)
    }
}
