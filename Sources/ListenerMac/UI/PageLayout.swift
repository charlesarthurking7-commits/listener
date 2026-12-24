import SwiftUI

/// A page under the bar: its content in one column, scrolling.
struct Page<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0, content: content)
                .frame(maxWidth: Theme.pageWidth, alignment: .leading)
                .padding(.horizontal, Theme.pageInset)
                .padding(.top, 12)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity, alignment: .leading)
                .thinScrollBar()
        }
        .scrollBarClearOfCorner()
    }
}

/// A part of a page: its name in the margin and its content beside it, or under it where
/// the page is narrow.
struct Entry<Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        MarginLayout {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.rowStrong)
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail)
                        .font(.detail)
                        .foregroundStyle(Theme.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 0, content: content)
        }
    }
}

/// Two views: the first in the margin, the second beside it with their first lines level.
/// Where there is no room for a margin the second goes under the first.
struct MarginLayout: Layout {
    static let margin: CGFloat = 120
    static let gap: CGFloat = 20
    private static let narrowest: CGFloat = 540

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = width(for: proposal)
        let frames = frames(for: subviews, in: width)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        for (subview, frame) in zip(subviews, frames(for: subviews, in: bounds.width)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func width(for proposal: ProposedViewSize) -> CGFloat {
        guard let width = proposal.width, width.isFinite else {
            return Theme.pageWidth
        }
        return width
    }

    private func frames(for subviews: Subviews, in width: CGFloat) -> [CGRect] {
        guard let label = subviews.first, let content = subviews.last, subviews.count == 2 else {
            return []
        }
        guard width >= Self.narrowest else {
            let top = label.sizeThatFits(ProposedViewSize(width: width, height: nil))
            let bottom = content.sizeThatFits(ProposedViewSize(width: width, height: nil))
            return [
                CGRect(x: 0, y: 0, width: width, height: top.height),
                CGRect(x: 0, y: top.height + 10, width: width, height: bottom.height),
            ]
        }
        let left = label.dimensions(in: ProposedViewSize(width: Self.margin, height: nil))
        let right = content.dimensions(in: ProposedViewSize(width: width - Self.margin - Self.gap, height: nil))
        // A picture has no line of text to be level with, so it starts at the top.
        let leftLine = left[explicit: .firstTextBaseline] ?? 0
        let rightLine = right[explicit: .firstTextBaseline] ?? leftLine
        let line = max(leftLine, rightLine)
        return [
            CGRect(x: 0, y: line - leftLine, width: Self.margin, height: left.height),
            CGRect(
                x: Self.margin + Self.gap, y: line - rightLine, width: width - Self.margin - Self.gap,
                height: right.height),
        ]
    }
}

/// A figure and what it counts, with no box around them.
struct Readout: View {
    let label: String
    let value: String
    /// What to measure it against, under it.
    var detail: String?
    var tint = Theme.text
    var isLarge = false

    var body: some View {
        VStack(alignment: .leading, spacing: isLarge ? 6 : 4) {
            Text(label)
                .font(.detail)
                .foregroundStyle(Theme.tertiaryText)
            Text(value)
                .font(isLarge ? .largeReadout : .readout)
                .foregroundStyle(tint)
            if let detail {
                Text(detail)
                    .font(.detail)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Readouts in a row, closing up before they run out of room.
struct ReadoutRow<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 40, content: content)
            HStack(alignment: .top, spacing: 24, content: content)
            HStack(alignment: .top, spacing: 14, content: content)
        }
    }
}

/// A section or a search with nothing in it: what will be here and how it gets here.
struct Placeholder<Actions: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.display)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.prose)
                .lineSpacing(5)
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 10)
            actions()
                .padding(.top, 20)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 440, alignment: .leading)
    }
}

extension Placeholder where Actions == EmptyView {
    init(title: String, detail: String) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}

/// A problem with the last action, on the page it happened on.
struct Message: View {
    let text: String
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.small)
                .foregroundStyle(Theme.warning)
                .accessibilityHidden(true)
            Text(text)
                .font(.row)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(IconButtonStyle(size: 20))
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .field(radius: 10)
    }
}
