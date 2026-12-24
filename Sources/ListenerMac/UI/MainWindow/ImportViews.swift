import ListenerCore
import SwiftUI

/// The way in for a new recording: a link to paste, or a file to choose.
struct ImportButton: View {
    let imports: ImportsModel
    @State private var isOpen = false

    var body: some View {
        Button {
            isOpen = true
        } label: {
            Label("Import", systemImage: "plus")
        }
        .buttonStyle(QuietButtonStyle())
        .help("Transcribe a video from a link, or a recording on this Mac")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            ImportPopover(imports: imports, isPresented: $isOpen)
        }
        .onChange(of: isOpen) { _, isOpen in
            // As the popover closes, SwiftUI puts the cursor in the search field, which
            // would look in use.
            if !isOpen {
                DispatchQueue.main.async {
                    NSApp.mainWindow?.makeFirstResponder(nil)
                }
            }
        }
    }
}

private struct ImportPopover: View {
    let imports: ImportsModel
    @Binding var isPresented: Bool
    @State private var link = ""
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Transcribe a recording")
                .font(.heading)
            HStack(spacing: 8) {
                TextField("Paste a link to a video", text: $link)
                    .textFieldStyle(.plain)
                    .font(.row)
                    .focused($focused)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .field(focused: focused, radius: 15)
                    .onSubmit(add)
                Button("Transcribe", action: add)
                    .buttonStyle(MainButtonStyle())
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
            if let problem {
                Message(text: problem)
            }
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("It is transcribed on this Mac. Audio from a link is deleted afterwards.")
                    .font(.detail)
                    .lineSpacing(2)
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Choose a file…") {
                    isPresented = false
                    imports.chooseFiles()
                }
                .buttonStyle(QuietButtonStyle(small: true))
                .fixedSize()
            }
        }
        .foregroundStyle(Theme.text)
        .padding(18)
        .frame(width: 420)
    }

    private func add() {
        guard !link.trimmingCharacters(in: .whitespaces).isEmpty else {
            return
        }
        problem = imports.add(link)
        if problem == nil {
            isPresented = false
        }
    }
}

/// A recording on its way to becoming a call: what it is, how far it has got and a button
/// to stop it. One that failed says why until it is dismissed.
struct ImportRow: View {
    let item: ImportQueue.Item
    /// Imports wait while a call runs.
    let isOnHold: Bool
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.title)
                    .font(.row)
                    .lineSpacing(2)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: remove) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(IconButtonStyle(size: 20))
                .help(isFailed ? "Take this off the list" : "Stop the import and delete its audio")
                .accessibilityLabel(isFailed ? "Dismiss" : "Cancel")
            }
            if case .running(let stage) = item.state, let fraction = stage.fraction {
                Meter(fraction: fraction)
            }
            Text(status)
                .font(.detail)
                .monospacedDigit()
                .lineSpacing(2)
                .foregroundStyle(isFailed ? Theme.warning : Theme.tertiaryText)
                .lineLimit(isFailed ? 8 : 1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 9)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.title), \(status)")
    }

    private var isFailed: Bool {
        if case .failed = item.state {
            return true
        }
        return false
    }

    private var status: String {
        switch item.state {
        case .waiting:
            return isOnHold ? "Waiting for the call to end" : "Waiting"
        case .failed(let reason):
            return reason
        case .running(let stage):
            guard let fraction = stage.fraction else {
                return stage.label
            }
            return "\(stage.label) · \(Int((fraction * 100).rounded(.down)))%"
        }
    }
}
