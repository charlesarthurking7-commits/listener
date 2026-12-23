import AppKit
import ListenerCore
import Observation
import UniformTypeIdentifiers

/// Recordings being transcribed: a queue that runs one import at a time in the
/// background, whether or not the main window is open. It lives as long as the app.
///
/// A call has the Mac's speech recognition to itself. With an import transcribing
/// alongside, a call's words settled up to two seconds late where they normally take a
/// quarter of a second, so imports wait while a call runs.
@MainActor
@Observable
final class ImportsModel {
    private var queue = ImportQueue()
    /// Goes up when an import saves its transcript and when one ends, so the list of
    /// recordings is read again.
    private(set) var revision = 0

    @ObservationIgnored private let call: CallModel
    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let importer: RecordingImporter
    @ObservationIgnored private let notifier = ImportNotifier()
    @ObservationIgnored private var running: (id: Int, work: Task<Void, Never>)?
    /// The import stopped to make way for a call, to start again when the call ends.
    @ObservationIgnored private var held: Int?

    init(call: CallModel, environment: AppEnvironment) {
        self.call = call
        self.environment = environment
        importer = .onThisMac(paths: environment.paths)
        notifier.openRecording = { [weak call] in call?.showMain?($0) }
        followCall()
    }

    /// The imports to show: waiting, running and failed.
    var rows: [ImportQueue.Item] { queue.rows }

    var hasWork: Bool { running != nil }

    /// Imports are waiting for a call to end.
    var isOnHold: Bool { call.isInCall }

    /// Adds what was pasted or typed. Returns why it can't be imported, if it can't.
    func add(_ text: String) -> String? {
        do {
            add(try ImportSource(text, paths: environment.paths))
            return nil
        } catch {
            return ErrorText.describe(error)
        }
    }

    /// Adds dropped or chosen files and links. One that can't be imported is named in
    /// the sidebar.
    func add(_ urls: [URL]) {
        for url in urls {
            do {
                add(try ImportSource(url))
            } catch {
                call.addAppNotice(.warning, ErrorText.describe(error))
            }
        }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        panel.allowsMultipleSelection = true
        panel.message = "Choose recordings to transcribe. They are only read, never changed."
        panel.prompt = "Transcribe"
        if panel.runModal() == .OK {
            add(panel.urls)
        }
    }

    /// Stops a running import, which deletes its audio, or takes a waiting or failed one
    /// off the list.
    func remove(_ id: Int) {
        if running?.id == id {
            held = nil
            running?.work.cancel()
        } else {
            queue.remove(id)
        }
    }

    /// Stops the running import and waits until its audio is deleted, for quitting.
    func stopForQuit() async {
        running?.work.cancel()
        await running?.work.value
    }

    private func add(_ source: ImportSource) {
        notifier.askPermission()
        queue.add(source)
        startNext()
    }

    /// Puts made-up imports on screen, for pictures of the list.
    func show(_ queue: ImportQueue) {
        self.queue = queue
    }

    /// Holds imports when a call starts and lets them go on when it ends.
    private func followCall() {
        withObservationTracking {
            _ = call.isInCall
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else {
                    return
                }
                if self.call.isInCall {
                    self.holdRunning()
                } else {
                    self.startNext()
                }
                self.followCall()
            }
        }
    }

    /// Stops the running import, to start from the beginning again after the call. One
    /// whose transcript is saved goes on: its summary is Claude's work, not the Mac's.
    private func holdRunning() {
        guard let running, queue.running?.isSaved == false else {
            return
        }
        held = running.id
        running.work.cancel()
    }

    private func startNext() {
        guard running == nil, let item = queue.startNext(onHold: isOnHold) else {
            return
        }
        let settings = call.settings
        // The Keychain is only read when a summary will be written.
        let model = settings.summary.enabled ? environment.makeLanguageModel() : nil
        let (updates, updating) = AsyncStream.makeStream(of: ImportUpdate.self)
        Task {
            for await update in updates {
                queue.apply(update, to: item.id)
                if case .saved = update {
                    revision += 1
                }
            }
        }
        // Below the priority of a call's own work, which this must never slow down.
        let work = Task(priority: .utility) {
            do {
                let imported = try await importer.run(item.source, settings: settings, summaryModel: model) {
                    updating.yield($0)
                }
                updating.finish()
                await succeeded(item, imported)
            } catch {
                updating.finish()
                failed(item, error)
            }
            running = nil
            held = nil
            revision += 1
            startNext()
        }
        running = (item.id, work)
    }

    private func succeeded(_ item: ImportQueue.Item, _ imported: RecordingImporter.Imported) async {
        queue.remove(item.id)
        Log.session.notice(
            """
            Imported a recording of \(Int(imported.duration)) s: download \
            \(imported.timings.download ?? 0, format: .fixed(precision: 1)) s, transcription \
            \(imported.timings.transcription, format: .fixed(precision: 1)) s, summary \
            \(imported.timings.summary ?? 0, format: .fixed(precision: 1)) s
            """)
        if let problem = imported.summaryProblem {
            call.addAppNotice(.warning, "The summary of \u{201C}\(imported.title)\u{201D} failed: \(problem)")
        }
        // Without notifications, the sidebar says it.
        if await !notifier.transcriptReady(title: imported.title, directory: imported.directory) {
            call.addAppNotice(
                .info, "Transcript ready: \(imported.title)",
                action: .openRecording(directory: imported.directory.path))
        }
    }

    /// A cancelled import just goes, unless it was stopped for a call: then it waits its
    /// turn again. Any other failure stays on its row with the reason.
    private func failed(_ item: ImportQueue.Item, _ error: any Error) {
        if Task.isCancelled, held == item.id {
            queue.requeue(item.id)
        } else if Task.isCancelled {
            queue.remove(item.id)
        } else {
            Log.session.error("An import failed: \(ErrorText.describe(error), privacy: .private)")
            queue.fail(item.id, reason: ErrorText.describe(error))
        }
    }
}
