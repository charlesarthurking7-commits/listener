import Foundation

/// What session.json holds: when the call ran, how it was set up, how fast answers came
/// and what it cost. Transcript and answer text live in their own files.
public struct SessionRecord: Sendable, Codable, Equatable {
    /// One answer's timing and cost, without its text.
    public struct AnswerTiming: Sendable, Codable, Equatable {
        public var id: Int
        public var tier: AnswerTier
        public var model: String
        public var askedAt: Double
        public var fromDraft: Bool
        public var latency: AnswerLatency
        public var usage: TokenUsage?
        public var cost: Double
        public var error: String?

        public init(_ answer: AnswerRecord) {
            id = answer.id
            tier = answer.tier
            model = answer.model
            askedAt = answer.askedAt
            fromDraft = answer.fromDraft
            latency = answer.latency
            usage = answer.usage
            cost = answer.cost
            error = answer.error
        }
    }

    /// A recording that was imported, not listened to: a video from a link, or a file.
    /// It is saved the way a call is, in a folder of its own kind.
    public struct Recording: Sendable, Codable, Equatable {
        /// What an imported recording has for a call type.
        public static let callType = "Recording"

        /// The link, or the file's name.
        public var source: String
        /// The video's title, or the file's name without its extension.
        public var title: String
        /// The recording's length in seconds.
        public var duration: Double

        public init(source: String, title: String, duration: Double) {
            self.source = source
            self.title = title
            self.duration = duration
        }

        /// The site a link is on, without "www.". Nil for a file.
        public var site: String? {
            guard source.hasPrefix("http"), let host = URL(string: source)?.host else {
                return nil
            }
            return String(host.trimmingPrefix("www."))
        }
    }

    public var startedAt: Date
    public var endedAt: Date?
    public var channels: [ChannelInfo]
    /// The speech-to-text provider's display name.
    public var speechProvider: String
    public var settings: Settings
    public var turnCount: Int
    public var answers: [AnswerTiming]
    /// Over answers that succeeded, keyed by tier: a quick answer and a deep one that
    /// thinks first are different waits. Drafts are left out, as their request went out
    /// before the hotkey.
    public var latency: [String: LatencyStats]
    public var cost: CostSummary
    /// File name of the summary within the session directory, once written.
    public var summaryFile: String?
    /// A summary was asked for and has not been written: the app quit or crashed while
    /// writing it, or it failed. The next launch tries once more.
    public var summaryDue: Bool?
    /// The last try ended without one, so a summary that is due is not being written now.
    public var summaryFailed: Bool?
    /// The call type picked before Start, and the names of its documents. The documents
    /// themselves are in context.json.
    public var callType: String?
    public var documents: [String]?
    /// Nil for a call.
    public var recording: Recording?

    public init(
        startedAt: Date,
        endedAt: Date? = nil,
        channels: [ChannelInfo],
        speechProvider: String,
        settings: Settings,
        turnCount: Int = 0,
        answers: [AnswerRecord] = [],
        cost: CostSummary = CostSummary(),
        summaryFile: String? = nil,
        summaryDue: Bool = false,
        summaryFailed: Bool = false,
        call: CallContext = .none,
        recording: Recording? = nil
    ) {
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.channels = channels
        self.speechProvider = speechProvider
        self.settings = settings
        self.turnCount = turnCount
        self.answers = answers.map(AnswerTiming.init)
        let measured = answers.filter { $0.error == nil && !$0.fromDraft }
        latency = Dictionary(grouping: measured, by: \.tier.rawValue).mapValues { LatencyStats($0.map(\.latency)) }
        self.cost = cost
        self.summaryFile = summaryFile
        self.summaryDue = summaryDue ? true : nil
        self.summaryFailed = summaryFailed ? true : nil
        if call != .none {
            callType = call.callType
            documents = call.documents.map(\.name)
        }
        if let recording {
            callType = Recording.callType
            self.recording = recording
        }
    }

    /// Seconds from start to end, once the session has ended.
    public var duration: Double? { endedAt.map { $0.timeIntervalSince(startedAt) } }
}
