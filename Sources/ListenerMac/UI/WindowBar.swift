import ListenerCore
import SwiftUI

/// The top of the floating window. During a call its first line says that audio is being
/// captured and its second asks for answers; between calls it is one line.
struct WindowBar: View {
    let model: CallModel
    let hide: @MainActor () -> Void
    let showMain: @MainActor (URL?) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if model.isInCall {
                    CallStatus(model: model)
                    Spacer(minLength: 8)
                    Button(action: model.toggleTranscriptInCall) {
                        Image(systemName: "text.alignleft")
                    }
                    .buttonStyle(IconButtonStyle(isOn: model.showsTranscriptInCall))
                    .help(model.showsTranscriptInCall ? "Hide the transcript" : "Show the transcript")
                    .accessibilityLabel(model.showsTranscriptInCall ? "Hide the transcript" : "Show the transcript")
                } else if model.phase == .finished, let outcome = model.outcome {
                    SavedStatus(outcome: outcome)
                    Spacer(minLength: 8)
                    if let directory = outcome.directory {
                        Button("Open call") {
                            showMain(URL(fileURLWithPath: directory))
                            hide()
                        }
                        .buttonStyle(MainButtonStyle(small: true))
                        .help(
                            outcome.summaryFile == nil
                                ? "Its transcript and answers in Listener, and the summary once it is written"
                                : "Its summary, transcript and answers in Listener")
                    }
                } else {
                    NextCall(model: model, showMain: showMain)
                }
                // In a call it is only put away: the call goes on.
                Button(action: hide) {
                    Image(systemName: model.isInCall ? "minus" : "xmark")
                }
                .buttonStyle(IconButtonStyle())
                .help("Hide the window. Show it again from the menu bar.")
                .accessibilityLabel("Hide window")
                if model.isInCall {
                    StopButton(model: model)
                }
            }
            .padding(.leading, model.isInCall ? 13 : Theme.windowInset)
            .padding(.trailing, 10)
            .frame(height: 48)
            if model.isInCall {
                // Its words line up with the answer's.
                AnswerSwitcher(model: model)
                    .padding(.horizontal, Theme.windowInset - 6)
                    .padding(.bottom, 9)
            }
        }
        .background(WindowDragArea())
    }
}

/// The recording light, how long it has been on, and who is being heard.
private struct CallStatus: View {
    let model: CallModel

    var body: some View {
        if model.phase == .listening {
            RecordingClock(since: model.listeningSince, size: 14)
            HearingBars(hearing: model.hearing ?? [])
                .frame(width: 26, height: 20)
                .padding(.leading, 4)
                .help("You above the line, them below it")
                .accessibilityElement()
                .accessibilityLabel(heard)
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(width: 20, height: 20)
            Text(model.phase == .stopping ? "Saving the call" : "Starting")
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var heard: String {
        let names = Speaker.allCases.filter { model.hearing?.contains($0) == true }.map(\.spokenName)
        return names.isEmpty ? "Nobody is speaking" : "Hearing \(names.joined(separator: " and "))"
    }
}

/// The answers from what was said, then the ones from the screen, with the one being read
/// picked out.
private struct AnswerSwitcher: View {
    let model: CallModel

    var body: some View {
        let shown = model.answer.map(AnswerKind.init)
        HStack(spacing: 0) {
            ForEach(AnswerKind.allCases, id: \.self) { kind in
                let name = kind.hotkeyAction.title
                Button {
                    model.ask(kind)
                } label: {
                    Text(kind.title)
                        .font(.detailStrong)
                        .foregroundStyle(kind == shown ? Theme.text : Theme.secondaryText)
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .frame(height: 26)
                }
                .buttonStyle(RowButtonStyle(isOn: kind == shown, radius: 13))
                .disabled(!model.canAsk)
                .help(model.activeHotkeys[kind.hotkeyAction].map { "\(name): \($0.displayString)" } ?? name)
                .accessibilityLabel(name)
                .accessibilityAddTraits(kind == shown ? .isSelected : [])
                if kind == .recap {
                    Spacer(minLength: 0)
                    Theme.line
                        .frame(width: 1, height: 14)
                }
                if kind != AnswerKind.allCases.last {
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SavedStatus: View {
    let outcome: CallOutcome

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Call saved")
                    .font(.rowStrong)
                if let duration = outcome.duration {
                    Text(DisplayFormat.clock(duration))
                        .font(.clock)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            if outcome.writingSummary {
                Text("Writing the summary")
                    .font(.detail)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Between calls: the kind of call the next one is and Start, or what is missing first.
private struct NextCall: View {
    let model: CallModel
    let showMain: @MainActor (URL?) -> Void

    var body: some View {
        if Readiness.blocksStart(model.readiness) {
            Text("Not ready yet")
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 8)
            Button("Finish setting up") { model.showMain?(nil) }
                .buttonStyle(MainButtonStyle(small: true))
                .help("Listener's window lists what is missing")
        } else {
            CallTypeMenu(model: model)
                // Its words line up with the rest of the window's.
                .padding(.leading, -10)
            Spacer(minLength: 8)
            Button(action: model.start) {
                StartLabel(title: "Start")
            }
            .buttonStyle(MainButtonStyle())
            .disabled(!(model.phase == .idle || model.phase == .finished))
            .help(
                model.activeHotkeys[.toggleListening].map { "Start listening (\($0.displayString))" }
                    ?? "Start listening"
            )
            .accessibilityLabel("Start listening")
            .accessibilityHint(model.activeHotkeys[.toggleListening].map { "Shortcut: \($0.spokenName)" } ?? "")
            Button {
                showMain(nil)
            } label: {
                Image(systemName: "macwindow")
            }
            .buttonStyle(IconButtonStyle())
            .padding(.leading, 4)
            .help("Open Listener: your calls, call types, dictionary and settings")
            .accessibilityLabel("Open Listener")
        }
    }
}

private struct StopButton: View {
    let model: CallModel

    var body: some View {
        Button(action: model.stop) {
            RoundedRectangle(cornerRadius: 2)
                .fill(.white)
                .frame(width: 9, height: 9)
                .frame(width: 28, height: 28)
                .background(Theme.recording, in: Circle())
        }
        .buttonStyle(RowButtonStyle(radius: 14))
        .padding(.leading, 4)
        .disabled(model.phase != .listening)
        .help(
            model.activeHotkeys[.toggleListening].map { "Stop listening and save the call (\($0.displayString))" }
                ?? "Stop listening and save the call"
        )
        .accessibilityLabel("Stop listening")
        .accessibilityHint(model.activeHotkeys[.toggleListening].map { "Shortcut: \($0.spokenName)" } ?? "")
    }
}
