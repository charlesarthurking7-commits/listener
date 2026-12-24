import Foundation
import Synchronization
import Testing

@testable import ListenerCore

extension DictationTidier {
    /// A tidier with time to spare, so a test on a busy machine never runs out of it.
    fileprivate static func unhurried(
        _ model: (any LanguageModelProvider)?, _ settings: DictationSettings = DictationSettings(), aboutMe: String = ""
    ) -> DictationTidier {
        var tidier = DictationTidier(model: model, settings: settings, aboutMe: aboutMe)
        tidier.shortestLimit = .seconds(60)
        return tidier
    }
}

struct DictationTidierTests {
    private let outlook = DictationTarget(
        appName: "Microsoft Outlook", bundleID: "com.microsoft.Outlook", windowTitle: "Re: FIX drops")

    private func tidier(_ model: (any LanguageModelProvider)?, tidy: Bool = true, vocabulary: [String] = [])
        -> DictationTidier
    {
        var settings = DictationSettings()
        settings.tidy = tidy
        settings.vocabulary = vocabulary
        return .unhurried(model, settings, aboutMe: "I'm Charlie.")
    }

    @Test func typesWhatTheModelWrote() async {
        let model = ScriptedLanguageModel(answer: "Hi Sam,\n\nThanks for that.\n")
        let result = await tidier(model).tidy("hi sam um thanks for that", for: outlook)
        #expect(result == DictationTidier.Result(text: "Hi Sam,\n\nThanks for that.", usage: result.usage))
        #expect(result.usage != nil)
    }

    @Test func theRequestCarriesTheTargetVocabularyAndSpeaker() async throws {
        let model = ScriptedLanguageModel(answer: "OK.")
        _ = await tidier(model, vocabulary: ["Ashgrove", " ", "MT5"]).tidy("ok", for: outlook)
        let request = try #require(model.requests.first)
        #expect(request.settings == DictationSettings().model)
        #expect(request.userText.contains("<target>\nApp: Microsoft Outlook\nWindow: Re: FIX drops\n</target>"))
        #expect(request.userText.hasSuffix("<transcript>\nok\n</transcript>"))
        #expect(request.system.contains("spell it exactly like this: Ashgrove, MT5."))
        #expect(request.system.contains("<about_speaker>\nI'm Charlie.\n</about_speaker>"))
    }

    @Test func leavesOutWhatItDoesNotKnow() {
        let request = DictationTidier.request(
            heard: "ok", target: DictationTarget(), settings: DictationSettings(), aboutMe: " ")
        #expect(request.userText == "<transcript>\nok\n</transcript>")
        #expect(!request.system.contains("about_speaker"))
        #expect(!request.system.contains("spell it exactly"))
    }

    @Test func aLongWindowTitleIsCut() {
        let section = DictationTidier.targetSection(DictationTarget(windowTitle: String(repeating: "a", count: 500)))
        #expect(section.count < DictationTidier.maxTitleCharacters + 40)
    }

    @Test func nothingHeardTypesNothingWithoutAskingClaude() async {
        let model = ScriptedLanguageModel(answer: "unused")
        #expect(await tidier(model).tidy("  \n", for: outlook) == DictationTidier.Result(text: ""))
        #expect(model.requests.isEmpty)
    }

    @Test func theNothingReplyTypesNothing() async {
        let model = ScriptedLanguageModel(answer: DictationTidier.nothingReply)
        #expect(await tidier(model).tidy("um uh", for: outlook).text == "")
    }

