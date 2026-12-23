import ListenerCore
import SwiftUI

/// The call being listened to: the answers to ask for, the latest one and the transcript,
/// so the main window works as well as the floating one.
struct LiveCallView: View {
    let model: CallsModel

    var body: some View {
        let call = model.call
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("This call")
                    .font(.display)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Show the floating window") {
                    model.showFloatingWindow?()
                }
                .buttonStyle(LinkButtonStyle())
            }
            Text(call.activeCall?.callType ?? call.callType)
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 6)
            AnswerButtons(call: call)
                .padding(.top, 18)
                .padding(.bottom, 20)
            Hairline()
            GeometryReader { proxy in
                VStack(alignment: .leading, spacing: 0) {
                    if let id = call.answerID {
                        AnswerCardView(model: call, maxTextHeight: max(proxy.size.height * 0.5, 160))
                            .id(id)
                            .padding(.vertical, 14)
                        Hairline()
                    }
                    if call.hasTranscript {
                        TranscriptView(model: call)
                    } else {
                        Text("The transcript appears here as people speak.")
                            .font(.prose)
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.top, 20)
                    }
                }
            }
        }
        .padding(.horizontal, Theme.pageInset)
        .padding(.top, 12)
        .frame(maxWidth: Theme.pageWidth + 2 * Theme.pageInset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The six answers, each with its hotkey in the tooltip.
private struct AnswerButtons: View {
    let call: CallModel

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AnswerKind.allCases, id: \.self) { kind in
                let name = kind.hotkeyAction.title
                Button(kind.title) { call.ask(kind) }
                    .buttonStyle(QuietButtonStyle(small: true))
                    .help(call.activeHotkeys[kind.hotkeyAction].map { "\(name): \($0.displayString)" } ?? name)
                    .accessibilityLabel(name)
            }
        }
        .fixedSize()
        .disabled(!call.canAsk)
    }
}
