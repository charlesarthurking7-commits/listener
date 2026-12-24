import ListenerCore
import SwiftUI

/// One call's page: its title, who spoke when and its figures, then the summary Claude
/// wrote, the transcript with the suggested answers where they were asked for, or the
/// answers on their own.
struct CallDetailView: View {
    @Bindable var model: CallsModel
    let detail: CallDetail

    var body: some View {
        Page {
            if let message = model.message {
                Message(text: message) { model.message = nil }
                    .padding(.bottom, 20)
            }
            CallHeading(model: model, detail: detail)
            if !detail.turns.isEmpty {
                SpeechTraceView(detail: detail)
                    .padding(.top, 24)
            }
            Figures(detail: detail)
                .padding(.top, 24)
            Tabs(tabs: tabs, selection: $model.tab, label: "Show")
                .overlay(alignment: .trailingFirstTextBaseline) { copyButton }
                .padding(.top, 28)
                .padding(.bottom, 24)
            switch tab {
            case .summary: SummaryPage(model: model, detail: detail)
            case .transcript: TranscriptPage(detail: detail, query: model.query)
            case .answers: AnswersPage(model: model, detail: detail)
            }
        }
    }

    /// Nobody asked for answers on a recording, so it has no tab for them.
    private var tabs: [Tabs<CallsModel.Tab>.Tab] {
        let tabs: [Tabs<CallsModel.Tab>.Tab] = [
            .init(value: .summary, title: "Summary"), .init(value: .transcript, title: "Transcript"),
        ]
        guard detail.call.recording == nil else {
            return tabs
        }
        return tabs + [.init(value: .answers, title: "Answers", count: detail.answers.count)]
    }

    /// The tab on screen: a recording opened from a call's Answers shows its summary.
    private var tab: CallsModel.Tab {
        detail.call.recording != nil && model.tab == .answers ? .summary : model.tab
    }

    @ViewBuilder private var copyButton: some View {
        if tab == .summary, detail.summary?.email != nil {
            CopyButton(title: "Copy email", copy: model.copyEmail)
        } else if tab == .transcript, !detail.turns.isEmpty {
            CopyButton(title: "Copy transcript", copy: model.copyTranscript)
        }
    }
}

private struct CallHeading: View {
    let model: CallsModel
    let detail: CallDetail

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(CallText.title(detail.call))
                    .font(.display)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(meta)
                    .foregroundStyle(Theme.secondaryText)
                if let recording = detail.call.recording {
                    RecordingSource(source: recording.source)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MoreMenu {
                Button("Show in Finder", action: model.revealInFinder)
                if detail.summaryMarkdown != nil {
                    Button("Open summary.md", action: model.openSummaryFile)
                }
                if model.canWriteSummary {
                    Button(
                        detail.summary == nil ? "Write the Summary" : "Write the Summary Again",
                        action: model.writeSummary
                    )
                    .disabled(model.isWritingSummary || detail.turns.isEmpty)
                }
                Button(
                    model.kind == .recordings ? "Open Recordings Folder" : "Open Sessions Folder",
                    action: model.openFolder)
                Divider()
                Button("Move to Bin…", action: model.delete)
            }
            // The dots end where the page does.
            .padding(.trailing, -7)
        }
    }

    private var meta: String {
        [CallText.when(detail.call.startedAt), detail.call.callType].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Where a recording came from: its link, which opens in the browser, or its file's name.
private struct RecordingSource: View {
    let source: String

    var body: some View {
        Group {
            if let saved = URL(string: source), saved.scheme?.hasPrefix("http") == true {
                // Recordings saved before links were tidied still hold the site's tracking codes.
                let link = ImportSource.withoutTrackingCodes(saved)
                Link(destination: link) {
                    Text(link.absoluteString)
                        .underline(color: Theme.tertiaryText)
                }
                .help("Open the link")
            } else {
                Text(source)
            }
        }
        .font(.detail)
        .foregroundStyle(Theme.secondaryText)
        .lineLimit(1)
        .truncationMode(.middle)
    }
}

/// The call's length, how much of the talking each side did, the answers asked for and the
/// cost. The two sides are in the trace's colours, so they are its key as well.
private struct Figures: View {
    let detail: CallDetail

    var body: some View {
        let call = detail.call
        let me = detail.talkTime[.me] ?? 0
        let them = detail.talkTime[.them] ?? 0
        ReadoutRow {
            if let duration = call.duration {
                Readout(label: "Length", value: DisplayFormat.clock(duration))
                    .help(call.turnCount == 1 ? "1 turn" : "\(call.turnCount) turns")
            }
            if call.recording == nil {
                if me + them > 0 {
                    let share = Int((me / (me + them) * 100).rounded())
                    Readout(label: "You spoke", value: "\(share)%", tint: Theme.accentText)
                        .help(DisplayFormat.clock(me))
                    Readout(label: "They spoke", value: "\(100 - share)%")
                        .help(DisplayFormat.clock(them))
                }
                Readout(label: "Answers", value: "\(detail.answers.count)")
            }
            if let cost = call.cost {
                Readout(label: "Cost", value: DisplayFormat.cost(cost.total))
                    .help(
                        "Speech to text \(DisplayFormat.cost(cost.speechCost)), Claude \(DisplayFormat.cost(cost.modelCost))"
                    )
            }
        }
    }
}