    @Test func withTidyingOffTypesWhatWasHeard() async {
        let model = ScriptedLanguageModel(answer: "unused")
        #expect(
            await tidier(model, tidy: false).tidy(" um hello ", for: outlook)
                == DictationTidier.Result(text: "um hello"))
        #expect(model.requests.isEmpty)
    }

    @Test func withoutAKeyTypesWhatWasHeardAndSaysWhy() async {
        let result = await tidier(nil).tidy("um hello", for: outlook)
        #expect(result.text == "um hello")
        #expect(result.problem != nil)
    }

    @Test func aFailedRequestTypesWhatWasHeard() async {
        struct Offline: Error {}
        let model = ScriptedLanguageModel { _ in throw Offline() }
        let result = await tidier(model).tidy("um hello", for: outlook)
        #expect(result.text == "um hello")
        #expect(result.problem != nil)
    }

    @Test func aSlowRequestTypesWhatWasHeard() async {
        let model = ScriptedLanguageModel(answer: "Hello.", firstTokenDelay: .seconds(5))
        let result = await tidier(model).tidy("um hello", for: outlook, within: .milliseconds(50))
        #expect(result == DictationTidier.Result(text: "um hello", problem: DictationTidierError.tooSlow.description))
    }

    @Test func aReplyCutShortTypesWhatWasHeard() async {
        let model = ScriptedLanguageModel(answer: "Hello", stopReason: "max_tokens")
        let result = await tidier(model).tidy("um hello there", for: outlook)
        #expect(result.text == "um hello there")
        #expect(result.problem == DictationTidierError.cutShort.description)
    }

    @Test func aReplyFarLongerThanTheDictationIsAnAnswerNotATidiedCopy() {
        let heard = "what time does the London session open"
        let answer = "The London session opens at 8am UK time, which is 7am UTC in summer and 8am UTC in winter."
        #expect(DictationTidier.typed(answer, heard: heard) == nil)
        #expect(DictationTidier.typed("What time does the London session open?", heard: heard) != nil)
    }

    @Test func aReplyWrappedInTheTranscriptTagsIsUnwrapped() {
        #expect(DictationTidier.typed("<transcript>\nHello.\n</transcript>", heard: "hello") == "Hello.")
        #expect(DictationTidier.typed("<text>Hello.</text>", heard: "hello") == "Hello.")
    }

    @Test func theTextAroundTheCursorGoesWithTheRequest() async throws {
        let model = ScriptedLanguageModel(answer: "the fills from Tuesday")
        let target = DictationTarget(
            appName: "Notes", textBeforeCursor: "Please check ", textAfterCursor: " before the call.")
        let result = await tidier(model).tidy("the fills from tuesday", for: target)
        let request = try #require(model.requests.first)
        #expect(request.userText.contains("<before_cursor>Please check </before_cursor>"))
        #expect(request.userText.contains("<after_cursor> before the call.</after_cursor>"))
        #expect(result.text == "the fills from Tuesday")
    }

    @Test func textIsSpacedAgainstTheWordsEitherSideOfTheCursor() {
        func fitted(_ text: String, _ before: String?, _ after: String?) -> String {
            DictationTidier.fitted(text, into: DictationTarget(textBeforeCursor: before, textAfterCursor: after))
        }
        #expect(fitted("the fills", "Please check", "before the call") == " the fills ")
        #expect(fitted("the fills", "Please check ", " before") == "the fills")
        #expect(fitted("fills", "(", ")") == "fills")
        #expect(fitted("Hello.", nil, nil) == "Hello.")
        #expect(fitted("Hello.", "", "") == "Hello.")
        #expect(fitted("", "word", "word") == "")
    }

    @Test func theTimeLimitGrowsWithTheDictation() {
        #expect(
            tidier(nil).timeLimit(for: "one two")
                < tidier(nil).timeLimit(for: String(repeating: "word ", count: 300)))
    }

    @Test func aRequestThatHangsIsWorthSendingAgain() {
        let request = DictationTidier.request(
            heard: "ok", target: DictationTarget(), settings: DictationSettings(), aboutMe: "")
        #expect(request.isUrgent)
    }

    @Test func theInstructionsAreReadFromTheCache() {
        let request = DictationTidier.request(
            heard: "ok", target: DictationTarget(), settings: DictationSettings(), aboutMe: "")
        #expect(request.cacheSystem)
    }

    @Test(arguments: ["Warp", "cmux", "Terminal"])
    func whatIsSaidToAnAgentIsWrittenUpAsAPrompt(app: String) async throws {
        let model = ScriptedLanguageModel(answer: "Run the tests again.")
        let result = await tidier(model, vocabulary: ["Pelican"])
            .tidy("um run the tests again", for: DictationTarget(appName: app))
        let request = try #require(model.requests.first)
        #expect(request.system.hasPrefix("You turn dictation into a prompt for an AI agent."))
        #expect(!request.system.contains("An email gets its greeting"))
        #expect(request.system.contains("spell it exactly like this: Pelican."))
        #expect(request.system.contains("<about_speaker>\nI'm Charlie.\n</about_speaker>"))
        #expect(request.userText.contains("App: \(app)"))
        #expect(result.text == "Run the tests again.")
    }

    @Test func everywhereElseTheWordsAreTextToType() async throws {
        for target in [outlook, DictationTarget(), DictationTarget(windowTitle: "Terminal")] {
            let model = ScriptedLanguageModel(answer: "Run the tests again.")
            _ = await tidier(model).tidy("um run the tests again", for: target)
            let request = try #require(model.requests.first)
            #expect(request.system.hasPrefix("You turn dictation into the text the speaker meant to type."))
            #expect(!request.system.contains("AI agent"))
        }
    }

    @Test func promptAppsGoByNameOrBundleIDInAnyCase() {
        var settings = DictationSettings()
        settings.promptApps = ["claude", "com.mitchellh.ghostty"]
        #expect(settings.isPrompt(for: DictationTarget(appName: "Claude", bundleID: "com.anthropic.claudefordesktop")))
        #expect(settings.isPrompt(for: DictationTarget(appName: "Ghostty", bundleID: "com.mitchellh.ghostty")))
        #expect(!settings.isPrompt(for: DictationTarget(appName: "Claude Notes")))
        #expect(!settings.isPrompt(for: DictationTarget(appName: "Warp")))
        settings.promptApps = []
        #expect(!settings.isPrompt(for: DictationTarget(appName: "Warp")))
    }

    @Test func withNoTimeLeftNothingIsAsked() async {
        let model = ScriptedLanguageModel(answer: "Hello there.")
        let result = await tidier(model).tidy("um hello there", for: outlook, within: .zero)
        #expect(result.text == "um hello there")
        #expect(result.problem == DictationTidierError.tooSlow.description)
        #expect(model.requests.isEmpty)
    }

    @Test func aReplyThatRanOutOfTimeStillCostWhatTheModelRead() async {
        let model = ScriptedLanguageModel(
            answer: "Hello there.", firstTokenDelay: .zero, tokenInterval: .seconds(5),
            usage: TokenUsage(inputTokens: 900, outputTokens: 4))
        let result = await tidier(model).tidy("um hello there", for: outlook, within: .milliseconds(300))
        #expect(result.problem == DictationTidierError.tooSlow.description)
        #expect(result.usage == TokenUsage(inputTokens: 900))
    }
}

