import Foundation

/// One line of the transcript as the window shows it.
public struct TranscriptRow: Sendable, Equatable, Identifiable {
    public enum ID: Sendable, Hashable {
        case turn(Int)
        case interim(Speaker)
    }

    public let id: ID
    public let speaker: Speaker
    public let text: String
    /// Still being recognised; shown dimmer and replaced as words settle.
    public let isInterim: Bool
    /// False when the row above is the same speaker, so a run of rows shows the
    /// speaker's name once.
    public let showsSpeaker: Bool
    /// Session seconds the turn started at. Nil for interim text.
    public let start: Double?
}

/// Where the answer on screen stands among the call's answers, for "2/4" and the arrows
/// that step through them.
public struct AnswerPosition: Sendable, Equatable {
    /// Counted from 1.
    public var number: Int
    public var count: Int

    public var hasEarlier: Bool { number > 1 }
    public var hasLater: Bool { number < count }
}

/// A suggested answer: the one on screen, or an earlier one of the call kept to go back to.
public struct AnswerCard: Sendable, Equatable, Identifiable {
    public enum Status: Sendable, Equatable {
        /// Asked, no text yet.
        case waiting
        case streaming
        case finished
        case failed(String)
    }

    public let id: Int
    public let tier: AnswerTier
    public let model: String
    public let askedAt: Date
    public var text = ""
    public var status = Status.waiting
    /// Hotkey to first token. Measured locally while streaming, then replaced by the
    /// session's own figure when the answer finishes.
    public var firstTokenMs: Double?
    public var cost: Double?
    /// What an answer asked with the screen is for.
    public var screen: ScreenAsk?

    public var isActive: Bool { status == .waiting || status == .streaming }
}

public enum NoticeAction: Sendable, Equatable {
    case revealInFinder(path: String)
    case openFile(path: String)
    case openURL(String, title: String)
    /// A saved call's page in the main window, by its folder.
    case openCall(directory: String)
    /// An imported recording's page in the main window, by its folder.
    case openRecording(directory: String)

    public var title: String {
        switch self {
        case .revealInFinder: "Show in Finder"
        case .openFile: "Open"
        case .openURL(_, let title): title
        case .openCall: "Open Call"
        case .openRecording: "Open Recording"
        }
    }
}

/// How the last call ended, for the card that replaces the answer card after Stop.
public struct CallOutcome: Sendable, Equatable {
    /// Where the call was saved, or nil if saving failed.
    public var directory: String?
    public var summaryFile: String?
    /// The summary is being written. A new call can start meanwhile.
    public var writingSummary = false
    /// Seconds from the first audio to Stop.
    public var duration: Double?
    public var turnCount: Int
    public var cost: Double

    /// "12:05 · 48 turns · $0.12".
    public var details: String {
        var parts: [String] = []
        if let duration {
            parts.append(DisplayFormat.clock(duration))
        }
        parts.append(turnCount == 1 ? "1 turn" : "\(turnCount) turns")
        parts.append(DisplayFormat.cost(cost))
        return parts.joined(separator: " · ")
    }
}

/// A banner above the transcript.
public struct Notice: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case info
        case warning
        case error
    }

    public let id: Int
    public let kind: Kind
    public let message: String
    public let action: NoticeAction?
}

/// Banners, newest last. Adding one that is already showing does nothing, and
/// beyond `maximum` the oldest is pushed out.
public struct NoticeList: Sendable, Equatable {
    public static let maximum = 3

    public private(set) var items: [Notice] = []
    private var nextID = 1

    public init() {}

    public mutating func add(_ kind: Notice.Kind, _ message: String, action: NoticeAction? = nil) {
        if items.contains(where: { $0.kind == kind && $0.message == message }) {
            return
        }
        items.append(Notice(id: nextID, kind: kind, message: message, action: action))
        nextID += 1
        if items.count > Self.maximum {
            items.removeFirst(items.count - Self.maximum)
        }
    }

