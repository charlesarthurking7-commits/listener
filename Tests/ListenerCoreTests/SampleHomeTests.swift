import Foundation
import Testing

@testable import ListenerCore

/// The made-up data has to show what each screen is for, or its pictures prove nothing.
struct SampleHomeTests {
    private func withHome(_ check: (SampleHome) throws -> Void) throws {
        let folder = try temporaryDirectory("sample-home")
        defer { try? FileManager.default.removeItem(at: folder) }
        let home = SampleHome(paths: ListenerPaths(home: folder))
        try home.write()
        try check(home)
    }

    @Test func callsCoverEveryStateOfTheList() throws {
        try withHome { home in
            let calls = CallLibrary.calls(in: SessionStore.root(for: StorageSettings(), paths: home.paths))
            #expect(calls.count == 10)
            #expect(calls.contains { !$0.hasSummary && !$0.writingSummary })
            #expect(calls.contains { $0.writingSummary })
            #expect(calls.contains { ($0.title?.count ?? 0) > 100 })
            #expect(calls.contains { $0.myOpenActionItems > 0 })
            #expect(calls.allSatisfy { $0.duration != nil })
        }
    }

    @Test func theFirstCallHasEverythingOnItsPage() throws {
        try withHome { home in
            let calls = CallLibrary.calls(in: SessionStore.root(for: StorageSettings(), paths: home.paths))
            let featured = try #require(calls.first { $0.title?.hasPrefix("Kestrelmoor Markets: delayed") == true })
            let detail = try CallLibrary.detail(in: featured.directory)
            #expect(detail.turns == SampleCall.turns)
            // Its picture of who spoke when would otherwise end in silence.
            let lastWord = try #require(detail.turns.last?.end)
            #expect(try #require(featured.duration) - lastWord < 10)
            #expect(detail.answers.count == 5)
            #expect(detail.summary?.myOpenActionItems == 3)
            #expect(detail.summary?.email != nil)
        }
    }

    @Test func recordingsCallTypesWordsAndDictationAreThere() throws {
        try withHome { home in
            let recordings = CallLibrary.calls(
                in: SessionStore.recordingsRoot(for: StorageSettings(), paths: home.paths))
            #expect(recordings.count == 3)
            #expect(recordings.allSatisfy { $0.recording != nil && $0.hasSummary })

            let library = CallTypeLibrary(paths: home.paths)
            #expect(library.names() == ["Client call", "Sales call", "Supplier call", "Work call"])
            let tokens = library.load("Client call").files.reduce(0) { $0 + $1.tokens }
            #expect((12_000..<CallTypeLibrary.documentBudgetTokens).contains(tokens))

            let words = LearnedDictionary(text: try String(contentsOf: home.paths.dictionaryFile, encoding: .utf8))
            #expect(words.entries.count == 10)
            let stats = try #require(DictationStats.load(from: home.paths.dictationStatsFile))
            #expect(stats.streak().current >= 8)
            #expect(stats.appNames.count == 7)
        }
    }

    @Test func aCallInProgressHasNoEnd() throws {
        try withHome { home in
            let live = try home.startCall()
            let calls = CallLibrary.calls(in: SessionStore.root(for: StorageSettings(), paths: home.paths))
            let call = try #require(calls.first { $0.directory.lastPathComponent == live.lastPathComponent })
            #expect(call.duration == nil)
            #expect(!call.isEmpty)
        }
    }

    @Test func aSampleAnswerIsWaitingStreamingOrDone() {
        var state = SampleCall.listening()
        #expect(state.isListening)
        #expect(state.liveRows.count == 1)
        state.sampleAnswer(1, .quick)
        #expect(state.answer?.status == .waiting)
        state.sampleAnswer(2, .deep, text: "Half", finished: false)
        #expect(state.answer?.status == .streaming)
        state.sampleAnswer(3, .deep, screen: .plan, text: SampleAnswers.plan)
        state.sampleAnswer(4, .deep, screen: .solution, text: SampleAnswers.solution)
        #expect(state.answer?.screen == .plan)
        #expect(state.waitingSolution?.status == .finished)
    }
}