struct TidyAheadTests {
    private let outlook = DictationTarget(appName: "Microsoft Outlook", windowTitle: "Re: FIX drops")
    private let usage = TokenUsage(inputTokens: 900, outputTokens: 4)

    private func ahead(_ model: ScriptedLanguageModel) -> TidyAhead {
        TidyAhead(tidier: .unhurried(model))
    }

    /// A model that answers the first word at once and then takes its time, so a request
    /// can be abandoned after the model has read it.
    private func slowModel() -> ScriptedLanguageModel {
        ScriptedLanguageModel(
            answer: "Hello there, Sam.", firstTokenDelay: .zero, tokenInterval: .seconds(5), usage: usage)
    }

    @Test func textTidiedAtThePauseIsTypedAtTheStop() async {
        let model = ScriptedLanguageModel(answer: "Hello there.", usage: usage)
        let ahead = ahead(model)
        await ahead.paused(heard: "um hello there", target: outlook)
        let tidied = await ahead.tidied("um hello there", for: outlook)
        #expect(tidied.result == DictationTidier.Result(text: "Hello there.", usage: usage))
        guard case .used = tidied.outcome else {
            Issue.record("expected the early text to be used, got \(tidied.outcome)")
            return
        }
        #expect(model.requests.count == 1)
    }

    @Test func aCommaOrACapitalHeardDifferentlyIsStillTheSameWords() async {
        let model = ScriptedLanguageModel(answer: "Hello there, Sam.")
        let ahead = ahead(model)
        await ahead.paused(heard: "Hello there, sam", target: outlook)
        _ = await ahead.tidied("hello there Sam.", for: outlook)
        #expect(model.requests.count == 1)
        #expect(TidyAhead.sameWords("We scaled out. It's fine", "we scaled out, it's fine."))
        #expect(!TidyAhead.sameWords("at 240", "at 2.40"))
        #expect(!TidyAhead.sameWords("numbers today", "numbers to day"))
        #expect(!TidyAhead.sameWords("its fine", "it's fine"))
        #expect(!TidyAhead.sameWords("up 50%", "up 50"))
        #expect(!TidyAhead.sameWords(".", ""))
    }

    @Test func otherWordsAtTheStopAreTidiedAfreshAndTheEarlyTryIsPaidFor() async {
        let model = slowModel()
        let ahead = ahead(model)
        await ahead.paused(heard: "hello there", target: outlook)
        #expect(await eventually { model.startedCount == 1 })
        let stopping = Task { await ahead.tidied("hello there sam", for: outlook) }
        #expect(await eventually { model.startedCount == 2 })
        #expect(model.requests.last?.userText.hasSuffix("<transcript>\nhello there sam\n</transcript>") == true)
        #expect(await eventually { model.cancelledCount == 1 })
        stopping.cancel()
        let tidied = await stopping.value
        #expect(tidied.outcome == .differentWords)
        // Both requests were read by the model, and neither got to its last word.
        #expect(tidied.result.usage == TokenUsage(inputTokens: 1800))
    }

