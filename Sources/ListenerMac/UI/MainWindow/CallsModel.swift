import AppKit
import ListenerCore
import Observation

/// The Calls section: every saved call, a search across what was said, and the call on
/// screen. Files are read off the main thread, and the sessions folder is watched so a
/// call that has just ended, or its summary, shows up on its own.
///
/// The Recordings section is the same thing over the recordings folder: an imported
/// recording is saved the way a call is.
@MainActor
@Observable
final class CallsModel {
    /// What the list holds.
    enum Kind {
        /// Calls Listener listened to.
        case calls
        /// Videos and files it was given to transcribe.
        case recordings
    }

    enum Tab: Hashable {
        case summary
        case transcript
        case answers
    }

    /// Calls under one heading in the list, such as "Today".
    struct Group: Identifiable {
        var title: String
        var rows: [Row]
        var id: String { title }
    }

    struct Row: Identifiable {
        var call: SavedCall
        var snippet: CallSearchIndex.Snippet?
        /// The call being listened to now.
        var isLive = false
        var id: URL { call.id }
    }

    private(set) var calls: [SavedCall] = []
    private(set) var detail: CallDetail?
    private(set) var isSearching = false
    /// The calls whose summary was asked for from here and is being written.
    private var beingSummarised: Set<URL> = []
    /// The latest problem, shown until the next action.
    var message: String?
    var tab = Tab.summary
    /// Only calls of this type, or every call when nil.
    var typeFilter: String? {
        didSet { regroup() }
    }
    var query = "" {
        didSet { search() }
    }
    var selection: URL? {
        didSet {
            if selection != nil {
                showsSetup = false
            }
            if selection != oldValue {
                loadDetail()
            }
        }
    }
    /// The setup checklist is on screen in place of a call, until a call is picked.
    private(set) var showsSetup = false
    private(set) var groups: [Group] = []

    let kind: Kind
    let call: CallModel
    /// Recordings being transcribed, shown above the list of recordings.
    let imports: ImportsModel
    private let environment: AppEnvironment
    @ObservationIgnored private var index: CallSearchIndex?
    @ObservationIgnored private var hits: [CallSearchIndex.Hit]?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private let rootWatcher = FolderWatcher()
    /// The window is open, so the folder is being watched.
    @ObservationIgnored private var isWatching = false
    @ObservationIgnored private let callWatcher = FolderWatcher()
    @ObservationIgnored private var pendingReload: Task<Void, Never>?
    /// Brings the floating window forward, for the live call's page.
    @ObservationIgnored var showFloatingWindow: (() -> Void)?
    @ObservationIgnored private var showsNewest = false
    /// A call to open once the list has been read, by its folder's path.
    @ObservationIgnored private var pendingSelection: String?

    init(_ kind: Kind, call: CallModel, imports: ImportsModel, environment: AppEnvironment) {
        self.kind = kind
        self.call = call
        self.imports = imports
        self.environment = environment
        followCalls()
    }

    var root: URL {
        switch kind {
        case .calls: SessionStore.root(for: call.settings.storage, paths: environment.paths)
        case .recordings: SessionStore.recordingsRoot(for: call.settings.storage, paths: environment.paths)
        }
    }

    /// The call being listened to now: the newest, while a call runs and it hasn't ended.
    /// It reads the call's observed phase, so the page redraws as a call starts and ends.
    var liveCallID: URL? {
        guard kind == .calls, call.isInCall, let newest = calls.first, newest.duration == nil else {
            return nil
        }
        return newest.id
    }

    /// The calls the list shows: not the ones where nothing was said, such as a Start
    /// pressed by mistake. They stay on disk until the retention period deletes them.
    var listedCalls: [SavedCall] {
        let live = liveCallID
        return calls.filter { !$0.isEmpty || $0.id == live }
    }

    /// There is nothing to list, so the page says how to get something.
    var isEmpty: Bool {
        listedCalls.isEmpty && (kind == .calls || imports.rows.isEmpty)
    }

    /// Whether the summary of the call on screen is being written.
    var isWritingSummary: Bool {
        detail.map { beingSummarised.contains($0.call.directory) } ?? false
    }

    /// The call types the saved calls used, most used first, for the filters.
    var callTypes: [String] {
        let counts = Dictionary(grouping: calls.compactMap(\.callType), by: { $0 }).mapValues(\.count)
        return counts.keys.sorted { counts[$0]! != counts[$1]! ? counts[$0]! > counts[$1]! : $0 < $1 }
    }

