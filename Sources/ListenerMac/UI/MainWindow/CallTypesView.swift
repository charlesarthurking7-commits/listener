import AppKit
import ListenerCore
import SwiftUI

/// The call types on the left, the one picked on the right: how answers should go, and
/// the background Claude reads with every answer.
struct CallTypesView: View {
    let model: CallTypesModel

    var body: some View {
        HStack(spacing: 0) {
            CallTypeList(model: model)
                .frame(width: 240)
            Group {
                if let name = model.selected {
                    CallTypeEditor(model: model, name: name)
                        .id(name)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct CallTypeList: View {
    let model: CallTypesModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.names, id: \.self) { name in
                    CallTypeRow(
                        name: name, files: model.fileCounts[name] ?? 0, isNext: name == model.call.callType,
                        isOn: name == model.selected
                    ) {
                        model.select(name)
                    }
                }
                Text("Each kind of call has its own way of answering, and its own background for Claude to read.")
                    .font(.detail)
                    .lineSpacing(3)
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.rowInset)
                    .padding(.top, 16)
            }
            .padding(.leading, Theme.listInset)
            .padding(.vertical, 12)
            .thinScrollBar()
        }
    }
}

private struct CallTypeRow: View {
    let name: String
    let files: Int
    let isNext: Bool
    let isOn: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(.row)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(isNext ? "\(count) · next call" : count)
                    .font(.detail)
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, Theme.rowInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RowButtonStyle(isOn: isOn))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var count: String {
        files == 0 ? "No files" : files == 1 ? "1 file" : "\(files) files"
    }
}

private struct CallTypeEditor: View {
    let model: CallTypesModel
    let name: String
    @State private var editing: CallTypesModel.Note?
    @State private var isTargeted = false

    var body: some View {
        Page {
            if let message = model.message {
                Message(text: message) { model.message = nil }
                    .padding(.bottom, 20)
            }
            heading
            VStack(alignment: .leading, spacing: 32) {
                Entry(title: "Answers", detail: "How they should go. Wins over the rules in Settings.") {
                    TextArea(
                        text: Binding(
                            get: { model.texts[.instructions] ?? "" },
                            set: { model.setText($0, for: .instructions) }),
                        label: "How answers should go on a \(name)",
                        prompt:
                            "For example: a call with a broker's dealing desk. Keep answers short, and suggest confirming anything about client funds in writing.",
                        minHeight: 150)
                }
                Entry(title: "Background", detail: "Claude reads it with every answer.") {
                    BackgroundList(model: model, edit: { editing = $0 })
                }
            }
            .padding(.top, 28)
        }
        .overlay { DropFrame(isShown: isTargeted) }
        .dropDestination(for: URL.self) { urls, _ in
            model.addFiles(urls)
            return true
        } isTargeted: {
            isTargeted = $0
        }
        .sheet(item: $editing) { note in
            NoteEditor(model: model, note: note, callType: name)
        }
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name)
                .font(.display)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if name == model.call.callType {
                Text("Used for the next call")
                    .foregroundStyle(Theme.tertiaryText)
            } else {
                Button("Use for the next call", action: model.useForNextCall)
                    .buttonStyle(QuietButtonStyle(small: true))
                    .disabled(model.call.isCallRunning)
                    .help("The call type the next call starts with. A running call keeps its own.")
            }
            MoreMenu {
                Button("Rename…") { askForName() }
                Button("Duplicate", action: model.duplicate)
                Button("Show in Finder", action: model.revealInFinder)
                Divider()
                if model.hasStories {
                    Button("Move Stories to Bin", action: model.removeStories)
                } else {
                    Button("Add Stories") {
                        model.addStories()
                        editing = model.hasStories ? .stories : nil
                    }
                }
                Divider()
                Button("Move to Bin…", action: model.delete)
            }
            // The dots end where the page does.
            .padding(.trailing, -7)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
        }
    }

    private func askForName() {
        let alert = NSAlert()
        alert.messageText = "Rename \(name)"
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: name)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            model.rename(to: field.stringValue)
        }
    }
}