    @Test func aCursorThatMovedIsTidiedAfresh() async {
        let model = ScriptedLanguageModel(answer: "Hello there.")
        let ahead = ahead(model)
        await ahead.paused(heard: "hello there", target: outlook)
        let tidied = await ahead.tidied("hello there", for: DictationTarget(appName: "Notes"))
        #expect(tidied.outcome == .differentTarget)
        #expect(tidied.result.text == "Hello there.")
        #expect(model.requests.contains { $0.userText.contains("App: Notes") })
    }

    @Test func aTerminalRedrawingItselfIsTheSamePlace() async {
        let model = ScriptedLanguageModel(answer: "Run the tests.")
        let ahead = ahead(model)
        func terminal(title: String, spinner: String) -> DictationTarget {
            let prompt = "\(spinner) Working on it (12 s)\n" + String(repeating: "-", count: 60) + "\n> "
            return DictationTarget(
                appName: "Terminal", windowTitle: title, textBeforeCursor: prompt, textAfterCursor: "\n")
        }
        await ahead.paused(heard: "run the tests", target: terminal(title: "✳ Build", spinner: "*"))
        let typed = await ahead.tidied("run the tests", for: terminal(title: "✶ Build (2)", spinner: "+"))
        guard case .used = typed.outcome else {
            Issue.record("Not used: \(typed.outcome)")
            return
        }
    }

    @Test func textBesideTheCursorTellsOnePlaceFromAnother() {
        func place(
            _ before: String?, _ after: String? = nil, app: String = "Slack", window: String = "general"
        ) -> DictationTarget {
            DictationTarget(appName: app, windowTitle: window, textBeforeCursor: before, textAfterCursor: after)
        }
        #expect(place("Hi Isla, ").isSamePlace(as: place("Hi Isla, ")))
        #expect(!place("Hi Isla, ").isSamePlace(as: place("Hi Tom, ")))
        #expect(!place("Hi Isla, ").isSamePlace(as: place("Hi Isla, ", app: "Mail")))
        #expect(!place("Hi Isla, ", "see you").isSamePlace(as: place("Hi Isla, ", "thanks")))
        // An empty message box looks the same in every channel but for the window's title.
        #expect(place("").isSamePlace(as: place(nil, window: "general (3)")))
        #expect(!place("").isSamePlace(as: place("", window: "random")))
    }

    @Test func carryingOnAbandonsWhatWasHeardAtThePause() async {
        let model = slowModel()
        let ahead = ahead(model)
        await ahead.paused(heard: "hello there", target: outlook)
        #expect(await eventually { model.startedCount == 1 })
        await ahead.resumed()
        #expect(await eventually { model.cancelledCount == 1 })
        await ahead.paused(heard: "hello there sam", target: outlook)
        #expect(await eventually { model.startedCount == 2 })
        await ahead.cancel()
        #expect(await eventually { model.cancelledCount == 2 })
    }

    @Test func theSameWordsAtASecondPauseAreNotTidiedTwice() async {
        let model = ScriptedLanguageModel(answer: "Hello there.")
        let ahead = ahead(model)
        await ahead.paused(heard: "hello there", target: outlook)
        await ahead.paused(heard: "Hello there.", target: outlook)
        let tidied = await ahead.tidied("hello there", for: outlook)
        #expect(tidied.result.text == "Hello there.")
        #expect(model.requests.count == 1)
    }

    @Test func anEarlyTryThatFailedIsTidiedAgain() async {
        struct Offline: Error {}
        let tries = Mutex(0)
        let model = ScriptedLanguageModel { _ in
            let attempt = tries.withLock { tries in
                tries += 1
                return tries
            }
            if attempt == 1 {
                throw Offline()
            }
            return "Hello there."
        }
        let ahead = ahead(model)
        await ahead.paused(heard: "hello there", target: outlook)
        let tidied = await ahead.tidied("hello there", for: outlook)
        #expect(tidied.outcome == .failed)
        #expect(tidied.result.text == "Hello there.")
        #expect(tidied.result.problem == nil)
    }

    @Test func anEarlyTryThatFailedOnceTheTimeWasUpIsNotTidiedAgain() async {
        struct Offline: Error {}
        let model = ScriptedLanguageModel { _ in throw Offline() }
        let ahead = ahead(model)
        await ahead.paused(heard: "hello there", target: outlook)
        let tidied = await ahead.tidied("hello there", for: outlook, heardAt: ContinuousClock.now - .seconds(300))
        #expect(tidied.outcome == .failed)
        #expect(tidied.result.text == "hello there")
        #expect(tidied.result.problem == DictationTidierError.tooSlow.description)
        #expect(model.requests.count == 1)
    }

