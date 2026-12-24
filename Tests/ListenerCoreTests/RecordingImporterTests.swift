import Foundation
import Testing

@testable import ListenerCore

struct RecordingImporterTests {
    @Test func aFileBecomesASavedRecordingWithItsTranscriptAndSummary() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let file = try bench.recording(named: "Team offsite.mov")
        let model = ScriptedLanguageModel(answer: recordingNotes, firstTokenDelay: .zero, tokenInterval: .zero)
        let updates = Collected<ImportUpdate>()
        // Imports never keep audio, whatever this says.
        var settings = bench.settings
        settings.storage.saveAudio = true

        let imported = try await bench.importer.run(.file(file), settings: settings, summaryModel: model) {
            updates.add($0)
        }

        #expect(imported.title == "Team offsite")
        #expect(imported.duration == 95)
        #expect(imported.turnCount == 2)
        #expect(imported.summaryProblem == nil)
        #expect(imported.timings.download == nil)
        #expect(imported.timings.summary != nil)
        #expect(
            updates.all == [
                .stage(.preparing), .stage(.transcribing(0)), .stage(.transcribing(0.5)),
                .saved(imported.directory), .stage(.summarising),
            ])

        // Saved the way a call is, but among the recordings: the calls stay as they were.
        #expect(imported.directory.deletingLastPathComponent().path == bench.recordings.path)
        #expect(contents(of: bench.sessions).isEmpty)
        #expect(CallLibrary.calls(in: bench.sessions).isEmpty)
        let turns = try SessionStore.readTurns(in: imported.directory)
        #expect(turns.map(\.text) == ["Welcome to the offsite.", "First, the budget."])
        #expect(turns.allSatisfy { $0.speaker == .them })
        let record = try SessionStore.readRecord(in: imported.directory)
        #expect(record.recording == .init(source: "Team offsite.mov", title: "Team offsite", duration: 95))
        #expect(record.callType == "Recording")
        #expect(record.duration == 95)
        #expect(record.turnCount == 2)
        #expect(record.speechProvider == "Test recognizer")
        #expect(record.summaryDue == nil)
        #expect(record.cost.modelCost > 0)
        #expect(record.cost.speechSeconds == ["Them": 95])
        let saved = try #require(CallLibrary.calls(in: bench.recordings).first)
        #expect(saved.title == "Team offsite")
        #expect(saved.recording?.source == "Team offsite.mov")
        #expect(saved.recording?.site == nil)
        #expect(saved.hasSummary)
        #expect(
            contents(of: imported.directory) == ["answers.jsonl", "session.json", "summary.md", "transcript.jsonl"])

        // The notes asked for are a recording's, not a call's.
        let request = try #require(model.requests.first)
        #expect(request.system == PromptBuilder.recordingSummarySystemPrompt)
        #expect(request.userText.contains("Title: Team offsite\nSource: Team offsite.mov\nDate line: Imported "))
        // Each line is timed the way the app shows it, with nobody named.
        #expect(request.userText.contains("[0:01] Welcome to the offsite.\n[0:04] First, the budget.\n"))
        #expect(!request.userText.contains("Them"))

        // The audio taken out of the video is gone, and the video is as it was.
        #expect(bench.tools.folders.all.count == 1)
        #expect(bench.tools.folders.all.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        #expect(contents(of: bench.scratch.root).isEmpty)
        #expect(try Data(contentsOf: file) == Data("a video".utf8))
    }

    @Test func aLinkIsDownloadedIntoTheScratchFolderAndTitledByTheVideo() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let updates = Collected<ImportUpdate>()
        let link = URL(string: "https://example.com/watch?v=tides")!

        let imported = try await bench.importer.run(.link(link), settings: bench.settings, summaryModel: nil) {
            updates.add($0)
        }

        #expect(imported.title == "A talk about tides")
        #expect(imported.timings.download != nil)
        #expect(imported.timings.summary == nil)
        #expect(
            updates.all.prefix(5) == [
                .stage(.downloading(nil)), .title("A talk about tides"), .stage(.downloading(0.5)),
                .stage(.downloading(1)), .stage(.preparing),
            ])
        let record = try SessionStore.readRecord(in: imported.directory)
        #expect(record.recording?.source == "https://example.com/watch?v=tides")
        #expect(record.recording?.title == "A talk about tides")
        #expect(record.recording?.site == "example.com")
        // No model, so no summary is owed.
        #expect(record.summaryDue == nil)
        #expect(!FileManager.default.fileExists(atPath: imported.directory.appendingPathComponent("summary.md").path))

        let downloaded = try #require(bench.tools.downloads.all.first)
        #expect(!FileManager.default.fileExists(atPath: downloaded.path))
        #expect(contents(of: bench.scratch.root).isEmpty)
    }

    @Test func theAudioIsDeletedWhenTranscriptionFails() async throws {
        let bench = try Bench(failure: TestFailure())
        defer { bench.remove() }
        let file = try bench.recording(named: "Team offsite.mov")
        let link = URL(string: "https://example.com/watch?v=tides")!

        for source in [ImportSource.file(file), .link(link)] {
            await #expect(throws: TestFailure.self) {
                try await bench.importer.run(source, settings: bench.settings, summaryModel: nil)
            }
        }

        #expect(bench.tools.downloads.all.count == 1)
        #expect(bench.tools.folders.all.count == 2)
        #expect(contents(of: bench.scratch.root).isEmpty)
        #expect(contents(of: bench.recordings).isEmpty)
        #expect(try Data(contentsOf: file) == Data("a video".utf8))
    }

    @Test func theAudioIsDeletedWhenTheImportIsCancelled() async throws {
        let bench = try Bench(hangs: true)
        defer { bench.remove() }
        let link = URL(string: "https://example.com/watch?v=tides")!

        let work = Task {
            try await bench.importer.run(.link(link), settings: bench.settings, summaryModel: nil)
        }
        _ = await bench.tools.transcribing.first { _ in true }
        let downloaded = try #require(bench.tools.downloads.all.first)
        #expect(FileManager.default.fileExists(atPath: downloaded.path))
        work.cancel()

        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(!FileManager.default.fileExists(atPath: downloaded.path))
        #expect(contents(of: bench.scratch.root).isEmpty)
        #expect(contents(of: bench.recordings).isEmpty)
    }

    @Test func anImportCancelledAsItsTranscriptionEndsIsNotSaved() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let file = try bench.recording(named: "Memo.m4a")

        let work = Task {
            try await bench.importer.run(.file(file), settings: bench.settings, summaryModel: nil) { update in
                if update == .stage(.transcribing(0.5)) {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
        }

        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(contents(of: bench.recordings).isEmpty)
    }

    @Test func aRecordingWithNoSpeechIsNotSaved() async throws {
        let bench = try Bench(transcript: RecordingTranscript(tokens: [], duration: 12))
        defer { bench.remove() }
        let file = try bench.recording(named: "Silence.m4a")

        await #expect(throws: ImportError.noSpeech) {
            try await bench.importer.run(.file(file), settings: bench.settings, summaryModel: nil)
        }

        #expect(contents(of: bench.recordings).isEmpty)
        #expect(contents(of: bench.scratch.root).isEmpty)
    }

    @Test func summariesTurnedOffLeaveTheModelAlone() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let file = try bench.recording(named: "Memo.m4a")
        let model = ScriptedLanguageModel(answer: recordingNotes, firstTokenDelay: .zero, tokenInterval: .zero)
        var settings = bench.settings
        settings.summary.enabled = false

        let imported = try await bench.importer.run(.file(file), settings: settings, summaryModel: model)

        #expect(model.requests.isEmpty)
        #expect(try SessionStore.readRecord(in: imported.directory).summaryDue == nil)
        // An audio file is read where it is: nothing is copied for it.
        #expect(bench.tools.read.all == [file])
    }

    @Test func aSummaryThatFailsLeavesTheRecordingSavedAndOwed() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let file = try bench.recording(named: "Memo.m4a")
        let model = ScriptedLanguageModel(firstTokenDelay: .zero, tokenInterval: .zero) { _ in throw TestFailure() }

        let imported = try await bench.importer.run(.file(file), settings: bench.settings, summaryModel: model)

        #expect(imported.summaryProblem != nil)
        #expect(try SessionStore.readTurns(in: imported.directory).count == 2)
        // The next launch tries once more, as for a call.
        #expect(try SessionStore.readRecord(in: imported.directory).summaryDue == true)
        #expect(
            SessionSummarizer.due(in: bench.recordings).map(\.lastPathComponent)
                == [imported.directory.lastPathComponent])
        // Until then nobody is writing it, and the page offers to.
        #expect(CallLibrary.calls(in: bench.recordings).map(\.writingSummary) == [false])
    }
}

