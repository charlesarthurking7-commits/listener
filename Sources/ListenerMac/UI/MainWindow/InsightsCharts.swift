import ListenerCore
import SwiftUI

/// A bar for each day, as many as fit, as tall as what was dictated on it. Hovering a day
/// says how much that was.
struct DailyWords: View {
    let stats: DictationStats
    @State private var width: CGFloat = 0
    @State private var hovered: Int?

    private static let step: CGFloat = 6
    private static let bar: CGFloat = 3
    private static let height: CGFloat = 72

    /// Oldest first, today last.
    private struct Day {
        var date: Date
        var words: Int
    }

    var body: some View {
        let days = days
        VStack(alignment: .leading, spacing: 0) {
            Canvas { context, size in
                draw(days, in: context, size: size)
            }
            .frame(height: Self.height + 22)
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let index = Int(point.x / Self.step)
                    hovered = days.indices.contains(index) ? index : nil
                case .ended:
                    hovered = nil
                }
            }
            Text(caption(days))
                .font(.clock)
                .foregroundStyle(hovered == nil ? Theme.tertiaryText : Theme.text)
                .padding(.top, 8)
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Words dictated each day: \(caption(days))")
    }

    private var days: [Day] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let count = min(max(Int(width / Self.step), 0), 366)
        return (0..<count).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: today).map {
                Day(date: $0, words: stats.totals(on: $0, calendar: calendar)?.words ?? 0)
            }
        }
    }

    private func draw(_ days: [Day], in context: GraphicsContext, size: CGSize) {
        let busiest = Double(days.map(\.words).max() ?? 0)
        var labelEnd = -CGFloat.infinity
        for (index, day) in days.enumerated() {
            let x = CGFloat(index) * Self.step
            let height: CGFloat = busiest > 0 && day.words > 0 ? max(2, Double(day.words) / busiest * Self.height) : 0
            let color =
                switch (index == hovered, height) {
                case (true, _): Theme.text
                case (false, 0): Theme.line
                case (false, _): Theme.accent
                }
            // A day without dictation keeps a mark on the line, so the days can be counted.
            let shown = max(height, 1)
            context.fill(
                Path(
                    roundedRect: CGRect(x: x, y: Self.height - shown, width: Self.bar, height: shown),
                    cornerRadius: min(Self.bar, shown) / 2),
                with: .color(color))
            // A month's name under its first day, where there is room.
            if Calendar.current.component(.day, from: day.date) == 1 {
                let label = context.resolve(
                    Text(day.date.formatted(.dateTime.month(.abbreviated)))
                        .font(.small)
                        .foregroundStyle(Theme.tertiaryText))
                let width = label.measure(in: CGSize(width: 100, height: 20)).width
                if x > labelEnd + 8, x + width <= size.width {
                    context.draw(label, at: CGPoint(x: x, y: Self.height + 8), anchor: .topLeading)
                    labelEnd = x + width
                }
            }
        }
    }

    private func caption(_ days: [Day]) -> String {
        if let hovered, days.indices.contains(hovered) {
            let day = days[hovered]
            let date = day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            return "\(date): "
                + (day.words == 0 ? "no dictation" : day.words == 1 ? "1 word" : "\(day.words.formatted()) words")
        }
        let used = days.count(where: { $0.words > 0 })
        return "\(used) \(used == 1 ? "day" : "days") of the last \(days.count)"
    }
}

/// Speaking against typing on one scale, with what lies between them filled in.
struct SpeedGauge: View {
    /// Nil until enough has been said to measure.
    let wordsPerMinute: Int?

    var body: some View {
        if let wordsPerMinute {
            Canvas { context, size in
                draw(Double(wordsPerMinute), in: context, size: size)
            }
            .frame(height: 46)
            .help("Words a minute while you speak, from fn fn to fn, pauses included, against typing at 40")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("You speak at \(wordsPerMinute) words a minute, against typing at 40")
        } else {
            Text("Shows once you've spoken for 20 seconds.")
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private func draw(_ speed: Double, in context: GraphicsContext, size: CGSize) {
        let top = max(200, (speed / 50).rounded(.up) * 50)
        let line: CGFloat = 24
        func x(_ speed: Double) -> CGFloat { speed / top * size.width }
        func text(_ text: String, _ color: Color) -> Text {
            Text(text).font(.clock).foregroundStyle(color)
        }

        context.fill(Path(CGRect(x: 0, y: line, width: size.width, height: 1)), with: .color(Theme.line))
        for tick in stride(from: 0, through: top, by: 50) {
            let anchor: UnitPoint = tick == 0 ? .topLeading : tick == top ? .topTrailing : .top
            context.draw(text("\(Int(tick))", Theme.tertiaryText), at: CGPoint(x: x(tick), y: line + 8), anchor: anchor)
        }
        let typing = x(DictationStats.typingWPM)
        let speaking = x(speed)
        context.fill(
            Path(CGRect(x: min(typing, speaking), y: line - 1, width: abs(speaking - typing), height: 3)),
            with: .color(Theme.accent))
        mark(at: typing, color: Theme.otherSide, line: line, in: context)
        mark(at: speaking, color: Theme.accent, line: line, in: context)
        // Each name leads away from the other mark, so the two never meet.
        context.draw(
            text("Typing \(Int(DictationStats.typingWPM))", Theme.secondaryText), at: CGPoint(x: typing, y: line - 8),
            anchor: speaking < typing ? .bottomLeading : .bottomTrailing)
        context.draw(
            text("You \(Int(speed))", Theme.accentText), at: CGPoint(x: speaking, y: line - 8),
            anchor: speaking < typing || speaking > size.width - 60 ? .bottomTrailing : .bottomLeading)
    }

    private func mark(at x: CGFloat, color: Color, line: CGFloat, in context: GraphicsContext) {
        context.fill(
            Path(roundedRect: CGRect(x: x - 1.5, y: line - 5.5, width: 3, height: 12), cornerRadius: 1.5),
            with: .color(color))
    }
}
