import ListenerCore
import SwiftUI

/// A call as it was spoken: the user above the line in the accent, the other side below it,
/// each bar as tall as what was said in that slice of the call. A line across both marks
/// where an answer was asked for.
struct SpeechTraceView: View {
    let detail: CallDetail
    @Environment(\.colorScheme) private var colorScheme

    private static let step: CGFloat = 4
    private static let bar: CGFloat = 2
    private static let reach: CGFloat = 30
    private static let names: CGFloat = 18
    private static let times: CGFloat = 20

    var body: some View {
        let length = max(detail.call.duration ?? 0, detail.turns.map(\.end).max() ?? 0, 1)
        Canvas { context, size in
            draw(length: length, in: context, size: size)
        }
        // A new one for light and for dark: it has been seen keeping the colours of the other.
        .id(colorScheme)
        .frame(height: axis + (isRecording ? 0 : Self.reach) + Self.times)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel(length: length))
    }

    /// A recording has no sides to tell apart, so it all stands on the line.
    private var isRecording: Bool { detail.call.recording != nil }
    private var axis: CGFloat { (isRecording ? 0 : Self.names) + Self.reach }

    private func draw(length: Double, in context: GraphicsContext, size: CGSize) {
        let slices = Int(size.width / Self.step)
        let trace = SpeechTrace(turns: detail.turns, length: length, slices: slices)
        context.fill(
            Path(CGRect(x: 0, y: axis - 0.25, width: size.width, height: 0.5)), with: .color(Theme.otherSide))
        for slice in 0..<slices {
            let x = CGFloat(slice) * Self.step
            drawBar(trace.me[slice], at: x, up: true, color: Theme.accent, in: context)
            drawBar(trace.them[slice], at: x, up: isRecording, color: Theme.otherSide, in: context)
        }
        drawTimes(length: length, in: context, size: size)
        drawAnswers(length: length, in: context, size: size)
    }

    /// Each on its own: as one path of many bars, macOS drew some with a corner missing.
    private func drawBar(_ level: Double, at x: CGFloat, up: Bool, color: Color, in context: GraphicsContext) {
        guard level > 0 else {
            return
        }
        let height = max(2, level * (Self.reach - 2))
        let y = up ? axis - 1.5 - height : axis + 1.5
        context.fill(
            Path(
                roundedRect: CGRect(x: x, y: y, width: Self.bar, height: height), cornerRadius: Self.bar / 2),
            with: .color(color))
    }

    /// A time every so often along the bottom, and the call's length at the end.
    private func drawTimes(length: Double, in context: GraphicsContext, size: CGSize) {
        let room = Double(size.width / 84)
        let step = [15.0, 30, 60, 120, 300, 600, 900, 1800].first { length / $0 <= room } ?? 3600
        let y = size.height
        for time in stride(from: 0, to: length, by: step) {
            let x = time / length * size.width
            // Kept clear of the length.
            if x < size.width - 52 {
                context.draw(label(DisplayFormat.clock(time)), at: CGPoint(x: x, y: y), anchor: .bottomLeading)
            }
        }
        context.draw(label(DisplayFormat.clock(length)), at: CGPoint(x: size.width, y: y), anchor: .bottomTrailing)
    }

    private func drawAnswers(length: Double, in context: GraphicsContext, size: CGSize) {
        var end = -CGFloat.infinity
        for answer in detail.answers.sorted(by: { $0.askedAt < $1.askedAt }) {
            let x = min(max(answer.askedAt / length * size.width, 0.5), size.width - 0.5)
            context.fill(
                Path(CGRect(x: x - 0.5, y: Self.names, width: 1, height: Self.reach * 2)),
                with: .color(Theme.text.opacity(0.4)))
            // Named where there is room: over its line, or ending at it by the right edge.
            let name = context.resolve(label(AnswerKind(answer).title))
            let width = name.measure(in: CGSize(width: 200, height: 20)).width
            let left = x + width > size.width ? x - width : x
            if left > end + 8 {
                context.draw(name, at: CGPoint(x: left, y: 0), anchor: .topLeading)
                end = left + width
            }
        }
    }

    private func label(_ text: String) -> Text {
        Text(text)
            .font(.small.monospacedDigit())
            .foregroundStyle(Theme.tertiaryText)
    }

    private func spokenLabel(length: Double) -> String {
        let answers = detail.answers.map { "\(AnswerKind($0).noun) at \(DisplayFormat.clock($0.askedAt))" }
        return (["Who spoke when, over \(DisplayFormat.clock(length))"] + answers).joined(separator: "; ")
    }
}
