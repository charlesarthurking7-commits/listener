import ArgumentParser
import Foundation
import ListenerCore

struct DemoCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "demo",
        abstract: "Open the app with a recorded call in place of your microphone and system audio.",
        discussion: """
            Press Start and the call plays into the window as if it were live: transcript,
            answers, recap and summary. Nothing on this Mac is captured. Answers come from
            Claude, or with --scripted-answers from canned text that needs no API key.
            """
    )

    @OptionGroup var options: GlobalOptions

    @Option(help: "A folder with me.wav, them.wav and script.json, like those in Fixtures.")
    var call = "Fixtures/delayed-executions"

    @Flag(help: "Canned answers instead of Claude: no API key, Keychain or network.")
    var scriptedAnswers = false

    @Option(help: "Open the main window at launch: calls, recordings, call-types, dictionary, insights or settings.")
    var open: String?

    @Option(help: "Show the app in light or dark mode, whatever the Mac uses.")
    var appearance: String?

    func validate() throws {
        let folder = URL(fileURLWithPath: ListenerPaths.current.expandingTilde(call))
        for file in ["me.wav", "them.wav", "script.json"]
        where !FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path) {
            throw ValidationError("\(call) has no \(file).")
        }
    }

    @MainActor
    func launchApp() -> Never {
        let folder = URL(fileURLWithPath: ListenerPaths.current.expandingTilde(call)).standardizedFileURL
        ListenerCommand.launchApp(
            options: options, demo: DemoCall(folder: folder, scriptedAnswers: scriptedAnswers), open: open,
            appearance: appearance)
    }
}

struct DemoCall: Sendable {
    var folder: URL
    var scriptedAnswers: Bool
}

/// Answers in the shape Claude gives them, for a demo without Claude.
enum DemoAnswers {
    static var model: ScriptedLanguageModel { ScriptedLanguageModel(reply: reply) }

    @Sendable static func reply(to request: ModelRequest) -> String {
        let instruction = request.user.last?.text ?? ""
        if request.settings.maxTokens == 1 {
            return "OK"
        }
        if instruction.hasSuffix("Write the notes.") {
            return summary(request: instruction)
        }
        if instruction.hasSuffix("Recap the call so far.") {
            return SampleAnswers.recap
        }
        if instruction.contains("Give me the plan") {
            return SampleAnswers.plan
        }
        if instruction.contains("Write the solution") {
            return SampleAnswers.solution
        }
        if request.user.contains(where: { $0.image != nil }) {
            return SampleAnswers.screen
        }
        return request.settings == AnswerSettings().deep ? SampleAnswers.deep : SampleAnswers.quick
    }

    /// The notes, dated with the request's date line as Claude would.
    private static func summary(request: String) -> String {
        if request.hasPrefix("Title: ") {
            return recordingSummary(request: request)
        }
        let firstLine = request.prefix { $0 != "\n" }
        let dateLine = firstLine.hasPrefix("Date line: ") ? firstLine.dropFirst("Date line: ".count) : ""
        return SampleAnswers.summary(dateLine: String(dateLine))
    }

    /// Stands in for the notes of a recording imported during a demo, which could be of
    /// anything: its own title and date line, and a line saying what would be here.
    private static func recordingSummary(request: String) -> String {
        let lines = request.split(separator: "\n", maxSplits: 3)
        func value(of name: String) -> Substring {
            lines.first { $0.hasPrefix(name) }?.dropFirst(name.count) ?? ""
        }
        return """
            # \(value(of: "Title: "))
            *\(value(of: "Date line: "))*

            ## Summary
            - The demo answers from a script, so it has not read this recording. With an API key, Claude \
            writes what it covers here, with its main points and the claims and numbers in it.
            """
    }
}