/// The brief, the stories and every document, with their share of what Claude can read,
/// then the ways to add more.
private struct BackgroundList: View {
    let model: CallTypesModel
    let edit: (CallTypesModel.Note) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            note(.brief, empty: "Your own notes for this kind of call")
            if model.hasStories {
                Hairline()
                note(.stories, empty: "Your stories for \u{201C}tell me about a time\u{201D} questions")
            }
            ForEach(documents) { file in
                Hairline()
                FileRow(file: file, model: model)
            }
            Hairline()
            HStack(spacing: 8) {
                Text(model.isImportingPage ? "Reading the page…" : "Drop files here, or paste text or a link.")
                    .font(.detail)
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Paste", action: model.paste)
                    .buttonStyle(QuietButtonStyle(small: true))
                    .disabled(model.isImportingPage)
                    .help("Adds the copied text, files or link")
                Button("Add files…", action: model.chooseFiles)
                    .buttonStyle(QuietButtonStyle(small: true))
            }
            .padding(.vertical, 12)
            HStack(spacing: 12) {
                Meter(fraction: budget, tint: budget >= 1 ? Theme.warning : Theme.text)
                Text(
                    "\(DisplayFormat.tokens(model.tokens)) of \(DisplayFormat.tokens(CallTypeLibrary.documentBudgetTokens)) tokens"
                )
                .font(.clock)
                .foregroundStyle(Theme.tertiaryText)
                .fixedSize()
            }
            .padding(.top, 6)
            .help(CallTypeLibrary.budgetNote)
        }
    }

    private var budget: Double { Double(model.tokens) / Double(CallTypeLibrary.documentBudgetTokens) }

    /// Every background file but the brief and the stories, which have rows of their own.
    private var documents: [LoadedCallType.File] {
        model.files.filter {
            ![CallTypeLibrary.briefFile, CallTypeLibrary.storiesFile].contains($0.url.lastPathComponent)
        }
    }

    private func note(_ note: CallTypesModel.Note, empty: String) -> some View {
        // A file that is still only Listener's note to the user has nothing to count.
        let file = model.files.first { $0.url.lastPathComponent == note.file && $0.problem != "Empty" }
        let isEmpty = (model.texts[note] ?? "").isEmpty
        return HStack(spacing: 8) {
            Text(note.title)
                .font(.rowStrong)
            Text(file == nil ? empty : "")
                .font(.detail)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let file {
                Tokens(file: file)
            }
            Button(isEmpty ? "Write" : "Edit") { edit(note) }
                .buttonStyle(QuietButtonStyle(small: true))
        }
        .frame(minHeight: 42)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { edit(note) }
    }
}

private struct Tokens: View {
    let file: LoadedCallType.File

    var body: some View {
        Text(file.problem ?? DisplayFormat.tokens(file.tokens))
            .font(.clock)
            .foregroundStyle(file.problem == nil ? Theme.tertiaryText : Theme.warning)
            .fixedSize()
    }
}

private struct FileRow: View {
    let file: LoadedCallType.File
    let model: CallTypesModel

    var body: some View {
        HStack(spacing: 8) {
            Text(file.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Tokens(file: file)
            Button {
                model.remove(file)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle(size: 24))
            .help("Move to the Bin")
            .accessibilityLabel("Remove \(file.name)")
        }
        .frame(minHeight: 42)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.open(file) }
        .contextMenu {
            Button("Open") { model.open(file) }
            Button("Show in Finder") { model.reveal(file) }
            Divider()
            Button("Move to Bin") { model.remove(file) }
        }
        .help(help)
    }

    private var help: String {
        switch file.problem {
        case "Cut to fit", "Left out": CallTypeLibrary.budgetNote
        case "No text found": "No text in this file. A scanned PDF has none; export it as text instead."
        default: file.url.lastPathComponent
        }
    }
}

/// The brief or the stories in a sheet: a big editor and what the file is for.
private struct NoteEditor: View {
    let model: CallTypesModel
    let note: CallTypesModel.Note
    let callType: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(note.title) for \(callType)")
                    .font(.heading)
                Text(hint)
                    .lineSpacing(3)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextArea(
                text: Binding(get: { model.texts[note] ?? "" }, set: { model.setText($0, for: note) }),
                label: note.title, minHeight: 360)
            HStack {
                Text("Saved as you type")
                    .font(.detail)
                    .foregroundStyle(Theme.tertiaryText)
                Spacer()
                Button("Done") {
                    model.saveNow()
                    dismiss()
                }
                .buttonStyle(MainButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .foregroundStyle(Theme.text)
        .font(.row)
        .padding(24)
        .frame(width: 620)
        .background(Theme.sheet)
    }

    private var hint: String {
        switch note {
        case .brief:
            "Who the call is with, what it is for, and anything Listener should know. Claude reads it with every answer."
        case .stories:
            "One block per story: a heading with a short name, a \u{201C}Good for:\u{201D} line with the kinds of question it answers, then Situation, Task, Action and Result. Only real numbers belong here."
        case .instructions:
            "How answers should go on this kind of call."
        }
    }
}
