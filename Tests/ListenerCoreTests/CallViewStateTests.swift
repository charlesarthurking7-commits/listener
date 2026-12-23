import Foundation
import Testing

@testable import ListenerCore

extension CallViewState {
    fileprivate var rows: [TranscriptRow] { settledRows + liveRows }
}

struct CallViewStateTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)
    private let channels = [
        ChannelInfo(speaker: .me, backend: "AVAudioEngine", device: "Headset", nativeFormat: "48 kHz"),
        ChannelInfo(speaker: .them, backend: "Core Audio process tap", device: "all system audio", nativeFormat: ""),
    ]

    @Test func startingAndListening() {
        var state = CallViewState()
        #expect(state.canStart && !state.canStop && !state.canAsk)

        state.beginStarting()
        #expect(state.phase == .starting)
        #expect(!state.canStart)

        state.apply(.started(channels: channels), now: start)
        #expect(state.phase == .listening)
        #expect(state.listeningSince == start)
        #expect(state.canStop && state.canAsk && !state.canStart)
    }

    @Test func failedStartGoesBackToIdleWithAnError() {
        var state = CallViewState()
        state.beginStarting()
        state.startFailed("Microphone access is denied.")
        #expect(state.phase == .idle)
        #expect(state.notices.map(\.message) == ["Microphone access is denied."])
        #expect(state.notices.first?.kind == .error)
    }

    @Test func rowsGroupConsecutiveTurnsBySpeaker() {
        var state = listening()
        state.apply(
            .transcript(
                TranscriptSnapshot(turns: [
                    Turn(id: 1, speaker: .them, text: "Hi, it's the dealing desk.", start: 1, end: 3),
                    Turn(id: 2, speaker: .them, text: "About the EURUSD fills.", start: 4, end: 6),
                    Turn(id: 3, speaker: .me, text: "Sure, go ahead.", start: 7, end: 8),
                ])), now: start)

        #expect(state.rows.map(\.id) == [.turn(1), .turn(2), .turn(3)])
        #expect(state.rows.map(\.showsSpeaker) == [true, false, true])
        #expect(state.rows.map(\.start) == [1, 4, 7])
        #expect(state.rows.allSatisfy { !$0.isInterim })
    }

    @Test func interimRowsFollowTheTurnsInTheOrderPeopleStartedSpeaking() {
        var state = listening()
        let turns = [Turn(id: 1, speaker: .me, text: "Hello.", start: 0, end: 1)]
        state.apply(.transcript(TranscriptSnapshot(turns: turns, interim: [.them: "we saw"])), now: start)
        state.apply(
            .transcript(TranscriptSnapshot(turns: turns, interim: [.them: "we saw a gap", .me: "right"])), now: start)

        #expect(state.rows.map(\.id) == [.turn(1), .interim(.them), .interim(.me)])
        #expect(state.rows.map(\.text) == ["Hello.", "we saw a gap", "right"])
        #expect(state.rows.map(\.isInterim) == [false, true, true])
        #expect(state.rows.map(\.showsSpeaker) == [true, true, true])

        state.apply(.transcript(TranscriptSnapshot(turns: turns, interim: [.them: "  ", .me: "right so"])), now: start)
        #expect(state.rows.map(\.id) == [.turn(1), .interim(.me)])
        #expect(state.rows.last?.showsSpeaker == false)
    }

    @Test func anAnswerAskedWithTheScreenSaysWhatFor() {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .quick, model: "claude-sonnet-5-6"), now: start)
        #expect(state.answer?.screen == nil)
        state.apply(.answerStarted(id: 2, tier: .deep, model: "claude-opus-5-6", screen: .plan), now: start)
        #expect(state.answer?.id == 2 && state.answer?.screen == .plan)
    }

    @Test func theSolutionIsWrittenBehindTheCardUntilItIsLookedAt() {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .deep, model: "opus", screen: .plan), now: start)
        state.apply(
            .answerFinished(AnswerRecord(id: 1, tier: .deep, model: "opus", askedAt: 4, text: "1. Join.")), now: start)
        state.apply(.answerStarted(id: 2, tier: .deep, model: "opus", screen: .solution), now: start)
        // The plan keeps the card while its solution is written.
        #expect(state.answer?.id == 1)
        #expect(state.waitingSolution?.id == 2 && state.waitingSolution?.status == .waiting)
        #expect(state.answerPosition == AnswerPosition(number: 1, count: 2))

        // A question takes the card as any answer does, and the solution carries on behind it.
        state.apply(.answerStarted(id: 3, tier: .quick, model: "sonnet", screen: .question), now: start)
        state.apply(.answerText(id: 2, delta: "df = "), now: start)
        #expect(state.answer?.id == 3 && state.waitingSolution?.status == .streaming)
        state.apply(
            .answerFinished(AnswerRecord(id: 2, tier: .deep, model: "opus", askedAt: 9, text: "df = 1")), now: start)
        #expect(state.answer?.id == 3 && state.waitingSolution?.status == .finished)

        let shown = state.showWaitingSolution()
        #expect(shown && state.answer?.id == 2 && state.answer?.text == "df = 1")
        #expect(state.waitingSolution == nil)
    }

    @Test func aSolutionAskedForWithNothingOnTheCardTakesIt() {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .deep, model: "opus", screen: .solution), now: start)
        #expect(state.answer?.id == 1 && state.waitingSolution == nil)
    }

    @Test func steppingToTheWaitingSolutionCountsAsLookingAndAStoppedOneIsForgotten() {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .deep, model: "opus", screen: .plan), now: start)
        state.apply(.answerStarted(id: 2, tier: .deep, model: "opus", screen: .solution), now: start)
        state.stepAnswer(back: false)
        #expect(state.answer?.id == 2 && state.waitingSolution == nil)

        state.stepAnswer(back: true)
        state.apply(.answerStarted(id: 3, tier: .deep, model: "opus", screen: .solution), now: start)
        #expect(state.waitingSolution?.id == 3)
        state.apply(.answerFailed(id: 3, message: CallSession.cancelledMessage), now: start)
        #expect(state.waitingSolution == nil && state.answer?.id == 1)
    }

    @Test func theCallsPlanCanBeBroughtBackToTheCard() {
        var state = listening()
        let shownWithoutOne = state.showPlan()
        #expect(!shownWithoutOne)

        state.apply(.answerStarted(id: 1, tier: .deep, model: "opus", screen: .plan), now: start)
        // Still being written counts: a second press must not start it again.
        let shownWhileWritten = state.showPlan()
        #expect(shownWhileWritten && state.answer?.id == 1)
        state.apply(
            .answerFinished(AnswerRecord(id: 1, tier: .deep, model: "opus", askedAt: 4, text: "1. Join.")), now: start)
        state.apply(.answerStarted(id: 2, tier: .deep, model: "opus", screen: .solution), now: start)
        state.apply(.answerStarted(id: 3, tier: .quick, model: "sonnet", screen: .question), now: start)
        #expect(state.answer?.id == 3)

        let shown = state.showPlan()
        #expect(shown && state.answer?.id == 1 && state.answer?.text == "1. Join.")
        // Looking at the plan is not looking at the solution.
        #expect(state.waitingSolution?.id == 2)
    }

    @Test func aPlanWrittenBehindAnotherAnswerTakesTheCardWhenNothingIsOnIt() {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .deep, model: "opus", screen: .plan), now: start)
        state.apply(.answerStarted(id: 2, tier: .quick, model: "sonnet"), now: start)
        state.dismissAnswer()
        state.apply(.answerText(id: 1, delta: "1. Jo"), now: start)
        #expect(state.answer == nil)

        var plan = AnswerRecord(id: 1, tier: .deep, model: "opus", askedAt: 4, text: "1. Join.")
        plan.screenAsk = .plan
        var reading = state
        state.apply(.answerFinished(plan), now: start)
        state.apply(.answerStarted(id: 3, tier: .deep, model: "opus", screen: .solution), now: start)
        // The plan is what the solution goes by, so it comes first.
        #expect(state.answer?.id == 1 && state.waitingSolution?.id == 3)

        // An answer being read keeps the card.
        reading.stepAnswer(back: false)
        reading.apply(.answerFinished(plan), now: start)
        #expect(reading.answer?.id == 2)
    }

    @Test func aPlanThatFailsBehindAnotherAnswerSaysSo() {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .deep, model: "opus", screen: .plan), now: start)
        var onTheCard = state
        onTheCard.apply(.answerFailed(id: 1, message: "Overloaded."), now: start)
        #expect(onTheCard.answer?.status == .failed("Overloaded.") && onTheCard.notices.isEmpty)

        state.apply(.answerStarted(id: 2, tier: .quick, model: "sonnet"), now: start)
        var stopped = state
        state.apply(.answerFailed(id: 1, message: "Overloaded."), now: start)
        #expect(state.answer?.id == 2 && state.notices.map(\.message) == ["The plan failed. Overloaded."])
        stopped.apply(.answerFailed(id: 1, message: CallSession.cancelledMessage), now: start)
        #expect(stopped.notices.isEmpty)
    }

    @Test func aPlanThatWasCutShortOrFailedIsNotTheCallsPlan() {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .deep, model: "opus", screen: .plan), now: start)
        state.apply(.answerText(id: 1, delta: "1. Jo"), now: start)
        state.apply(.answerFailed(id: 1, message: CallSession.cancelledMessage), now: start)
        // Its words can still be stepped back to, but the session kept no plan.
        let shownCutShort = state.showPlan()
        #expect(state.answer?.id == 1 && !shownCutShort)

        state.apply(.answerStarted(id: 2, tier: .deep, model: "opus", screen: .plan), now: start)
        state.apply(.answerFailed(id: 2, message: "overloaded"), now: start)
        let shownFailed = state.showPlan()
        #expect(!shownFailed)

        // A new plan takes the place of the one before it.
        state.apply(.answerStarted(id: 3, tier: .deep, model: "opus", screen: .plan), now: start)
        state.apply(.answerFailed(id: 3, message: CallSession.cancelledMessage), now: start)
        state.apply(.answerStarted(id: 4, tier: .deep, model: "opus", screen: .plan), now: start)
        state.apply(.answerStarted(id: 5, tier: .quick, model: "sonnet"), now: start)
        let shownNewest = state.showPlan()
        #expect(shownNewest && state.answer?.id == 4)
    }

    @Test func pagesKeptForThePlanAreCountedUntilItTakesThemOrTheCallEnds() {
        var state = listening()
        #expect(state.keptPages == 0)
        state.apply(.pagesKept(1), now: start)
        state.apply(.pagesKept(2), now: start)
        #expect(state.keptPages == 2)
        state.apply(.pagesKept(0), now: start)
        #expect(state.keptPages == 0)

        state.apply(.pagesKept(1), now: start)
        state.apply(.stopped(directory: nil), now: start)
        #expect(state.keptPages == 0)
    }

    @Test func answerStreamsAndFinishesWithTheSessionsNumbers() {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .quick, model: "claude-haiku-5-5"), now: start)
        #expect(state.answer?.status == .waiting)
        #expect(state.answer?.isActive == true)

        state.apply(.answerText(id: 1, delta: "Ask them for"), now: start.addingTimeInterval(0.5))
        state.apply(.answerText(id: 1, delta: " the order ID."), now: start.addingTimeInterval(0.9))
        #expect(state.answer?.text == "Ask them for the order ID.")
        #expect(state.answer?.status == .streaming)
        #expect(state.answer?.firstTokenMs == 500)

        var record = AnswerRecord(
            id: 1, tier: .quick, model: "claude-haiku-5-5", askedAt: 12, text: "Ask them for the order ID.",
            cost: 0.0004)
        record.latency.hotkeyToFirstToken = 640
        state.apply(.answerFinished(record), now: start)
        #expect(state.answer?.status == .finished)
        #expect(state.answer?.firstTokenMs == 640)
        #expect(state.answer?.cost == 0.0004)
        #expect(state.lastLatencyMs == 640)
        #expect(state.dismissAnswer() == nil)
        #expect(state.answer == nil)
    }

    /// Three answers: the first finished, the second replaced part-way, the third finished.
    private func threeAnswers() -> CallViewState {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .quick, model: "sonnet"), now: start)
        state.apply(.answerText(id: 1, delta: "The solution."), now: start)
        state.apply(
            .answerFinished(AnswerRecord(id: 1, tier: .quick, model: "sonnet", askedAt: 4, text: "The solution.")),
            now: start)
        state.apply(.answerStarted(id: 2, tier: .deep, model: "opus"), now: start)
        state.apply(.answerText(id: 2, delta: "Half an"), now: start)
        state.apply(.answerFailed(id: 2, message: CallSession.cancelledMessage), now: start)
        state.apply(.answerStarted(id: 3, tier: .quick, model: "sonnet"), now: start)
        state.apply(.answerText(id: 3, delta: "A comment."), now: start)
        state.apply(
            .answerFinished(AnswerRecord(id: 3, tier: .quick, model: "sonnet", askedAt: 30, text: "A comment.")),
            now: start)
        return state
    }

    @Test func aNewAnswerTakesTheCardAndTheEarlierOnesCanBeSteppedBackTo() {
        var state = threeAnswers()
        #expect(state.answer?.id == 3)
        #expect(state.answerPosition == AnswerPosition(number: 3, count: 3))
        let movedPastTheLast = state.stepAnswer(back: false)
        #expect(!movedPastTheLast && state.answer?.id == 3)

        state.stepAnswer(back: true)
        // Replaced while it was being written: it keeps the words it got to.
        #expect(state.answer?.id == 2 && state.answer?.text == "Half an" && state.answer?.status == .finished)
        let moved = state.stepAnswer(back: true)
        #expect(moved && state.answer?.text == "The solution.")
        #expect(state.answerPosition == AnswerPosition(number: 1, count: 3))
        #expect(state.answerPosition?.hasEarlier == false && state.answerPosition?.hasLater == true)
        state.stepAnswer(back: true)
        #expect(state.answer?.id == 1)
        state.stepAnswer(back: false)
        #expect(state.answer?.id == 2)
    }

    @Test func aHiddenCardComesBackAtTheLatestAnswer() {
        var state = threeAnswers()
        state.stepAnswer(back: true)
        state.dismissAnswer()
        #expect(state.answer == nil && state.answerPosition == nil)
        state.stepAnswer(back: true)
        #expect(state.answer?.id == 3)

        var empty = listening()
        let moved = empty.stepAnswer(back: true)
        #expect(!moved && empty.answer == nil)
    }

    @Test func anAnswerBeingWrittenCarriesOnWhileAnEarlierOneIsShown() {
        var state = threeAnswers()
        state.apply(.answerStarted(id: 4, tier: .quick, model: "sonnet"), now: start)
        #expect(state.answer?.id == 4)
        state.stepAnswer(back: true)
        state.apply(.answerText(id: 4, delta: "Still "), now: start)
        state.apply(.answerText(id: 4, delta: "arriving."), now: start)
        #expect(state.answer?.id == 3)
        state.stepAnswer(back: false)
        #expect(state.answer?.text == "Still arriving." && state.answer?.status == .streaming)
    }

    @Test func anAnswerReplacedBeforeItsFirstWordIsForgotten() {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .quick, model: "sonnet"), now: start)
        state.apply(.answerFailed(id: 1, message: CallSession.cancelledMessage), now: start)
        state.apply(.answerStarted(id: 2, tier: .quick, model: "sonnet"), now: start)
        #expect(state.answerPosition == AnswerPosition(number: 1, count: 1))
        state.stepAnswer(back: true)
        #expect(state.answer?.id == 2)
    }

    @Test func eventsForAnOldAnswerAreIgnored() {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .quick, model: "haiku"), now: start)
        state.apply(.answerStarted(id: 2, tier: .deep, model: "sonnet"), now: start)
        state.apply(.answerText(id: 1, delta: "stale"), now: start)
        state.apply(.answerFailed(id: 1, message: "Cancelled"), now: start)
        #expect(state.answer?.id == 2)
        #expect(state.answer?.text == "")
        #expect(state.answer?.status == .waiting)
    }

    @Test func dismissingAStreamingAnswerReturnsItsIDForCancelling() {
        var state = listening()
        state.apply(.answerStarted(id: 4, tier: .deep, model: "sonnet"), now: start)
        state.apply(.answerText(id: 4, delta: "Partly"), now: start)
        #expect(state.dismissAnswer() == 4)
        state.apply(.answerFailed(id: 4, message: "Cancelled"), now: start)
        #expect(state.answer == nil)
    }

    @Test func failedAnswersShowTheError() {
        var state = listening()
        state.apply(.answerStarted(id: 1, tier: .quick, model: "haiku"), now: start)
        state.apply(.answerFailed(id: 1, message: "Anthropic API: overloaded"), now: start)
        #expect(state.answer?.status == .failed("Anthropic API: overloaded"))

        state.apply(.answerStarted(id: 2, tier: .quick, model: "haiku"), now: start)
        state.apply(
            .answerFinished(AnswerRecord(id: 2, tier: .quick, model: "haiku", askedAt: 0, error: "Timed out")),
            now: start)
        #expect(state.answer?.status == .failed("Timed out"))
        #expect(state.lastLatencyMs == nil)
    }

    @Test func warningsAreDeduplicatedAndCapped() {
        var state = listening()
        state.apply(.warning("Them is silent"), now: start)
        state.apply(.warning("Them is silent"), now: start)
        #expect(state.notices.count == 1)

        for index in 1...4 {
            state.apply(.warning("Warning \(index)"), now: start)
        }
        #expect(state.notices.map(\.message) == ["Warning 2", "Warning 3", "Warning 4"])
        #expect(Set(state.notices.map(\.id)).count == 3)

        let id = state.notices[0].id
        state.dismissNotice(id: id)
        #expect(state.notices.map(\.message) == ["Warning 3", "Warning 4"])
    }

    @Test func stoppingSummarisingAndSaving() {
        var state = listening()
        state.apply(.transcript(TranscriptSnapshot(turns: [], interim: [.me: "and"])), now: start)
        state.apply(.cost(CostSummary(speechCost: 0.12, modelCost: 0.01)), now: start)
        #expect(state.cost.total == 0.13)

        state.beginStopping()
        #expect(state.phase == .stopping)
        state.apply(.stopped(directory: "/s/2026-10-20 14.03.11"), now: start)
        state.apply(.summaryStarted, now: start)
        #expect(state.outcome?.writingSummary == true)
        state.apply(.summaryFinished(markdownFile: "/s/2026-10-20 14.03.11/summary.md"), now: start)

        #expect(state.phase == .finished)
        #expect(state.canStart)
        #expect(state.listeningSince == nil)
        #expect(state.rows.isEmpty)
        #expect(state.notices.isEmpty)
        #expect(
            state.outcome
                == CallOutcome(
                    directory: "/s/2026-10-20 14.03.11", summaryFile: "/s/2026-10-20 14.03.11/summary.md",
                    duration: 0, turnCount: 0, cost: 0.13))
    }

    @Test func theOutcomeHasTheCallsLengthTurnsAndCost() {
        var state = listening()
        let turns = [
            Turn(id: 1, speaker: .them, text: "Hello.", start: 0, end: 1),
            Turn(id: 2, speaker: .me, text: "Hi.", start: 2, end: 3),
        ]
        state.apply(.transcript(TranscriptSnapshot(turns: turns)), now: start)
        state.apply(.cost(CostSummary(speechCost: 0.1, modelCost: 0.02)), now: start)
        state.apply(.stopped(directory: "/s/call"), now: start.addingTimeInterval(725))

        #expect(state.outcome?.summaryFile == nil)
        #expect(state.outcome?.details == "12:05 · 2 turns · $0.12")
        #expect(state.rows.map(\.text) == ["Hello.", "Hi."])

        state.clearFinishedCall()
        #expect(state.phase == .idle && state.outcome == nil && state.rows.isEmpty)
    }

    @Test func aSummaryAfterStoppingReachesTheOutcome() {
        var state = listening()
        state.apply(.stopped(directory: "/s/call"), now: start)
        state.apply(.summaryStarted, now: start)
        #expect(state.phase == .finished && state.canStart)
        #expect(state.outcome?.writingSummary == true)
        state.apply(.cost(CostSummary(speechCost: 0.1, modelCost: 0.03)), now: start)
        state.apply(.summaryFinished(markdownFile: "/s/call/summary.md"), now: start)
        #expect(state.outcome?.summaryFile == "/s/call/summary.md")
        #expect(state.outcome?.writingSummary == false)
        // The summary's cost counts towards the call's.
        #expect(state.outcome?.cost == 0.13)
    }

    @Test func aFailedSummaryStopsShowingProgress() {
        var state = listening()
        state.apply(.stopped(directory: "/s/call"), now: start)
        state.apply(.summaryStarted, now: start)
        state.apply(.summaryFinished(markdownFile: nil), now: start)
        #expect(state.outcome?.writingSummary == false && state.outcome?.summaryFile == nil)
    }

    @Test func failedSaveIsAnError() {
        var state = listening()
        state.apply(.stopped(directory: nil), now: start)
        #expect(state.notices.last?.kind == .error)
        #expect(state.outcome == nil)
    }

    @Test func interimUpdatesLeaveTheSettledRowsAlone() {
        var state = listening()
        let turns = [Turn(id: 1, speaker: .them, text: "We saw a gap.", start: 0, end: 2)]
        state.apply(.transcript(TranscriptSnapshot(turns: turns, interim: [.them: "and"])), now: start)
        let settled = state.settledRows
        state.apply(.transcript(TranscriptSnapshot(turns: turns, interim: [.them: "and then"])), now: start)

        #expect(state.settledRows == settled)
        #expect(state.liveRows.map(\.text) == ["and then"])
        #expect(state.liveRows.first?.showsSpeaker == false)

        state.apply(.transcript(TranscriptSnapshot(turns: turns, interim: [.me: "right"])), now: start)
        #expect(state.liveRows.first?.showsSpeaker == true)
    }

    @Test func channelActivityIsUnknownUntilReported() {
        var state = listening()
        #expect(state.hearing == nil)
        state.apply(.channelActivity(.them, isSpeaking: true), now: start)
        state.apply(.channelActivity(.me, isSpeaking: true), now: start)
        state.apply(.channelActivity(.me, isSpeaking: false), now: start)
        #expect(state.hearing == [.them])
        state.apply(.channelActivity(.them, isSpeaking: false), now: start)
        #expect(state.hearing == [])

        state.apply(.stopped(directory: "/s/call"), now: start)
        #expect(state.hearing == nil)
    }

    @Test func captureEventsBecomeBanners() {
        var state = listening()
        state.apply(.restarted(.them, reason: .outputDeviceChanged))
        state.apply(.stoppedByUser(.them))
        state.apply(.rateCorrected(.them, from: 48_000, to: 24_000))
        #expect(state.notices.map(\.kind) == [.info, .warning, .info])
        #expect(state.notices[0].message == "Them: capture restarted (output device changed).")
    }

    @Test func eventsEndingWithoutAStopFinishTheCall() {
        var state = listening()
        state.eventsEnded()
        #expect(state.phase == .finished)
        #expect(state.notices.last?.message == "The call could not be saved.")

        var idle = CallViewState()
        idle.eventsEnded()
        #expect(idle.phase == .idle)
        #expect(idle.notices.isEmpty)
    }

    @Test func startingAgainClearsThePreviousCall() {
        var state = listening()
        state.apply(
            .transcript(TranscriptSnapshot(turns: [Turn(id: 1, speaker: .me, text: "x", start: 0, end: 1)])), now: start
        )
        state.apply(.stopped(directory: "/s/call"), now: start)
        state.beginStarting()
        #expect(state.rows.isEmpty)
        #expect(state.notices.isEmpty)
        #expect(state.outcome == nil)
        #expect(state.phase == .starting)
    }

    private func listening() -> CallViewState {
        var state = CallViewState()
        state.beginStarting()
        state.apply(.started(channels: channels), now: start)
        return state
    }
}