    @Test func pressEnterHeardAtAPauseIsLeftOutAsItIsAtTheStop() async throws {
        let model = ScriptedLanguageModel(answer: "Send it.")
        let ahead = ahead(model)
        await ahead.paused(heard: "send it, press enter.", target: outlook)
        let tidied = await ahead.tidied(PressEnter.split("Send it. Press enter").text, for: outlook)
        #expect(tidied.result.text == "Send it.")
        #expect(model.requests.count == 1)
        #expect(try #require(model.requests.first).userText.hasSuffix("<transcript>\nsend it\n</transcript>"))
    }

    @Test func withoutAPauseTheWordsAreTidiedAtTheStop() async {
        let model = ScriptedLanguageModel(answer: "Hello there.")
        let ahead = ahead(model)
        let tidied = await ahead.tidied("hello there", for: outlook)
        #expect(tidied.outcome == .notStarted)
        #expect(tidied.result.text == "Hello there.")
        // A pause reported late, by a transcription that was still running at the stop.
        await ahead.paused(heard: "hello there", target: outlook)
        #expect(model.requests.count == 1)
    }

    @Test func silenceAtAPauseAsksClaudeNothing() async {
        let model = ScriptedLanguageModel(answer: "unused")
        let ahead = ahead(model)
        await ahead.paused(heard: " ", target: outlook)
        #expect(model.requests.isEmpty)
    }
}

struct DictationRecorderTests {
    @Test func audioFromBeforeTheRecognizerIsReadyIsHeard() async throws {
        let recorder = DictationRecorder(
            source: StartingSource(chunks: 3), speech: CountingSpeech(openDelay: .milliseconds(100)))
        let levels = Collected<Double>()
        _ = try await recorder.start { levels.add($0) }
        let heard = await recorder.finish()
        #expect(heard == DictationRecorder.Heard(text: "chunk1 chunk2 chunk3"))
        #expect(levels.all.count == 3)
    }

    @Test func aRecognizerThatFailsKeepsWhatItHeardAndSaysWhy() async throws {
        let source = PushSource(speaker: .me, samples: Array(repeating: 100, count: AudioChunk.sampleRate))
        let recorder = DictationRecorder(source: source, speech: CountingSpeech(failAfter: 2))
        _ = try await recorder.start { _ in }
        source.play(until: 0.5)
        let heard = await recorder.finish()
        #expect(heard.text == "chunk1 chunk2")
        #expect(heard.problem != nil)
    }