    /// Whether Claude can write a missing summary from here. Checked when the window
    /// opens, not on every redraw, as it reads the Keychain.
    private(set) var canWriteSummary = false

    func refresh() {
        canWriteSummary = environment.makeLanguageModel() != nil
        isWatching = true
        watchRoot()
        reloadList()
    }

    func stopWatching() {
        isWatching = false
        rootWatcher.stop()
        callWatcher.stop()
    }

    private func watchRoot() {
        rootWatcher.watch(root) { [weak self] in
            self?.reloadList()
        }
    }

    /// Opens a call on its summary, such as the one just saved.
    func show(_ directory: URL) {
        query = ""
        typeFilter = nil
        tab = .summary
        pendingSelection = directory.resolvingSymlinksInPath().path
        reloadList()
    }

    /// Puts the setup checklist where a call's page goes.
    func showSetup() {
        selection = nil
        showsSetup = true
    }

    // MARK: Actions

    func setDone(_ done: Bool, for item: CallSummary.ActionItem) {
        guard let detail else {
            return
        }
        do {
            let summary = try CallLibrary.setDone(done, for: item, in: detail.call.directory)
            self.detail?.summary = summary
            if let index = calls.firstIndex(where: { $0.id == detail.call.id }) {
                calls[index].myOpenActionItems = summary.myOpenActionItems
                regroup()
            }
        } catch {
            message = "Could not save the tick: \(ErrorText.describe(error))"
            loadDetail()
        }
    }

    func copyEmail() {
        guard let email = detail?.summary?.email else {
            return
        }
        copy(email.text)
    }

    func copyTranscript() {
        guard let detail else {
            return
        }
        // A recording's speakers are not told apart, so its lines go without a name.
        let isRecording = detail.call.recording != nil
        copy(
            detail.turns.map { turn in
                let time = DisplayFormat.clock(turn.start)
                return isRecording ? "\(time) \(turn.text)" : "\(turn.speaker.spokenName) \(time): \(turn.text)"
            }
            .joined(separator: "\n"))
    }

    func copyAnswer(_ answer: AnswerRecord) {
        copy(AnswerMarkup(answer.text).textToSay)
    }

    func revealInFinder() {
        guard let detail else {
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([detail.call.directory])
    }

    /// Opens the folder the list is read from, making it if nothing has been saved yet.
    func openFolder() {
        guard kind == .recordings else {
            call.openSessionsFolder()
            return
        }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            NSWorkspace.shared.open(root)
        } catch {
            message = "Could not open \(root.path): \(ErrorText.describe(error))"
        }
    }

    func openSummaryFile() {
        guard let detail, detail.summaryMarkdown != nil else {
            return
        }
        call.perform(.openFile(path: detail.call.directory.appendingPathComponent(SessionStore.summaryFile).path))
    }

