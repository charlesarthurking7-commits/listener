import ListenerCore
import SwiftUI

/// Saved calls down the left, newest first and grouped by day, and the one picked beside
/// them. The Recordings section is the same page over imported recordings, which also
/// come in by dropping a file anywhere on it.
struct CallsView: View {
    let model: CallsModel
    @State private var isTargeted = false

    var body: some View {
        switch model.kind {
        case .calls:
            page
        case .recordings:
            page
                .overlay { DropFrame(isShown: isTargeted) }
                .dropDestination(for: URL.self) { urls, _ in
                    model.imports.add(urls)
                    return true
                } isTargeted: {
                    isTargeted = $0
                }
        }
    }

    private var page: some View {
        HStack(spacing: 0) {
            if !model.isEmpty {
                CallList(model: model)
                    .frame(width: Theme.listWidth)
            }
            Group {
                if let live = model.liveCallID, model.selection == live {
                    LiveCallView(model: model)
                } else if let detail = model.detail {
                    CallDetailView(model: model, detail: detail)
                        .id(detail.call.id)
                } else if model.selection == nil {
                    NoCallView(model: model)
                } else {
                    // The call picked is being read.
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Shown around a page while something that can be dropped on it is over it.
struct DropFrame: View {
    let isShown: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .padding(12)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(false)
    }
}

/// Which kind of call the list shows, beside the section's name.
struct CallTypeFilter: View {
    @Bindable var model: CallsModel

    var body: some View {
        if model.callTypes.count > 1 {
            SelectMenu(title: model.typeFilter ?? "All types", label: "Show") {
                Picker("Show", selection: $model.typeFilter) {
                    Text("All types").tag(String?.none)
                    ForEach(model.callTypes, id: \.self) { Text($0).tag(Optional($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .fixedSize()
        }
    }
}

struct CallSearch: View {
    @Bindable var model: CallsModel

    var body: some View {
        SearchField(prompt: "Search what was said", text: $model.query)
            .frame(minWidth: 130, idealWidth: 220, maxWidth: 220)
            .disabled(model.isEmpty)
    }
}

private struct CallList: View {
    let model: CallsModel

    var body: some View {
        let imports = model.kind == .recordings ? model.imports.rows : []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !imports.isEmpty {
                    GroupHeading(title: "Importing", detail: imports.count == 1 ? nil : "one at a time")
                    ForEach(imports) { item in
                        ImportRow(item: item, isOnHold: model.imports.isOnHold) {
                            model.imports.remove(item.id)
                        }
                    }
                }
                ForEach(model.groups) { group in
                    GroupHeading(title: group.title, detail: CallText.days(group.rows.map(\.call.startedAt)))
                    ForEach(group.rows) { row in
                        CallRow(row: row, isOn: model.selection == row.id) {
                            model.selection = row.id
                        }
                    }
                }
                if model.groups.isEmpty, !model.query.isEmpty {
                    NoMatches(model: model)
                } else {
                    Text(retention)
                        .font(.small)
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.horizontal, Theme.rowInset)
                        .padding(.top, 20)
                        .help("Set in Settings, under Storage and privacy. Older ones are deleted at launch.")
                }
            }
            .padding(.leading, Theme.listInset)
            .padding(.bottom, 24)
            .thinScrollBar()
        }
    }

    private var retention: String {
        let days = model.call.settings.storage.retentionDays
        let what = model.kind == .recordings ? "Recordings" : "Calls"
        return days <= 0 ? "\(what) are kept forever" : "\(what) are kept for \(days) days"
    }
}

private struct NoMatches: View {
    let model: CallsModel

    var body: some View {
        if model.isSearching {
            ProgressView()
                .controlSize(.small)
                .padding(Theme.rowInset)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text("Nothing matches \u{201C}\(model.query)\u{201D}")
                    .font(.rowStrong)
                Text("Search finds words in titles, summaries and transcripts.")
                    .font(.detail)
                    .lineSpacing(3)
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, Theme.rowInset)
            .padding(.top, 14)
        }
    }
}

private struct GroupHeading: View {
    let title: String
    let detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title)
                .font(.detailStrong)
                .foregroundStyle(Theme.secondaryText)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.detail)
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .padding(.horizontal, Theme.rowInset)
        .padding(.top, 16)
        .padding(.bottom, 6)
    }
}

/// A call in the list: when it was in the margin, its title, then its length and type,
/// with how much it left the user to do.
private struct CallRow: View {
    let row: CallsModel.Row
    let isOn: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(CallText.margin(row.call.startedAt))
                    .font(.clock)
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(width: 42, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title ?? row.call.callType ?? "Call")
                        .font(.row)
                        .lineSpacing(2)
                        .foregroundStyle(title == nil ? Theme.secondaryText : Theme.text)
                        .lineLimit(2)
                    if let snippet = row.snippet {
                        Text(SnippetText.attributed(snippet))
                            .font(.detail)
                            .lineSpacing(2)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(2)
                    }
                    Text(meta)
                        .font(.detail)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if row.isLive {
                    Circle()
                        .fill(Theme.recording)
                        .frame(width: 7, height: 7)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                } else if row.call.myOpenActionItems > 0 {
                    Text("\(row.call.myOpenActionItems)")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.accentText)
                        .help("To do from this call")
                }
            }
            .padding(.horizontal, Theme.rowInset)
            .padding(.vertical, 9)
        }
        .buttonStyle(RowButtonStyle(isOn: isOn))
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var title: String? {
        if row.isLive {
            return "This call"
        }
        return row.call.title.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Its length, then what kind of call it was or where a recording came from. A call
    /// with no title already shows its type above.
    private var meta: String {
        let length = row.call.duration.map(CallText.minutes)
        let kind = row.call.recording.map { $0.site ?? "File" } ?? row.call.callType
        let note = row.call.writingSummary ? "writing the summary" : title == nil ? "no summary" : kind
        return [row.isLive ? "Now" : length, note].compactMap { $0 }.joined(separator: " · ")
    }

    private var spokenLabel: String {
        var parts = [
            row.isLive ? "This call, live" : CallText.title(row.call),
            row.call.recording.map { $0.site ?? "File" } ?? row.call.callType ?? "Call",
            CallText.when(row.call.startedAt),
        ]
        if let duration = row.call.duration {
            parts.append(DisplayFormat.clock(duration))
        }
        if row.call.myOpenActionItems > 0 {
            parts.append("\(row.call.myOpenActionItems) to do")
        }
        if let snippet = row.snippet {
            parts.append("\(snippet.speaker.spokenName): \(snippet.text)")
        }
        return parts.joined(separator: ", ")
    }
}

private struct NoCallView: View {
    let model: CallsModel

    var body: some View {
        Page {
            if model.kind == .calls, Readiness.needsAttention(model.call.readiness) {
                SetupChecklist(model: model.call)
            } else {
                placeholder
            }
        }
    }

    @ViewBuilder private var placeholder: some View {
        switch (model.kind, model.isEmpty) {
        case (.calls, true):
            Placeholder(
                title: "Your calls will be here",
                detail:
                    "After each call you get what was said, the answers Listener suggested, and a summary with action items and a follow-up email."
            )
        case (.calls, false):
            Placeholder(title: "Pick a call", detail: "Its summary, transcript and answers show here.")
        case (.recordings, true):
            Placeholder(
                title: "Transcribe a video or a recording",
                detail:
                    "Paste a link, or drop an audio or video file here. It is transcribed on this Mac, and Claude writes what it covers. Audio from a link is deleted once it is transcribed."
            ) {
                ImportButton(imports: model.imports)
            }
        case (.recordings, false):
            Placeholder(title: "Pick a recording", detail: "Its summary and transcript show here.")
        }
    }
}