    @Test func aRecognizerThatCannotOpenStopsTheMicrophone() async throws {
        let source = FakeSource(.me)
        let recorder = DictationRecorder(source: source, speech: CountingSpeech(opens: false))
        await #expect(throws: CountingSpeech.Failure.self) {
            _ = try await recorder.start { _ in }
        }
        #expect(source.stops == 1)
    }

    /// 16 kHz audio made of stretches that are loud like speech (true) or silent.
    private func audio(_ stretches: (isLoud: Bool, seconds: Double)...) -> [Int16] {
        stretches.flatMap { stretch in
            [Int16](repeating: stretch.isLoud ? 3000 : 0, count: Int(stretch.seconds * Double(AudioChunk.sampleRate)))
        }
    }

    @Test func aPauseReportsTheWordsSoFar() async throws {
        let source = PushSource(speaker: .me, samples: audio((true, 1), (false, 1)))
        let recorder = DictationRecorder(source: source, speech: EarlySpeech())
        let pauses = Collected<String>()
        _ = try await recorder.start(onLevel: { _ in }, onPause: { pauses.add($0) })
        source.play(until: 1.0)
        source.play(until: 1.1)
        #expect(await eventually { pauses.all == ["1.1 s"] })
        source.play(until: 1.6)
        _ = await recorder.finish()
        // The same pause is not reported again while nothing more is said.
        #expect(pauses.all == ["1.1 s"])
    }

    /// A recorder that has heard a second of speech and reported the pause after it,
    /// with `then` still to come.
    private func recorderAtPause(
        speech: EarlySpeech = EarlySpeech(), then rest: [Int16]
    ) async throws -> (DictationRecorder, PushSource) {
        let source = PushSource(speaker: .me, samples: audio((true, 1)) + sound(10, seconds: 0.1) + rest)
        let recorder = DictationRecorder(source: source, speech: speech)
        let pauses = Collected<String>()
        _ = try await recorder.start(onLevel: { _ in }, onPause: { pauses.add($0) })
        source.play(until: 1.1)
        #expect(await eventually { pauses.all == ["1.1 s"] })
        return (recorder, source)
    }

    private func sound(_ amplitude: Int16, seconds: Double) -> [Int16] {
        [Int16](repeating: amplitude, count: Int(seconds * Double(AudioChunk.sampleRate)))
    }

    @Test func aStopWithOnlyQuietSinceThePauseUsesItsWords() async throws {
        let (recorder, source) = try await recorderAtPause(then: sound(10, seconds: 1))
        source.play(until: 1.6)
        #expect(await recorder.finish() == DictationRecorder.Heard(text: "1.1 s"))
        #expect(abs(try #require(await recorder.secondsAfterLastWord) - 0.6) < 0.001)
    }

    @Test func theClickOfTheStopKeyIsNotAWord() async throws {
        let click = sound(10, seconds: 0.3) + sound(2000, seconds: 0.04) + sound(10, seconds: 1)
        let (recorder, source) = try await recorderAtPause(then: click)
        source.play(until: 1.6)
        #expect(await recorder.finish().text == "1.1 s")
    }

    @Test func aWordTooSoftToCountAsSpeechIsStillHeardAtTheStop() async throws {
        // -55 dBFS: under the speech threshold and what it calls audible, in a room at -70.
        let soft = sound(10, seconds: 0.3) + sound(58, seconds: 0.2) + sound(10, seconds: 1)
        let (recorder, source) = try await recorderAtPause(then: soft)
        source.play(until: 1.8)
        #expect(await recorder.finish().text == "1.8 s")
    }

    @Test func aStopWhileThePauseIsBeingTranscribedWaitsForThat() async throws {
        let source = PushSource(speaker: .me, samples: audio((true, 1), (false, 1)))
        let speech = EarlySpeech(answersWhenTold: true)
        let recorder = DictationRecorder(source: source, speech: speech)
        _ = try await recorder.start(onLevel: { _ in }, onPause: { _ in })
        source.play(until: 1.1)
        #expect(await eventually { speech.asked.all == ["1.1 s"] })
        source.play(until: 1.2)
        async let heard = recorder.finish()
        speech.answer()
        #expect(await heard.text == "1.1 s")
    }

    @Test func aRecognizerThatFailsAtTheStopKeepsThePausesWords() async throws {
        let (recorder, source) = try await recorderAtPause(
            speech: EarlySpeech(failsAtTheEnd: true), then: audio((true, 0.5)))
        source.play(until: 1.6)
        let heard = await recorder.finish()
        #expect(heard.text == "1.1 s")
        #expect(heard.problem != nil)
    }

    @Test func nothingSaidAfterTheStopIsHeardWhileTheRecognizerOpens() async throws {
        let source = PushSource(speaker: .me, samples: sound(100, seconds: 1))
        let recorder = DictationRecorder(source: source, speech: CountingSpeech(openDelay: .milliseconds(100)))
        async let starting = recorder.start { _ in }
        #expect(await eventually { source.isStarted })
        source.play(until: 0.2)
        await recorder.stopListening()
        source.play(until: 0.5)
        _ = try await starting
        #expect(await recorder.finish().text == "chunk1 chunk2")
    }

    @Test func aMicrophoneStillOpeningAtTheStopIsClosedOnceItHasOpened() async throws {
        let source = FakeSource(.me, startDelay: .milliseconds(50))
        let recorder = DictationRecorder(source: source, speech: CountingSpeech())
        async let starting = recorder.start { _ in }
        #expect(await eventually { source.starts == 1 })
        await recorder.stopListening()
        _ = try await starting
        #expect(source.stops == 2)
    }

    @Test func theMicrophonesFirstSoundIsTimedPastTheSilenceBeforeIt() async throws {
        let source = PushSource(speaker: .me, samples: audio((false, 0.2)) + sound(10, seconds: 0.5))
        let recorder = DictationRecorder(source: source, speech: CountingSpeech())
        _ = try await recorder.start { _ in }
        source.play(until: 0.5)
        _ = await recorder.finish()
        #expect(await recorder.firstSoundAt == source.capturedAt(0.2))
        #expect(await recorder.secondsAfterLastWord == nil)
    }

    @Test func wordsSaidWhileThePauseIsBeingTranscribedAreNotLeftOut() async throws {
        let source = PushSource(speaker: .me, samples: audio((true, 1), (false, 0.2), (true, 1), (false, 1)))
        let speech = EarlySpeech(answersWhenTold: true)
        let recorder = DictationRecorder(source: source, speech: speech)
        let pauses = Collected<String>()
        let speechStarts = Collected<Bool>()
        _ = try await recorder.start(
            onLevel: { _ in }, onPause: { pauses.add($0) }, onSpeech: { speechStarts.add(true) })
        source.play(until: 1.1)
        #expect(await eventually { speech.asked.all == ["1.1 s"] })
        source.play(until: 2.2)
        // Once when the dictation began, and once after the pause.
        #expect(await eventually { speechStarts.all.count == 2 })
        speech.answer()
        #expect(await eventually { speech.answered.all == ["1.1 s"] })
        source.play(until: 2.3)
        speech.answer()
        #expect(await eventually { pauses.all == ["2.3 s"] })
        _ = await recorder.finish()
    }

    @Test func aClickDuringThePauseOnlyDelaysIt() async throws {
        let source = PushSource(
            speaker: .me, samples: audio((true, 1), (false, 0.14), (true, 0.02), (false, 1)))
        let speech = EarlySpeech(answersWhenTold: true)
        let recorder = DictationRecorder(source: source, speech: speech)
        let pauses = Collected<String>()
        let speechStarts = Collected<Bool>()
        _ = try await recorder.start(
            onLevel: { _ in }, onPause: { pauses.add($0) }, onSpeech: { speechStarts.add(true) })
        source.play(until: 1.1)
        #expect(await eventually { speech.asked.all == ["1.1 s"] })
        source.play(until: 1.3)
        // The recorder takes a chunk once it has dealt with the one before, the click's.
        #expect(await eventually { speech.chunks.all.count == 13 })
        speech.answer()
        #expect(await eventually { speech.answered.all == ["1.1 s"] })
        source.play(until: 1.6)
        speech.answer()
        #expect(await eventually { pauses.all.count == 1 })
        #expect(pauses.all != ["1.1 s"])
        // The click is not speech: only the dictation's first words were.
        #expect(speechStarts.all.count == 1)
        _ = await recorder.finish()
    }

    @Test func aLongDictationIsOnlyTranscribedAtTheEnd() async throws {
        let source = PushSource(
            speaker: .me, samples: audio((true, DictationRecorder.longestHeardEarly), (false, 1)))
        let speech = EarlySpeech()
        let recorder = DictationRecorder(source: source, speech: speech)
        _ = try await recorder.start(onLevel: { _ in }, onPause: { _ in })
        source.play(until: DictationRecorder.longestHeardEarly + 1)
        #expect(await recorder.finish().text == "121.0 s")
        #expect(speech.asked.all.isEmpty)
    }

    @Test func nothingIsTranscribedEarlyWithNobodyToTell() async throws {
        let source = PushSource(speaker: .me, samples: audio((true, 1), (false, 1)))
        let speech = EarlySpeech()
        let recorder = DictationRecorder(source: source, speech: speech)
        _ = try await recorder.start { _ in }
        source.play(until: 2)
        #expect(await recorder.finish().text == "2.0 s")
        #expect(speech.asked.all.isEmpty)
    }
}