private struct TestFailure: Error {}

private let recordingNotes = """
    # Team offsite
    *Imported Tuesday 24 November 2026 at 10:00, 2 min*

    ## Summary
    - The opening of an offsite.

    ## Main points
    - The budget comes first (0:04)
    """

/// Folders for calls and for recordings, a scratch folder and tools that write audio the
/// way the real ones do, all under one temporary folder.
private struct Bench {
    let home: URL
    let sessions: URL
    let recordings: URL
    let scratch: ImportScratch
    let tools: FakeRecordingTools
    let settings: Settings

    init(
        transcript: RecordingTranscript = Bench.transcript, failure: (any Error)? = nil, hangs: Bool = false
    ) throws {
        home = try temporaryDirectory("import")
        sessions = home.appendingPathComponent("sessions", isDirectory: true)
        recordings = home.appendingPathComponent("recordings", isDirectory: true)
        scratch = ImportScratch(root: home.appendingPathComponent("scratch/imports", isDirectory: true))
        tools = FakeRecordingTools(transcript: transcript, failure: failure, hangs: hangs)
        var settings = sessionSettings(directory: sessions)
        settings.storage.recordingsDirectory = recordings.path
        self.settings = settings
    }

    var importer: RecordingImporter { RecordingImporter(tools: tools, scratch: scratch) }

