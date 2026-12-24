import ListenerCore
import SwiftUI

/// Under the answer, so that nothing here ever moves it: the pages kept for the next
/// plan, then notes about the app and the call.
struct WindowNotes: View {
    /// What the notes have to be parted from by a line.
    enum Place {
        case underBar, underAnswer, overTranscript
    }

    let model: CallModel
    let place: Place
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let appNotices = model.appNotices.items
        let callNotices = model.callNotices
        let hasPages = model.keptPages > 0
        VStack(spacing: 0) {
            if hasPages {
                note(isFirst: true) { KeptPages(model: model) }
            }
            ForEach(appNotices) { notice in
                note(isFirst: !hasPages && notice.id == appNotices.first?.id) {
                    NoticeRow(notice: notice, perform: model.perform) { model.dismissAppNotice(notice) }
                }
            }
            ForEach(callNotices) { notice in
                note(isFirst: !hasPages && appNotices.isEmpty && notice.id == callNotices.first?.id) {
                    NoticeRow(notice: notice, perform: model.perform) { model.dismissNotice(notice) }
                }
            }
        }
        .animation(
            reduceMotion ? nil : Theme.settle, value: [hasPages ? 1 : 0] + appNotices.map(\.id) + callNotices.map(\.id))
    }

    private func note(isFirst: Bool, @ViewBuilder content: () -> some View) -> some View {
        content()
            .padding(.leading, Theme.windowInset)
            .padding(.trailing, 12)
            .padding(.vertical, 11)
            .overlay(alignment: place == .overTranscript ? .bottom : .top) {
                // The bar has a line of its own.
                if !isFirst || place != .underBar {
                    Hairline()
                }
            }
            .transition(.opacity)
    }
}

/// The pages kept for the next plan, counted as each one is added. It goes when the plan
/// takes them.
private struct KeptPages: View {
    let model: CallModel

    var body: some View {
        let count = model.keptPages
        HStack(spacing: 9) {
            Image(systemName: AnswerKind.keptPagesSymbol)
                .font(.detail)
                .foregroundStyle(Theme.secondaryText)
                .accessibilityHidden(true)
            Text(count == 1 ? "1 page kept for the plan" : "\(count) pages kept for the plan")
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: model.forgetKeptPages) {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle(size: 20))
            .help("Forget the kept pages")
            .accessibilityLabel("Forget the kept pages")
        }
        .accessibilityElement(children: .contain)
    }
}

/// Something to know about the app or the call, with a way to put it right if there is one.
struct NoticeRow: View {
    let notice: Notice
    let perform: @MainActor (NoticeAction) -> Void
    let dismiss: @MainActor () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: notice.kind == .info ? "info.circle" : "exclamationmark.triangle.fill")
                .font(.detail)
                .foregroundStyle(notice.kind == .info ? Theme.secondaryText : Theme.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(notice.message)
                    .font(.detail)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = notice.action {
                    Button(action.title) { perform(action) }
                        .buttonStyle(LinkButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle(size: 20))
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(kindName): \(notice.message)")
    }

    private var kindName: String {
        switch notice.kind {
        case .info: "Note"
        case .warning: "Warning"
        case .error: "Error"
        }
    }
}