struct FallbackSpeechToTextTests {
    @Test func usesThePrimaryWhenItOpens() async throws {
        let fallbacks = Collected<String>()
        let speech = FallbackSpeechToText(primary: CountingSpeech(), fallback: CountingSpeech(opens: false)) {
            fallbacks.add(ErrorText.describe($0))
        }
        _ = try await speech.openStream(for: .me)
        #expect(fallbacks.all.isEmpty)
    }

    @Test func usesTheFallbackWhenThePrimaryCannotOpenAndSaysWhy() async throws {
        let fallbacks = Collected<String>()
        let speech = FallbackSpeechToText(primary: CountingSpeech(opens: false), fallback: CountingSpeech()) {
            fallbacks.add(ErrorText.describe($0))
        }
        let stream = try await speech.openStream(for: .me)
        try await stream.send(AudioChunk(speaker: .me, samples: [1], capturedAt: .now))
        await stream.finish()
        #expect(try await stream.events.collect().map(\.text) == ["chu", "chunk1"])
        #expect(fallbacks.all.count == 1)
    }
}

/// A microphone whose first audio arrives as it starts, before the recognizer is open.
private final class StartingSource: AudioCaptureSource, Sendable {
    let chunks: Int

    init(chunks: Int) {
        self.chunks = chunks
    }

    func start(onChunk: @escaping @Sendable (AudioChunk) -> Void) async throws -> ChannelInfo {
        for _ in 0..<chunks {
            onChunk(AudioChunk(speaker: .me, samples: Array(repeating: 100, count: 1600), capturedAt: .now))
        }
        return ChannelInfo(speaker: .me, backend: "test", device: "test", nativeFormat: "16 kHz")
    }

    func stop() {}
}

