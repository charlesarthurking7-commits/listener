import ListenerCore
import SwiftUI

/// The call, at the end of the bar in every section: the kind of call and Start between
/// calls, and the time and Stop during one.
struct CallControl: View {
    let model: MainWindowModel

    var body: some View {
        let call = model.call
        HStack(spacing: 8) {
            switch call.phase {
            case .listening:
                Button {
                    model.section = .calls
                    if let live = model.calls.liveCallID {
                        model.calls.selection = live
                    }
                } label: {
                    RecordingClock(since: call.listeningSince)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                }
                .buttonStyle(RowButtonStyle(radius: 15))
                .help("Show this call")
                Button("Stop", action: call.stop)
                    .buttonStyle(QuietButtonStyle())
                    .help(help("Stop listening and save the call"))
                    .accessibilityLabel("Stop listening")
            case .starting, .stopping:
                ProgressView()
                    .controlSize(.small)
                Text(call.phase == .starting ? "Starting" : "Saving the call")
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.trailing, 10)
            case .idle, .finished:
                if Readiness.blocksStart(call.readiness) {
                    Button("Finish setting up") {
                        model.section = .calls
                        model.calls.showSetup()
                    }
                    .buttonStyle(MainButtonStyle())
                    .help("Shows what Listener still needs before a call")
                } else {
                    CallTypeMenu(model: call) { model.section = .callTypes }
                    Button(action: call.toggleListening) {
                        StartLabel(title: "Start call")
                    }
                    .buttonStyle(MainButtonStyle())
                    .help(help("Start listening"))
                }
            }
        }
        .fixedSize()
    }

    private func help(_ text: String) -> String {
        model.call.activeHotkeys[.toggleListening].map { "\(text) (\($0.displayString))" } ?? text
    }
}

/// Start with the recording light it switches on.
struct StartLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Theme.recording)
                .frame(width: 8, height: 8)
            Text(title)
        }
    }
}

/// The recording light and how long it has been on. It must be obvious at a glance that
/// audio is being captured, so it is the only red on any screen.
struct RecordingClock: View {
    let since: Date?
    var size: CGFloat = 13

    var body: some View {
        HStack(spacing: 5) {
            // Room for the halo at its widest, so it is never clipped.
            ListeningPulse()
                .frame(width: 20, height: 20)
            if let since {
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text(DisplayFormat.clock(context.date.timeIntervalSince(since)))
                }
            }
        }
        .font(.system(size: size, weight: .semibold))
        .monospacedDigit()
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Listening: audio is being captured")
    }
}

/// The kind of call the next one is: it changes how answers go.
struct CallTypeMenu: View {
    let model: CallModel
    /// Leads to the call types, where the main window has them to hand.
    var edit: (() -> Void)?

    var body: some View {
        SelectMenu(title: model.callType, label: "Call type") {
            ForEach(model.callTypes, id: \.self) { name in
                Button {
                    model.selectCallType(name)
                } label: {
                    if name == model.callType {
                        Label(name, systemImage: "checkmark")
                    } else {
                        Text(name)
                    }
                }
            }
            if let edit {
                Divider()
                Button("Edit Call Types…", action: edit)
            }
        }
        .help("The kind of call the next one is: it changes how answers go")
    }
}
