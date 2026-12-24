import Foundation

/// A made-up call with Kestrelmoor Markets, turn by turn, and the answers asked for in it.
public enum SampleCall {
    private static let script = """
        Them: Hi, it's Hannah at Kestrelmoor Markets. We've had a flood of complaints since the US open.
        Me: Hi Hannah, go ahead.
        Them: From half two, copy trades were reaching our followers late, some by thirty seconds. What happened?
        Me: We saw it too. Volume at the open hit six times normal, and that backed up our follower order queue.
        Them: Is it fixed now?
        Me: Yes, we scaled out the workers at two forty. Delays have been under a second since.
        Them: Will it happen again tomorrow? Our desk can't take another afternoon like this one.
        Me: We're adding extra workers before the open, so it shouldn't. I'll watch it myself for the first half hour.
        Them: OK. Can you walk me through what actually backed up? I have to explain it to people who will ask.
        Me: Sure. When a lead trader places an order, we copy it to each follower. Those copies wait in a queue, \
        and at the open the queue filled faster than we could empty it.
        Them: So nothing was lost, it was all just late?
        Me: Nothing was lost. Every trade was copied in the end, in the right order.
        Them: Good, that's the first thing they'll ask. And the second is money.
        Me: You mean the fills.
        Them: Yes. Which of our accounts were affected, and by how much? Compliance want numbers today.
        Me: I don't have the account list to hand. I'll pull it and send it over this afternoon.
        Them: With the time of each fill, please, not just the account.
        Me: Time, account and the price difference. You'll have all three.
        Them: And will you cover the slippage on the late fills?
        Me: That's not my call, I'm afraid. I'll check with client services and come back to you.
        Them: When do you think you'll hear?
        Me: I'll ask them today. I don't want to give you a time I can't keep.
        Them: Fair enough. Is there a reference I can quote on our side?
        Me: Yes, it's INC-4471. The incident report goes out within five working days.
        Them: INC-4471, five working days. Will the report say what you've changed, or only what went wrong?
        Me: Both. What happened, why the alert came late, and what stops it happening again.
        Them: The alert came late?
        Me: By about four minutes. It watches the length of the queue, and it should watch how long an order waits.
        Them: Thank you for telling me that. Most people wouldn't have.
        Me: Better you hear it from me. We're changing that alert this week.
        Them: Right. I'll forward the complaints with account numbers so you can match them up.
        Me: Please do. Send them to me directly and I'll add them to the incident.
        Them: Last one. If it does start again tomorrow, who do I ring?
        Me: Me first. I'll put my number and the on-call number in the follow-up email.
        Them: Perfect. Thanks for being straight with me. Speak tomorrow.
        Me: Speak tomorrow, Hannah.
        """

    public static let turns: [Turn] = {
        var turns: [Turn] = []
        var clock = 1.2
        for (index, line) in script.split(separator: "\n").enumerated() {
            let speaker: Speaker = line.hasPrefix("Me: ") ? .me : .them
            let text = String(line.drop { $0 != " " }.dropFirst())
            let words = text.split(separator: " ").count
            let length = 0.6 + Double(words) / 2.4
            turns.append(Turn(id: index + 1, speaker: speaker, text: text, start: clock, end: clock + length))
            clock += length + 0.7 + Double(index % 4) * 1.6
        }
        return turns
    }()

    /// Seconds from the first word to the end.
    public static let length = (turns.last?.end ?? 0) + 6

    /// One of each kind, oldest first.
    static let answers: [AnswerRecord] = [
        answer(id: 1, .quick, at: 16, SampleAnswers.quick, firstWordMs: 820),
        answer(id: 2, .deep, at: 41, SampleAnswers.deep, firstWordMs: 1_940),
        answer(id: 3, .deep, screen: .plan, at: 88, SampleAnswers.plan, firstWordMs: 6_300),
        answer(id: 4, .deep, screen: .solution, at: 96, SampleAnswers.solution, firstWordMs: 9_100),
        answer(id: 5, .recap, at: 190, SampleAnswers.recap, firstWordMs: 1_600),
    ]

    static func model(for tier: AnswerTier) -> String {
        tier == .deep ? "claude-opus-5-6" : "claude-sonnet-5-6"
    }

    static func answer(
        id: Int, _ tier: AnswerTier = .quick, screen: ScreenAsk? = nil, at seconds: Double = 30,
        _ text: String = SampleAnswers.quick, firstWordMs: Double = 900
    ) -> AnswerRecord {
        var latency = AnswerLatency()
        latency.hotkeyToFirstToken = firstWordMs
        latency.hotkeyToDone = firstWordMs * 2.5
        return AnswerRecord(
            id: id, tier: tier, model: model(for: tier), askedAt: seconds,
            text: text, latency: latency, cost: 0.012, sawScreen: screen == nil ? nil : true, screenAsk: screen)
    }

    /// A call `seconds` in, with everything said so far, and Hannah still talking.
    public static func listening(for seconds: Double = length, turns count: Int = turns.count, now: Date = Date())
        -> CallViewState
    {
        var state = CallViewState()
        state.beginStarting()
        state.apply(.started(channels: []), now: now.addingTimeInterval(-seconds))
        if count > 0 {
            let interim = "And could you copy in our dealing desk, because they were the ones who"
            state.apply(
                .transcript(TranscriptSnapshot(turns: Array(turns.prefix(count)), interim: [.them: interim])), now: now)
            state.apply(.channelActivity(.them, isSpeaking: true), now: now)
        }
        return state
    }
}

extension CallViewState {
    /// Asks for an answer and has it get as far as `text`, finished or still being written.
    public mutating func sampleAnswer(
        _ id: Int, _ tier: AnswerTier, screen: ScreenAsk? = nil, text: String = "", finished: Bool = true,
        failed: String? = nil
    ) {
        let now = Date()
        apply(.answerStarted(id: id, tier: tier, model: SampleCall.model(for: tier), screen: screen), now: now)
        if !text.isEmpty {
            apply(.answerText(id: id, delta: text), now: now.addingTimeInterval(0.8))
        }
        if let failed {
            apply(.answerFailed(id: id, message: failed), now: now)
        } else if finished, !text.isEmpty {
            apply(.answerFinished(SampleCall.answer(id: id, tier, screen: screen, text)), now: now)
        }
    }
}