    func recording(named name: String) throws -> URL {
        let file = home.appendingPathComponent(name)
        try Data("a video".utf8).write(to: file)
        return file
    }

    func remove() {
        try? FileManager.default.removeItem(at: home)
    }

    static let transcript = RecordingTranscript(
        tokens: [
            TimedToken(text: " Welcome", start: 1, end: 1.4),
            TimedToken(text: " to", start: 1.4, end: 1.5),
            TimedToken(text: " the", start: 1.5, end: 1.6),
            TimedToken(text: " offsite.", start: 1.6, end: 2.2),
            TimedToken(text: " First,", start: 4, end: 4.4),
            TimedToken(text: " the", start: 4.4, end: 4.5),
            TimedToken(text: " budget.", start: 4.5, end: 5),
        ], duration: 95)
}

private final class FakeRecordingTools: RecordingTools {
    let recognizerName = "Test recognizer"
    /// The scratch folders the tools were given.
    let folders = Collected<URL>()
    /// The files downloads wrote.
    let downloads = Collected<URL>()
    /// The files the recognizer was given.
    let read = Collected<URL>()
    /// Yields once the recognizer has the audio.
    let transcribing: AsyncStream<Void>

    private let transcript: RecordingTranscript
    private let failure: (any Error)?
    private let hangs: Bool
    private let started: AsyncStream<Void>.Continuation

    init(transcript: RecordingTranscript, failure: (any Error)?, hangs: Bool) {
        self.transcript = transcript
        self.failure = failure
        self.hangs = hangs
        (transcribing, started) = AsyncStream.makeStream(of: Void.self)
    }

    func download(
        _ link: URL, into folder: URL, onTitle: @escaping @Sendable (String) -> Void,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadedAudio {
        let file = folder.appendingPathComponent("audio.m4a")
        try Data("downloaded audio".utf8).write(to: file)
        downloads.add(file)
        onTitle("A talk about tides")
        onProgress(0.5)
        onProgress(1)
        return DownloadedAudio(file: file, title: "A talk about tides")
    }

    /// A video has its audio written out beside it in the folder; audio is read as it is.
    func readableAudio(for file: URL, in folder: URL) async throws -> URL {
        folders.add(folder)
        guard file.pathExtension == "mov" else {
            return file
        }
        let audio = folder.appendingPathComponent("audio.wav")
        try Data("extracted audio".utf8).write(to: audio)
        return audio
    }

    func prepareRecognizer() async throws {}

    func transcribe(_ audio: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws
        -> RecordingTranscript
    {
        guard FileManager.default.fileExists(atPath: audio.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        read.add(audio)
        onProgress(0.5)
        started.yield()
        if hangs {
            try await Task.sleep(for: .seconds(60))
        }
        if let failure {
            throw failure
        }
        return transcript
    }
}