/// A recognizer that can say what it has heard so far: the length of the audio, as
/// "1.5 s". With `answersWhenTold` each answer waits for the test's `answer()`, as a
/// transcription takes time and more audio arrives meanwhile.
private final class EarlySpeech: SpeechToTextProvider, Sendable {
    let displayName = "early"
    let answersWhenTold: Bool
    let failsAtTheEnd: Bool
    /// What had been heard each time the stream was asked, and each time it answered.
    let asked = Collected<String>()
    let answered = Collected<String>()
    /// The length of each chunk the stream was sent.
    let chunks = Collected<Int>()
    fileprivate let tellings: AsyncStream<Void>
    private let teller: AsyncStream<Void>.Continuation

    init(answersWhenTold: Bool = false, failsAtTheEnd: Bool = false) {
        self.answersWhenTold = answersWhenTold
        self.failsAtTheEnd = failsAtTheEnd
        (tellings, teller) = AsyncStream<Void>.makeStream()
    }

    func answer() {
        teller.yield()
    }

    func openStream(for speaker: Speaker) async throws -> any SpeechStream {
        EarlyStream(speech: self)
    }
}

private final class EarlyStream: EarlySpeechStream, Sendable {
    let events: AsyncThrowingStream<SpeechEvent, any Error>
    private let output: AsyncThrowingStream<SpeechEvent, any Error>.Continuation
    private let speech: EarlySpeech
    private let samples = Mutex(0)

    init(speech: EarlySpeech) {
        (events, output) = AsyncThrowingStream<SpeechEvent, any Error>.makeStream()
        self.speech = speech
    }

    private var heard: String {
        String(format: "%.1f s", Double(samples.withLock { $0 }) / Double(AudioChunk.sampleRate))
    }

    func send(_ chunk: AudioChunk) async throws {
        samples.withLock { $0 += chunk.samples.count }
        speech.chunks.add(chunk.samples.count)
    }

    func heardSoFar() async throws -> String {
        let heard = heard
        speech.asked.add(heard)
        if speech.answersWhenTold {
            for await _ in speech.tellings {
                break
            }
        }
        speech.answered.add(heard)
        return heard
    }

    func finish() async {
        if speech.failsAtTheEnd {
            output.finish(throwing: CountingSpeech.Failure())
            return
        }
        output.yield(SpeechEvent(kind: .final, text: heard))
        output.finish()
    }
}

/// Recognises each chunk as one word, "chunk1", "chunk2" and so on.
private struct CountingSpeech: SpeechToTextProvider {
    struct Failure: Error {}

    var openDelay: Duration = .zero
    var opens = true
    var failAfter: Int?
    let displayName = "counting"

    func openStream(for speaker: Speaker) async throws -> any SpeechStream {
        try await Task.sleep(for: openDelay)
        guard opens else {
            throw Failure()
        }
        return CountingStream(failAfter: failAfter)
    }
}

private final class CountingStream: SpeechStream, Sendable {
    let events: AsyncThrowingStream<SpeechEvent, any Error>
    private let output: AsyncThrowingStream<SpeechEvent, any Error>.Continuation
    private let failAfter: Int?
    private let count = Mutex(0)

    init(failAfter: Int?) {
        (events, output) = AsyncThrowingStream<SpeechEvent, any Error>.makeStream()
        self.failAfter = failAfter
    }

    func send(_ chunk: AudioChunk) async throws {
        let count = count.withLock { count in
            count += 1
            return count
        }
        if let failAfter, count > failAfter {
            output.finish(throwing: CountingSpeech.Failure())
            throw CountingSpeech.Failure()
        }
        output.yield(SpeechEvent(kind: .interim, text: "chu"))
        output.yield(SpeechEvent(kind: .final, text: "chunk\(count)"))
    }

    func finish() async {
        output.finish()
    }
}

struct DictationTimingsTests {
    @Test func readsAsOneLineOfTheLog() {
        let timings = DictationTimings(
            microphone: .milliseconds(180), secondsAfterLastWord: 0.45, settled: .milliseconds(90),
            typed: .milliseconds(640), outcome: .used(lead: .milliseconds(310)))
        #expect(
            timings.description
                == "settled 90 ms, typed 640 ms after stop, tidied 310 ms ahead, stopped 450 ms after the last word, microphone open in 180 ms"
        )
    }

    @Test func leavesOutWhatNeverHappened() {
        let timings = DictationTimings(
            microphone: nil, secondsAfterLastWord: nil, settled: .zero, typed: .zero, outcome: .notStarted)
        #expect(timings.description == "settled 0 ms, typed 0 ms after stop, not tidied ahead")
    }
}