    /// Moves the call to the Bin, after asking, so it can still be put back from Finder.
    func delete() {
        guard let detail else {
            return
        }
        let alert = NSAlert()
        if kind == .recordings {
            alert.messageText = "Move this recording to the Bin?"
            alert.informativeText = "Its transcript and summary go with it. You can put it back from the Bin."
        } else {
            alert.messageText = "Move this call to the Bin?"
            alert.informativeText = "Its transcript, answers and summary go with it. You can put it back from the Bin."
        }
        alert.addButton(withTitle: "Move to Bin")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }
        do {
            try FileManager.default.trashItem(at: detail.call.directory, resultingItemURL: nil)
        } catch {
            message = "Could not move it to the Bin: \(ErrorText.describe(error))"
            return
        }
        selection = nil
        reloadList()
    }

    /// Asks Claude for the summary of a call that has none, such as one whose summary
    /// was off or failed.
    func writeSummary() {
        guard let detail, !isWritingSummary, let model = environment.makeLanguageModel() else {
            return
        }
        let directory = detail.call.directory
        beingSummarised.insert(directory)
        message = nil
        let settings = call.settings
        Task {
            do {
                try await SessionSummarizer.summarize(directory: directory, settings: settings, model: model)
            } catch {
                message = "Could not write the summary: \(ErrorText.describe(error))"
            }
            beingSummarised.remove(directory)
            if selection == directory {
                loadDetail()
            }
            reloadList()
        }
    }

    // MARK: Reading

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Reads the list again when a call ends or its summary is written, and when an
    /// import ends. Those land in a call's own folder, which the root's watcher does not
    /// see. The root itself can be changed in Settings.
    private func followCalls() {
        let phase = call.phase
        withObservationTracking {
            _ = call.outcome
            _ = call.phase
            _ = call.earlierSummariesFinished
            _ = call.settings.storage
            _ = imports.revision
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else {
                    return
                }
                // The call that has just started, or just been saved, is the one to look at.
                if self.kind == .calls, self.call.phase != phase,
                    self.call.outcome != nil || self.call.phase == .listening
                {
                    self.showsNewest = true
                }
                // The first recording makes the folder, which could not be watched before.
                if self.isWatching {
                    self.watchRoot()
                }
                self.reloadList()
                self.followCalls()
            }
        }
    }

    private func reloadList() {
        let root = root
        listTask?.cancel()
        listTask = Task {
            let calls = await Task.detached { CallLibrary.calls(in: root) }.value
            guard !Task.isCancelled else {
                return
            }
            let changed = calls != self.calls
            self.calls = calls
            if changed {
                index = nil
                if !query.isEmpty {
                    search()
                }
            }
            if let selection, !calls.contains(where: { $0.id == selection }) {
                self.selection = nil
            }
            // The filter goes with the last call of its type, or with the menu it is set in.
            if let typeFilter, callTypes.count < 2 || !callTypes.contains(typeFilter) {
                self.typeFilter = nil
            }
            if let pending = pendingSelection {
                pendingSelection = nil
                if let call = calls.first(where: { $0.directory.resolvingSymlinksInPath().path == pending }) {
                    selection = call.id
                }
            }
            let selected = selection
            if (selection == nil && !showsSetup) || (showsNewest && (changed || liveCallID != nil)) {
                showsNewest = false
                selection = listedCalls.first?.id
            }
            // A new selection loads its own page. One that stayed, such as the call that
            // has just ended, has to be read again.
            if changed, selection == selected {
                loadDetail()
            }
            regroup()
        }
    }

    private func loadDetail() {
        guard let directory = selection else {
            detail = nil
            callWatcher.stop()
            return
        }
        // The call being listened to is shown live from the call itself. Its files change
        // with every word, and reading them each time would be wasted work.
        guard directory != liveCallID else {
            callWatcher.stop()
            detail = nil
            return
        }
        callWatcher.watch(directory) { [weak self] in
            self?.scheduleReload()
        }
        Task {
            let loaded = await Task.detached { try? CallLibrary.detail(in: directory) }.value
            if selection == directory {
                detail = loaded
            }
        }
    }

    /// Reads the call again once its folder has been quiet for a moment, as a summary is
    /// written in a few steps.
    private func scheduleReload() {
        pendingReload?.cancel()
        pendingReload = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled {
                self?.loadDetail()
            }
        }
    }

    /// Searches every call, building the index of their transcripts the first time.
    private func search() {
        searchTask?.cancel()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            hits = nil
            isSearching = false
            regroup()
            return
        }
        isSearching = true
        let calls = calls
        let existing = index
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else {
                return
            }
            let (index, hits) = await Task.detached {
                let index = existing ?? CallSearchIndex(calls: calls)
                return (index, index.search(query))
            }.value
            guard !Task.isCancelled else {
                return
            }
            self.index = index
            self.hits = hits
            isSearching = false
            regroup()
            if let first = hits.first, !hits.contains(where: { $0.id == selection }) {
                selection = first.id
            }
        }
    }

    private func regroup() {
        let live = liveCallID
        let listed = Set(listedCalls.map(\.id))
        let rows: [Row] =
            if let hits {
                hits.map { Row(call: $0.call, snippet: $0.snippet, isLive: $0.id == live) }
            } else {
                calls.map { Row(call: $0, snippet: nil, isLive: $0.id == live) }
            }
        let filtered = rows.filter { listed.contains($0.id) && (typeFilter == nil || $0.call.callType == typeFilter) }
        var groups: [Group] = []
        for row in filtered {
            let title = Self.groupTitle(for: row.call.startedAt)
            if groups.last?.title == title {
                groups[groups.count - 1].rows.append(row)
            } else {
                groups.append(Group(title: title, rows: [row]))
            }
        }
        self.groups = groups
    }

    /// "Today", "Yesterday", a weekday this week, then "Last week" and month names.
    static func groupTitle(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) {
            return "Today"
        }
        if calendar.isDateInYesterday(date) {
            return "Yesterday"
        }
        if calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear) {
            return "Earlier this week"
        }
        if let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: now),
            calendar.isDate(date, equalTo: lastWeek, toGranularity: .weekOfYear)
        {
            return "Last week"
        }
        let isThisYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        return CallText.format(date, isThisYear ? "MMMM" : "MMMM yyyy")
    }
}
