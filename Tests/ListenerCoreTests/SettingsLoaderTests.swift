import Foundation
import Testing

@testable import ListenerCore

final class SettingsLoaderTests {
    private let home: URL

    init() throws {
        home = try temporaryDirectory("home")
    }

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    @Test func emptyFileGivesDefaults() throws {
        let (settings, warnings) = try decode("{}")
        #expect(settings == Settings())
        #expect(warnings.isEmpty)
    }

    @Test func missingKeysKeepDefaultsAtEveryLevel() throws {
        let (settings, _) = try decode(
            #"{"answers": {"quick": {"model": "claude-haiku-6"}}, "turns": {"silenceMs": 500}}"#)
        var expected = Settings()
        expected.answers.quick.model = "claude-haiku-6"
        expected.turns.silenceMs = 500
        #expect(settings == expected)
    }

    @Test func pricesMergeIntoTheDefaultTable() throws {
        let (settings, _) = try decode(#"{"prices": {"models": {"claude-haiku-5-5": {"input": 0.2}}}}"#)
        let haiku = try #require(settings.prices.models["claude-haiku-5-5"])
        #expect(haiku.input == 0.2)
        #expect(haiku.output == 0.5)
        #expect(haiku.longPromptThreshold == 100_000)
        #expect(settings.prices.models["claude-sonnet-5-6"] == PriceTable.standard.models["claude-sonnet-5-6"])
    }

    @Test func aListReplacesTheDefaultList() throws {
        #expect(try decode(#"{"dictation": {"promptApps": ["Ghostty"]}}"#).0.dictation.promptApps == ["Ghostty"])
        #expect(try decode(#"{"dictation": {"promptApps": []}}"#).0.dictation.promptApps.isEmpty)
    }

    @Test func nullClearsAnOptionalSetting() throws {
        let (settings, warnings) = try decode(#"{"speech": {"googleProjectID": null, "googleCredentialsFile": null}}"#)
        #expect(settings.speech.googleProjectID == nil)
        #expect(warnings.isEmpty)
    }

    @Test func wrongTypeNamesTheKeyAndTheValue() {
        expectProblem(
            #"{"storage": {"retentionDays": "thirty"}}"#,
            "storage.retentionDays should be a whole number, but is \"thirty\"")
        expectProblem(#"{"storage": {"saveAudio": 1}}"#, "storage.saveAudio should be true or false, but is 1")
        expectProblem(#"{"speech": {"model": 3}}"#, "speech.model should be text in double quotes, but is 3")
        expectProblem(#"{"speech": "google"}"#, "speech should be an object, { ... }, but is \"google\"")
    }

    @Test func nullForARequiredValueIsAnError() {
        expectProblem(#"{"window": {"opacity": null}}"#, "window.opacity must not be null, it should be a number")
    }

    @Test func invalidEnumValueNamesTheKey() {
        expectProblem(#"{"answers": {"deep": {"thinking": "always"}}}"#, "answers.deep.thinking cannot be \"always\"")
    }

    @Test func dockIconIsOneOfThreeChoices() throws {
        #expect(try decode("{}").0.window.showDockIcon == .whileOpen)
        #expect(try decode(#"{"window": {"showDockIcon": "never"}}"#).0.window.showDockIcon == .never)
        expectProblem(#"{"window": {"showDockIcon": "sometimes"}}"#, "window.showDockIcon cannot be \"sometimes\"")
    }

    @Test func menuBarIconShowsUnlessTurnedOff() throws {
        #expect(try decode("{}").0.window.showMenuBarIcon)
        #expect(try !decode(#"{"window": {"showMenuBarIcon": false}}"#).0.window.showMenuBarIcon)
    }

    @Test func dockIconStillTakesTheOlderTrueOrFalse() throws {
        #expect(try decode(#"{"window": {"showDockIcon": true}}"#).0.window.showDockIcon == .always)
        #expect(try decode(#"{"window": {"showDockIcon": false}}"#).0.window.showDockIcon == .whileOpen)
    }

    @Test func dockIconFollowsTheMainWindowOnlyWhenSetTo() {
        #expect(DockIcon.always.isShown(mainWindowOpen: false))
        #expect(DockIcon.whileOpen.isShown(mainWindowOpen: true))
        #expect(!DockIcon.whileOpen.isShown(mainWindowOpen: false))
        #expect(!DockIcon.never.isShown(mainWindowOpen: true))
    }

    @Test func newPriceEntryMustBeComplete() {
        expectProblem(
            #"{"prices": {"models": {"my-model": {"input": 1}}}}"#, "prices.models.my-model is missing \"output\"")
    }

    @Test func brokenJSONIsReportedAsSuch() throws {
        let error = try #require(throws: SettingsError.self) { try decode(#"{"speech": {"model": }"#) }
        #expect(error.problems.count == 1)
        #expect(error.problems[0].hasPrefix("is not valid JSON ("))
        #expect(error.description.hasPrefix("settings.json: is not valid JSON"))
    }

    @Test func topLevelMustBeAnObject() {
        expectProblem("[1, 2]", "must hold a JSON object, { ... }, at the top level")
    }

    @Test func unknownKeysAreIgnoredWithAWarning() throws {
        let (settings, warnings) = try decode(
            #"{"colour": "red", "storage": {"retentionDay": 5, "saveAudio": true}, "speech": {"googleProjectID": "p"}}"#
        )
        #expect(settings.storage.saveAudio)
        #expect(settings.speech.googleProjectID == "p")
        #expect(
            warnings == [
                "Unknown setting \"colour\" was ignored. settings.example.json lists every option.",
                "Unknown setting \"storage.retentionDay\" was ignored. settings.example.json lists every option.",
                "Old calls and recordings are kept until that is fixed.",
            ])
    }

    /// The misspelt key may be the one that says how long to keep calls.
    @Test(arguments: [
        (#"{"storage": {"retentionDay": 0}}"#, 0),
        (#"{"Storage": {"retentionDays": 0}}"#, 0),
        (#"{"storage": {"retentionDay": 0, "retentionDays": 90}}"#, 90),
        (#"{"colour": "red"}"#, 30),
        (#"{"notes": {"url": "https://example.com"}}"#, 30),
    ])
    func aMisspeltStorageSettingKeepsEveryCall(json: String, retentionDays: Int) throws {
        #expect(try decode(json).0.storage.retentionDays == retentionDays)
    }

    @Test func missingDefaultFileGivesDefaults() throws {
        let loaded = try SettingsLoader(paths: ListenerPaths(home: home)).load()
        #expect(loaded.settings == Settings())
        #expect(loaded.warnings.isEmpty)
    }

    @Test func missingExplicitFileIsAnError() throws {
        let loader = SettingsLoader(paths: ListenerPaths(home: home))
        let error = try #require(throws: SettingsError.self) { try loader.load(explicitPath: "~/nope.json") }
        #expect(error.description == "~/nope.json: does not exist")
    }

    @Test func loadsTheFileAndExpandsTildes() throws {
        let paths = ListenerPaths(home: home)
        try FileManager.default.createDirectory(at: paths.supportDirectory, withIntermediateDirectories: true)
        try Data(#"{"storage": {"directory": "~/Calls"}, "speech": {"googleCredentialsFile": "~/key.json"}}"#.utf8)
            .write(to: paths.settingsFile)

        let loaded = try SettingsLoader(paths: paths).load()
        #expect(loaded.settings.storage.directory == home.appendingPathComponent("Calls").path)
        #expect(loaded.settings.speech.googleCredentialsFile == home.appendingPathComponent("key.json").path)
    }

    @Test func validationReportsEveryProblem() {
        var settings = Settings()
        settings.capture.systemAudioBackend = "blackhole"
        settings.window.opacity = 0
        settings.storage.retentionDays = -1
        settings.answers.transcriptBudgetTokens = 100_000
        settings.hotkeys.deepAnswer = "option+d"
        settings.hotkeys.toggleListening = "ctrl+option+a"
        #expect(
            SettingsLoader.problems(in: settings) == [
                "capture.systemAudioBackend is \"blackhole\", but must be one of \"tap\", \"sck\"",
                "answers.transcriptBudgetTokens must not be more than answers.transcriptHardCapTokens",
                "storage.retentionDays must be 0 (keep forever) or more",
                "window.opacity must be between 0.2 and 1",
                "hotkeys.deepAnswer \"option+d\" uses only option or option+shift, which macOS 15 does not allow for global hotkeys; add ctrl or cmd",
                "hotkeys.toggleListening \"ctrl+option+a\" is the same as hotkeys.quickAnswer",
            ])
        #expect(SettingsLoader.problems(in: Settings()).isEmpty)
    }

    @Test func starterFileDecodesToDefaults() throws {
        let (settings, warnings) = try SettingsLoader.decode(SettingsLoader.starterFile())
        #expect(settings == Settings())
        #expect(warnings.isEmpty)
        let text = String(decoding: SettingsLoader.starterFile(), as: UTF8.self)
        #expect(text.contains("\"googleProjectID\" : null"))
    }

    @Test func starterFileNeverReplacesAnExistingFile() throws {
        let paths = ListenerPaths(home: home)
        let loader = SettingsLoader(paths: paths)
        let file = try loader.createSettingsFileIfMissing()
        #expect(try Data(contentsOf: file) == SettingsLoader.starterFile())

        try Data(#"{"turns": {"silenceMs": 900}}"#.utf8).write(to: file)
        try loader.createSettingsFileIfMissing()
        #expect(try loader.load().settings.turns.silenceMs == 900)
    }

    @Test func exampleSettingsFileDecodesWithoutWarnings() throws {
        let (settings, warnings) = try SettingsLoader.decode(Data(contentsOf: exampleFile))
        #expect(warnings.isEmpty)
        #expect(SettingsLoader.problems(in: settings).isEmpty)
        #expect(!settings.answers.context.isEmpty)
    }

    @Test func exampleSettingsFileShowsEveryOption() throws {
        let example = try JSONValue(parsing: Data(contentsOf: exampleFile))
        let defaults = try JSONValue(encoding: Settings())
        for path in keyPaths(defaults) {
            #expect(example.value(at: path) != nil, "settings.example.json lacks \(path.joined(separator: "."))")
        }
    }

    @Test func exampleSettingsFileShowsTheDefaults() throws {
        var (example, _) = try SettingsLoader.decode(Data(contentsOf: exampleFile))
        example.speech.googleProjectID = nil
        example.answers.context = ""
        #expect(example == Settings())
    }

    private var exampleFile: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("settings.example.json")
    }

    private func keyPaths(_ value: JSONValue, prefix: [String] = []) -> [[String]] {
        guard let object = value.objectValue else {
            return [prefix]
        }
        return object.flatMap { key, child in keyPaths(child, prefix: prefix + [key]) }
    }

    private func decode(_ json: String) throws -> (Settings, [String]) {
        try SettingsLoader.decode(Data(json.utf8))
    }

    private func expectProblem(_ json: String, _ problem: String, sourceLocation: SourceLocation = #_sourceLocation) {
        do {
            _ = try decode(json)
            Issue.record("Expected an error for \(json)", sourceLocation: sourceLocation)
        } catch let error as SettingsError {
            #expect(error.problems == [problem], sourceLocation: sourceLocation)
        } catch {
            Issue.record("Unexpected error \(error)", sourceLocation: sourceLocation)
        }
    }
}