    public mutating func dismiss(id: Int) {
        items.removeAll { $0.id == id }
    }
}

/// Everything the window shows, rebuilt from the session's events. The window's
/// model owns one of these and forwards every SessionEvent to `apply(_:now:)`.
public struct CallViewState: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        /// Nothing running. Either no call yet, or the last start failed.
        case idle
        case starting
        case listening
        /// Capture has stopped; the last finals arrive and the session is saved.
        case stopping
        /// A call ended. Its transcript stays on screen until the next Start or New Call,
        /// and its summary may still be on the way.
        case finished
    }

    public private(set) var phase = Phase.idle
    public private(set) var listeningSince: Date?
    /// Turns that have settled. Only changes when a turn is added or its final text
    /// grows, so the window redraws the long part of the transcript rarely.
    public private(set) var settledRows: [TranscriptRow] = []
    /// What people are saying right now, after the settled rows. Changes many times a
    /// second while someone speaks.
    public private(set) var liveRows: [TranscriptRow] = []
    /// The call's answers that have something to show, oldest first. A new answer replaces
    /// the one on screen, not the one before it: that stays here to step back to.
    private var answers: [AnswerCard] = []
    /// Which of `answers` is on screen; nil when the card is hidden.
    private var shownAnswerID: Int?
    /// A solution written behind the card, until it has been looked at.
    private var waitingSolutionID: Int?
    /// The plan the call's screen answers go by, from when it is asked for.
    private var planID: Int?
    /// How many pages of a task are waiting for the next plan.
    public private(set) var keptPages = 0
    public private(set) var cost = CostSummary()
    /// Hotkey to first token of the last finished answer, in milliseconds.
    public private(set) var lastLatencyMs: Double?
    private var noticeList = NoticeList()
    public private(set) var summaryFile: String?
    /// Set when a call ends, until it is dismissed or the next call starts.
    public private(set) var outcome: CallOutcome?
    /// Which channels hear speech right now. Nil until the session reports channel
    /// activity, so the window can tell "silent" from "not known".
    public private(set) var hearing: Set<Speaker>?

    private var interimOrder: [Speaker] = []
    private var settledTurns: [Turn] = []

    public init() {}

    public var notices: [Notice] { noticeList.items }

    /// The answer on screen.
    public var answer: AnswerCard? {
        shownAnswerID.flatMap { id in answers.first { $0.id == id } }
    }

    /// The solution being written, or ready, behind the answer on the card. It takes a
    /// while and is asked for while its plan is being read, so it never takes the card.
    public var waitingSolution: AnswerCard? {
        waitingSolutionID.flatMap { id in answers.first { $0.id == id } }
    }

    public var answerPosition: AnswerPosition? {
        guard let index = answers.firstIndex(where: { $0.id == shownAnswerID }) else {
            return nil
        }
        return AnswerPosition(number: index + 1, count: answers.count)
    }

    public var isListening: Bool { phase == .listening }
    public var canStart: Bool { phase == .idle || phase == .finished }
    public var canStop: Bool { phase == .listening }
    public var canAsk: Bool { phase == .listening }

    /// The user pressed Start. Clears the previous call from the screen.
    public mutating func beginStarting() {
        self = CallViewState()
        phase = .starting
    }

    public mutating func startFailed(_ message: String) {
        phase = .idle
        listeningSince = nil
        addNotice(.error, message)
    }

    /// The user pressed Stop.
    public mutating func beginStopping() {
        if phase == .listening {
            phase = .stopping
        }
    }

    /// The event stream ended without `.stopped`, so the call was not saved.
    public mutating func eventsEnded(now: Date = Date()) {
        if phase == .listening || phase == .stopping {
            finish(directory: nil, now: now)
        }
    }

    /// Back to the start screen after a call. The last summary stays in the menu.
    public mutating func clearFinishedCall() {
        guard phase == .finished else {
            return
        }
        let summaryFile = summaryFile
        self = CallViewState()
        self.summaryFile = summaryFile
    }

    /// A channel started or stopped hearing speech.
    private mutating func channelActivity(_ speaker: Speaker, isSpeaking: Bool) {
        var hearing = self.hearing ?? []
        if isSpeaking {
            hearing.insert(speaker)
        } else {
            hearing.remove(speaker)
        }
        self.hearing = hearing
    }

    /// Hides the answer card. Returns the answer's ID if it was still streaming, so
    /// the caller can cancel the request. The answer can still be stepped back to.
    @discardableResult
    public mutating func dismissAnswer() -> Int? {
        defer { shownAnswerID = nil }
        return answer?.isActive == true ? answer?.id : nil
    }

    /// Shows the answer before the one on screen, or after it. With the card hidden,
    /// either brings back the latest. Returns whether the card changed.
    @discardableResult
    public mutating func stepAnswer(back: Bool) -> Bool {
        guard let index = answers.firstIndex(where: { $0.id == shownAnswerID }) else {
            return showAnswer(answers.last?.id)
        }
        let target = index + (back ? -1 : 1)
        return answers.indices.contains(target) && showAnswer(answers[target].id)
    }

    /// Puts the solution that was written behind the card onto it.
    @discardableResult
    public mutating func showWaitingSolution() -> Bool {
        showAnswer(waitingSolutionID)
    }

    /// Puts the call's plan back on the card. False when the call has none.
    @discardableResult
    public mutating func showPlan() -> Bool {
        showAnswer(planID)
    }

    private mutating func showAnswer(_ id: Int?) -> Bool {
        guard let id, answers.contains(where: { $0.id == id }) else {
            return false
        }
        shownAnswerID = id
        if id == waitingSolutionID {
            waitingSolutionID = nil
        }
        return true
    }

    public mutating func dismissNotice(id: Int) {
        noticeList.dismiss(id: id)
    }

    public mutating func addNotice(_ kind: Notice.Kind, _ message: String, action: NoticeAction? = nil) {
        noticeList.add(kind, message, action: action)
    }

    /// A capture source recovered on its own. Restarts are worth knowing about;
    /// anything that leaves a channel silent is a warning.
    public mutating func apply(_ event: CaptureEvent) {
        switch event {
        case .restarted, .rateCorrected:
            addNotice(.info, event.description)
        case .restartFailed, .voiceProcessingUnavailable, .stoppedByUser:
            addNotice(.warning, event.description)
        }
    }

    public mutating func apply(_ event: SessionEvent, now: Date) {
        switch event {
        case .started:
            phase = .listening
            listeningSince = now
        case .transcript(let snapshot):
            updateRows(snapshot)
        case .channelActivity(let speaker, let isSpeaking):
            channelActivity(speaker, isSpeaking: isSpeaking)
        case .answerStarted(let id, let tier, let model, let screen):
            var card = AnswerCard(id: id, tier: tier, model: model, askedAt: now)
            card.screen = screen
            answers.append(card)
            if screen == .plan {
                planID = id
            }
            if screen == .solution, answer != nil {
                waitingSolutionID = id
            } else {
                shownAnswerID = id
            }
        case .answerText(let id, let delta):
            updateAnswer(id) { card in
                card.text += delta
                card.status = .streaming
                if card.firstTokenMs == nil, !delta.isEmpty {
                    card.firstTokenMs = now.timeIntervalSince(card.askedAt) * 1000
                }
            }
        case .answerFinished(let record):
            finishAnswer(record)
        case .answerFailed(let id, let message):
            answerFailed(id, message: message)
        case .pagesKept(let count):
            keptPages = count
        case .cost(let summary):
            cost = summary
            outcome?.cost = summary.total
        case .warning(let message):
            addNotice(.warning, message)
        case .summaryStarted:
            outcome?.writingSummary = true
        case .summaryFinished(let file):
            summaryFile = file
            outcome?.summaryFile = file
            outcome?.writingSummary = false
        case .stopped(let directory):
            finish(directory: directory, now: now)
        }
    }

    private mutating func updateAnswer(_ id: Int, _ change: (inout AnswerCard) -> Void) {
        if let index = answers.firstIndex(where: { $0.id == id }) {
            change(&answers[index])
        }
    }

    private mutating func finishAnswer(_ record: AnswerRecord) {
        if let latency = record.latency.hotkeyToFirstToken {
            lastLatencyMs = latency
        }
        updateAnswer(record.id) { card in
            if !record.text.isEmpty {
                card.text = record.text
            }
            card.firstTokenMs = record.latency.hotkeyToFirstToken ?? card.firstTokenMs
            card.cost = record.cost
            card.status = record.error.map(AnswerCard.Status.failed) ?? .finished
        }
        // Written behind another answer that has since been dismissed. Its solution starts
        // next and would take the empty card.
        if record.screenAsk == .plan, answer == nil {
            shownAnswerID = record.id
        }
    }

    /// An answer replaced or dismissed while it was being written keeps the words it
    /// got to, as an answer to step back to; one with no words yet is forgotten.
    private mutating func answerFailed(_ id: Int, message: String) {
        let isPlan = planID == id
        if isPlan {
            // A plan that was not finished is not one the session kept.
            planID = nil
        }
        guard message == CallSession.cancelledMessage else {
            updateAnswer(id) { $0.status = .failed(message) }
            if isPlan, shownAnswerID != id {
                addNotice(.warning, "The plan failed. \(message)")
            }
            return
        }
        guard let index = answers.firstIndex(where: { $0.id == id }) else {
            return
        }
        if answers[index].text.isEmpty {
            answers.remove(at: index)
            if waitingSolutionID == id {
                waitingSolutionID = nil
            }
        } else {
            answers[index].status = .finished
        }
    }

    private mutating func finish(directory: String?, now: Date) {
        let duration = listeningSince.map { now.timeIntervalSince($0) }
        phase = .finished
        listeningSince = nil
        liveRows = []
        interimOrder = []
        hearing = nil
        keptPages = 0
        if answer?.isActive == true {
            shownAnswerID = nil
        }
        guard let directory else {
            addNotice(.error, "The call could not be saved.")
            return
        }
        outcome = CallOutcome(
            directory: directory, summaryFile: summaryFile, duration: duration, turnCount: settledTurns.count,
            cost: cost.total)
    }

    private mutating func updateRows(_ snapshot: TranscriptSnapshot) {
        if snapshot.turns != settledTurns {
            settledTurns = snapshot.turns
            var rows: [TranscriptRow] = []
            rows.reserveCapacity(snapshot.turns.count)
            var previous: Speaker?
            for turn in snapshot.turns {
                rows.append(
                    TranscriptRow(
                        id: .turn(turn.id), speaker: turn.speaker, text: turn.text, isInterim: false,
                        showsSpeaker: turn.speaker != previous, start: turn.start))
                previous = turn.speaker
            }
            settledRows = rows
        }

        let speaking = Set(snapshot.interim.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }.keys)
        interimOrder.removeAll { !speaking.contains($0) }
        for speaker in Speaker.allCases where speaking.contains(speaker) && !interimOrder.contains(speaker) {
            interimOrder.append(speaker)
        }
        var live: [TranscriptRow] = []
        var previous = settledRows.last?.speaker
        for speaker in interimOrder {
            let text = snapshot.interim[speaker, default: ""].trimmingCharacters(in: .whitespaces)
            live.append(
                TranscriptRow(
                    id: .interim(speaker), speaker: speaker, text: text, isInterim: true,
                    showsSpeaker: speaker != previous, start: nil))
            previous = speaker
        }
        if live != liveRows {
            liveRows = live
        }
    }
}
