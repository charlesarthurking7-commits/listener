import Foundation

public enum SessionSummarizerError: Error, Equatable {
    case emptyTranscript
    case emptySummary
}

/// Writes the post-call Markdown summary. CallSession uses it at Stop, and
/// `listener summarize` to (re)summarise a saved session.
public enum SessionSummarizer {
    public struct Summary: Sendable, Equatable {
        public var markdown: String
        public var model: String
        public var usage: TokenUsage?
        /// The model hit the token limit, so the end of the notes is missing.
        public var cutShort = false
    }

    static let cutShortNote =
        "*The notes stop here: the summary reached its token limit (summary.model.maxTokens), so the rest is missing.*"

    /// Streams the summary request for `turns` to the end. `startedAt` and `duration`
    /// (seconds) date the notes; without them the call is taken to have just ended.
    /// An imported `recording` gets notes on what it covers, in place of a call's.
    public static func generate(
        turns: [Turn], settings: Settings, call: CallContext = .none, model: any LanguageModelProvider,
        startedAt: Date? = nil, duration: Double? = nil, recording: SessionRecord.Recording? = nil
    ) async throws -> Summary {
        guard !turns.isEmpty else {
            throw SessionSummarizerError.emptyTranscript
        }
        let request = PromptBuilder(answers: settings.answers, call: call)
            .summaryRequest(
                turns: turns, settings: settings.summary, startedAt: startedAt, duration: duration,
                recording: recording)
        var markdown = ""
        var usage: TokenUsage?
        var stopReason: String?
        for try await event in model.stream(request) {
            switch event {
            case .accepted, .started: break
            case .text(let text): markdown += text
            case .finished(let finalUsage, let reason): (usage, stopReason) = (finalUsage, reason)
            }
        }
        try Task.checkCancellation()
        guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SessionSummarizerError.emptySummary
        }
        let cutShort = stopReason == "max_tokens"
        if cutShort {
            markdown += "\n\n" + cutShortNote
        }
        return Summary(markdown: markdown, model: request.settings.model, usage: usage, cutShort: cutShort)
    }

    /// Re-reads a saved session's transcript, writes its summary.md and adds the cost to
    /// its session.json. Returns the summary's URL.
    @discardableResult
    public static func summarize(directory: URL, settings: Settings, model: any LanguageModelProvider) async throws
        -> URL
    {
        var saved = try? SessionStore.readRecord(in: directory)
        if saved?.summaryFailed == true {
            saved?.summaryFailed = nil
            try? saved.map { try write($0, in: directory) }
        }
        let summary: Summary
        let url: URL
        do {
            summary = try await generate(
                turns: SessionStore.readTurns(in: directory), settings: settings,
                call: SessionStore.readCall(in: directory), model: model,
                startedAt: saved?.startedAt ?? SessionStore.startDate(fromDirectoryName: directory.lastPathComponent),
                duration: saved?.duration, recording: saved?.recording)
            url = try SessionStore.writeSummary(summary.markdown, in: directory)
        } catch {
            if saved?.summaryDue == true {
                saved?.summaryFailed = true
                try? saved.map { try write($0, in: directory) }
            }
            throw error
        }

        if var record = saved {
            if let usage = summary.usage {
                record.cost.modelCost += settings.prices.models[summary.model]?.cost(of: usage) ?? 0
                record.cost.modelUsage[summary.model, default: TokenUsage()] += usage
            }
            record.summaryFile = SessionStore.summaryFile
            record.summaryDue = nil
            try write(record, in: directory)
        }
        return url
    }

    /// Saved sessions under `root` whose summary is still due, oldest first.
    public static func due(in root: URL) -> [URL] {
        SessionStore.list(in: root).reversed().map(\.directory).filter {
            (try? SessionStore.readRecord(in: $0))?.summaryDue == true
        }
    }

    /// Writes the summaries still due under `root`, oldest first, and returns their
    /// files. Each call gets this one more try: a failure clears its flag, so a call
    /// that can't be summarised is not sent again at every launch.
    public static func finishDue(in root: URL, settings: Settings, model: any LanguageModelProvider) async -> [URL] {
        var written: [URL] = []
        for directory in due(in: root) {
            do {
                written.append(try await summarize(directory: directory, settings: settings, model: model))
            } catch is CancellationError {
                break
            } catch {
                if var record = try? SessionStore.readRecord(in: directory) {
                    record.summaryDue = nil
                    record.summaryFailed = nil
                    try? write(record, in: directory)
                }
            }
        }
        return written
    }

    private static func write(_ record: SessionRecord, in directory: URL) throws {
        try SessionStore.encoder(pretty: true).encode(record)
            .write(to: directory.appendingPathComponent(SessionStore.recordFile), options: .atomic)
    }
}
