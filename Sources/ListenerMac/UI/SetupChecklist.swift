import ListenerCore
import SwiftUI

/// What has to be in place before a call, each item with a one-click fix: on the Calls
/// page of the main window until nothing blocks a call and nothing is limited.
struct SetupChecklist: View {
    let model: CallModel

    var body: some View {
        let progress = Readiness.progress(model.readiness)
        VStack(alignment: .leading, spacing: 0) {
            Text("Set up Listener")
                .font(.display)
                .accessibilityAddTraits(.isHeader)
            Text("A few things before your first call. Nothing is recorded until you press Start.")
                .font(.prose)
                .lineSpacing(5)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            HStack(spacing: 14) {
                Meter(fraction: Double(progress.done) / Double(max(progress.total, 1)))
                Text("\(progress.done) of \(progress.total) ready")
                    .font(.clock)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize()
            }
            .padding(.top, 24)
            .padding(.bottom, 8)
            .accessibilityElement(children: .combine)
            ForEach(model.readiness) { item in
                ChecklistRow(item: item, perform: model.perform)
                Hairline()
            }
            HStack(spacing: 6) {
                Text("Changed something?")
                    .font(.detail)
                    .foregroundStyle(Theme.tertiaryText)
                Button("Check again", action: model.refreshReadiness)
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityHint("Checks permissions, settings and the API key again")
            }
            .padding(.top, 16)
        }
        .frame(maxWidth: 600, alignment: .leading)
    }
}

private struct ChecklistRow: View {
    let item: ReadinessItem
    let perform: @MainActor (ReadinessFix) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                ReadinessIcon(status: item.status)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.rowStrong)
                        .foregroundStyle(item.status == .ready ? Theme.secondaryText : Theme.text)
                    Text(item.detail)
                        .font(.detail)
                        .lineSpacing(3)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let fix = item.fix, let title = fix.title {
                    fixButton(title, fix)
                }
            }
            if case .runInTerminal(let command)? = item.fix {
                TerminalCommand(command: command) { perform(.runInTerminal(command)) }
                    .padding(.leading, 28)
            }
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.title): \(ReadinessIcon.statusName(item.status))")
    }

    @ViewBuilder private func fixButton(_ title: String, _ fix: ReadinessFix) -> some View {
        let button = Button(title) { perform(fix) }
        switch item.status {
        case .blocking: button.buttonStyle(MainButtonStyle(small: true))
        case .limited: button.buttonStyle(QuietButtonStyle(small: true))
        case .ready, .willAsk, .preparing: button.buttonStyle(LinkButtonStyle())
        }
    }
}

extension ReadinessFix {
    /// Nil for a command, which is shown in full with a button of its own.
    fileprivate var title: String? {
        switch self {
        case .openPrivacySettings: "Open System Settings"
        case .editSettings: "Open settings.json"
        case .runInTerminal: nil
        }
    }
}

/// A command shown in full, so it is clear what will be pasted into Terminal.
private struct TerminalCommand: View {
    let command: String
    let copy: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(command)
                .font(.code)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(title: "Copy", copy: copy)
                .accessibilityHint("Copies \(command)")
        }
        .padding(.leading, 12)
        .padding(.trailing, 5)
        .frame(height: 36)
        .field(radius: 10)
    }
}

private struct ReadinessIcon: View {
    let status: ReadinessItem.Status

    var body: some View {
        Group {
            switch status {
            case .ready:
                Image(systemName: "checkmark")
                    .foregroundStyle(Theme.secondaryText)
            case .willAsk:
                Image(systemName: "circle.dashed")
                    .foregroundStyle(Theme.tertiaryText)
            case .preparing:
                ProgressView()
                    .controlSize(.mini)
            case .limited:
                Image(systemName: "circle.lefthalf.filled")
                    .foregroundStyle(Theme.warning)
            case .blocking:
                Image(systemName: "circle")
                    .foregroundStyle(Theme.warning)
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .accessibilityHidden(true)
    }

    static func statusName(_ status: ReadinessItem.Status) -> String {
        switch status {
        case .ready: "ready"
        case .willAsk: "macOS will ask when you press Start"
        case .preparing: "getting ready"
        case .limited: "works with limits"
        case .blocking: "needs fixing before a call"
        }
    }
}
