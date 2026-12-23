import Foundation
import ListenerCore
import Observation

/// What the main window shows: which section, and each section's own model.
@MainActor
@Observable
final class MainWindowModel {
    enum Section: String, CaseIterable, Identifiable {
        case calls
        case recordings
        case callTypes
        case dictionary
        case insights
        case settings

        var id: Self { self }

        /// From `--open`: "calls", "recordings", "call-types", "dictionary", "insights" or
        /// "settings".
        init?(argument: String) {
            switch argument.lowercased() {
            case "calls": self = .calls
            case "recordings": self = .recordings
            case "call-types", "calltypes": self = .callTypes
            case "dictionary": self = .dictionary
            case "insights": self = .insights
            case "settings": self = .settings
            default: return nil
            }
        }

        var title: String {
            switch self {
            case .calls: "Calls"
            case .recordings: "Recordings"
            case .callTypes: "Call types"
            case .dictionary: "Dictionary"
            case .insights: "Insights"
            case .settings: "Settings"
            }
        }

        var symbol: String {
            switch self {
            case .calls: "waveform"
            case .recordings: "play.rectangle"
            case .callTypes: "text.alignleft"
            case .dictionary: "character.book.closed"
            case .insights: "chart.bar"
            case .settings: "slider.horizontal.3"
            }
        }
    }

    var section = Section.calls
    let call: CallModel
    let calls: CallsModel
    /// Videos and files given to Listener to transcribe, kept apart from calls.
    let recordings: CallsModel
    let callTypes: CallTypesModel
    let dictionary: DictionaryModel
    let insights: InsightsModel
    let settings: SettingsModel
    let store: SettingsStore

    init(call: CallModel, dictation: DictationController, imports: ImportsModel, environment: AppEnvironment) {
        self.call = call
        store = SettingsStore(environment: environment)
        calls = CallsModel(.calls, call: call, imports: imports, environment: environment)
        recordings = CallsModel(.recordings, call: call, imports: imports, environment: environment)
        callTypes = CallTypesModel(call: call, environment: environment)
        dictionary = DictionaryModel(dictation: dictation, store: store, environment: environment)
        insights = InsightsModel(calls: calls, environment: environment)
        settings = SettingsModel(call: call, store: store, environment: environment)
    }

    /// What Listener has cost this month: calls, recordings and dictation together.
    var monthSpending: MonthSpending {
        MonthSpending(calls: calls.calls, recordings: recordings.calls, dictation: insights.stats)
    }

    /// The number beside a section in the sidebar, if it has one.
    func count(for section: Section) -> Int? {
        switch section {
        case .calls: calls.listedCalls.count
        case .recordings: recordings.listedCalls.count
        case .callTypes: callTypes.names.count
        case .dictionary: dictionary.words.count
        case .insights, .settings: nil
        }
    }

    /// Everything is read again when the window opens: calls may have ended and files
    /// changed while it was closed.
    func windowWillShow() {
        store.reload()
        calls.refresh()
        recordings.refresh()
        callTypes.refresh()
        dictionary.refresh()
        insights.refresh()
        settings.refresh()
    }

    /// Opens a saved call or recording on its page, in the section it belongs to.
    func show(_ directory: URL) {
        let folder = directory.deletingLastPathComponent().resolvingSymlinksInPath().path
        let isRecording = folder == recordings.root.resolvingSymlinksInPath().path
        section = isRecording ? .recordings : .calls
        (isRecording ? recordings : calls).show(directory)
    }

    /// Saves what was typed a moment ago, which waits for a pause. For quitting.
    func saveEdits() {
        callTypes.saveNow()
        settings.saveContext()
    }

    func windowDidClose() {
        calls.stopWatching()
        recordings.stopWatching()
        callTypes.stopWatching()
        dictionary.stopWatching()
        insights.stopWatching()
    }
}
