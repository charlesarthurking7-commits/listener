import ListenerCore
import SwiftUI

/// What Claude knows about the user, which models answer, and what goes with a question.
struct AnswersSettingsPage: View {
    let model: SettingsModel

    var body: some View {
        let answers = model.settings.answers
        Entry(title: "About you", detail: "Sent with every answer and summary.") {
            TextArea(
                text: Binding(get: { model.context }, set: { model.setContext($0) }),
                label: "About you and your calls",
                prompt:
                    "For example: I'm an operations engineer at a trading platform. My calls are with brokers about fills, outages and connectivity. Keep answers short enough to say out loud.",
                minHeight: 130)
            Text(
                "Who you are, what your calls are about and how you like answers. Each call type can add its own instructions."
            )
            .font(.detail)
            .lineSpacing(2)
            .foregroundStyle(Theme.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
        }
        OptionGroup(title: "Models") {
            ModelRow(
                model: model, title: "Quick", detail: "A line to say, fast.",
                settings: answers.quick, path: "answers.quick")
            ModelRow(
                model: model, title: "Deep", detail: "A fuller answer with detail.",
                settings: answers.deep, path: "answers.deep")
            ModelRow(
                model: model, title: "Plan and solution", detail: "The task on your screen.",
                settings: answers.deepScreen, path: "answers.deepScreen")
            ModelRow(
                model: model, title: "Recap", detail: "Where the call has got to.",
                settings: answers.recap, path: "answers.recap")
        }
        OptionGroup(title: "During a call") {
            OptionMenu(
                title: "Conversation sent with each answer",
                detail: "More remembers further back, and costs a little more per answer.",
                value: "\(DisplayFormat.tokens(answers.transcriptBudgetTokens)) tokens"
            ) {
                ForEach([4_000, 8_000, 16_000, 32_000], id: \.self) { tokens in
                    Button("\(DisplayFormat.tokens(tokens)) tokens, about \(tokens / 400) minutes") {
                        model.store.set(tokens, at: "answers.transcriptBudgetTokens")
                    }
                }
            }
            OptionSwitch(
                title: "Start answers early",
                detail:
                    "Drafts a quick answer each time they stop talking, so it shows the moment you press the key. A fraction of a cent a turn.",
                isOn: answers.draftAhead
            ) { model.store.set($0, at: "answers.draftAhead") }
            ScreenAnswersRow(model: model)
        }
        OptionGroup(title: "After a call") {
            OptionSwitch(
                title: "Write a summary",
                detail: "Decisions, action items, open questions and a follow-up email.",
                isOn: model.settings.summary.enabled
            ) { model.store.set($0, at: "summary.enabled") }
            if model.settings.summary.enabled {
                ModelRow(
                    model: model, title: "Summary", detail: nil,
                    settings: model.settings.summary.model, path: "summary.model")
            }
        }
    }
}

/// Whether screen answers can see the screen, with the way to allow it.
private struct ScreenAnswersRow: View {
    let model: SettingsModel
    @State private var isAllowed = false

    var body: some View {
        OptionRow(title: "Answers from your screen", detail: detail) {
            if isAllowed {
                Text("Allowed")
                    .foregroundStyle(Theme.secondaryText)
            } else {
                Button("Allow…", action: model.allowScreenAnswers)
                    .buttonStyle(QuietButtonStyle(small: true))
            }
        }
        .onAppear { isAllowed = model.canSeeScreen }
    }

    private var detail: String {
        let what = "Plan, Solution and Screen each send one picture of your screen, taken as you press."
        return isAllowed
            ? what
            : what + " Turn on Listener under Screen & System Audio Recording, then quit and reopen Listener."
    }
}

/// One kind of answer's model, effort and thinking, in columns that line up down the page.
private struct ModelRow: View {
    let model: SettingsModel
    let title: String
    let detail: String?
    let settings: ModelSettings
    let path: String

    var body: some View {
        OptionRow(title: title, detail: detail) {
            HStack(spacing: 0) {
                SelectMenu(title: DisplayFormat.modelName(settings.model), label: "\(title) model") {
                    ForEach(models, id: \.self) { id in
                        Button(DisplayFormat.modelName(id)) { update { $0.model = id } }
                    }
                }
                .frame(width: 112, alignment: .leading)
                SelectMenu(title: settings.effort.capitalized, label: "\(title) effort") {
                    ForEach(efforts, id: \.self) { effort in
                        Button(effort.capitalized) { update { $0.effort = effort } }
                    }
                }
                .frame(width: 86, alignment: .leading)
                SelectMenu(title: settings.thinking == .off ? "No thinking" : "Thinks", label: "\(title) thinking") {
                    Button("No thinking") { update { $0.thinking = .off } }
                    Button("Thinks when it helps") { update { $0.thinking = .adaptive } }
                }
                .frame(width: 104, alignment: .leading)
            }
            .fixedSize()
        }
    }

    private var models: [String] {
        let known = model.models
        return known.contains(settings.model) ? known : known + [settings.model]
    }

    private var efforts: [String] {
        let known = ["low", "medium", "high"]
        return known.contains(settings.effort) ? known : known + [settings.effort]
    }

    private func update(_ change: (inout ModelSettings) -> Void) {
        var changed = settings
        change(&changed)
        model.setModel(changed, at: path)
    }
}
