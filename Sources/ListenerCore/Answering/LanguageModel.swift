import Foundation

/// Which hotkey asked for the answer.
public enum AnswerTier: String, Sendable, Codable, CaseIterable {
    /// Fast model, low effort, no thinking: the default hotkey.
    case quick
    /// Stronger model for harder questions: the escalation hotkey.
    case deep
    /// What the call has covered so far, for reading rather than saying.
    case recap
}

public enum ThinkingMode: String, Sendable, Codable {
    /// No visible-latency thinking. Each provider maps this to whatever the model
    /// accepts (Haiku 5.5: disabled, Sonnet 5.6: a line in the prompt asking it not to).
    case off
    case adaptive
}

/// One model call's knobs, as configured in settings.
public struct ModelSettings: Sendable, Codable, Equatable {
    public var model: String
    public var effort: String
    public var thinking: ThinkingMode
    public var maxTokens: Int

    public init(model: String, effort: String, thinking: ThinkingMode, maxTokens: Int) {
        self.model = model
        self.effort = effort
        self.thinking = thinking
        self.maxTokens = maxTokens
    }
}

/// A picture sent to the model, such as the user's screen when they asked.
public struct PromptImage: Sendable, Equatable {
    public var data: Data
    /// "image/png" or "image/jpeg".
    public var mediaType: String

    public init(data: Data, mediaType: String) {
        self.data = data
        self.mediaType = mediaType
    }
}

extension PromptImage {
    /// The API reads a picture in square patches of this many pixels a side, a token each.
    static let patchSide = 28
    /// What Claude 4.7 and later models read of a picture. One with a longer side or more
    /// patches is scaled down on arrival, which blurs small print such as code.
    public static let longestSide = 2576
    public static let mostTokens = 4784

    public static func tokens(width: Int, height: Int) -> Int {
        let across = (width + patchSide - 1) / patchSide
        let down = (height + patchSide - 1) / patchSide
        return across * down
    }

    /// The largest size of the same shape that the API reads as it is.
    public static func fitted(width: Int, height: Int) -> (width: Int, height: Int) {
        let longest = max(width, height, 1)
        var side = min(longest, longestSide)
        // A part patch counts as a whole one, so the size is found by stepping down a
        // pixel at a time: a few hundred steps at most.
        while tokens(width: width * side / longest, height: height * side / longest) > mostTokens {
            side -= 1
        }
        return (width * side / longest, height * side / longest)
    }
}

/// A block of the user message: text, or a picture in its place. `cacheBreakpoint`
/// asks the provider to cache the prompt up to and including this block.
public struct PromptBlock: Sendable, Equatable {
    public var text: String
    public var image: PromptImage?
    public var cacheBreakpoint: Bool

    public init(_ text: String, cacheBreakpoint: Bool = false) {
        self.text = text
        self.cacheBreakpoint = cacheBreakpoint
    }

    public init(image: PromptImage) {
        text = ""
        self.image = image
        cacheBreakpoint = false
    }
}

/// Takes a picture of the user's screen for an answer asked with the screen. The app's
/// captures the display being worked on; tests pass a fake.
public protocol ScreenCamera: Sendable {
    func picture() async throws -> PromptImage
}

/// What an answer asked with the screen is for. A task worked on the screen goes plan,
/// solution, then questions about it.
public enum ScreenAsk: String, Sendable, Codable, CaseIterable {
    /// How to go about the task on the screen, before any code. Asking for one starts a
    /// new task: the plan and solution of the one before are forgotten.
    case plan
    /// The whole worked solution, keeping to the plan. It takes a while, so it is
    /// written in the background while other answers come and go.
    case solution
    /// Whatever is being asked about what is on the screen, or what it needs next.
    case question

    public var tier: AnswerTier {
        self == .question ? .quick : .deep
    }
}

/// What an answer asked with the screen has to go on.
public struct ScreenRequest: Sendable, Equatable {
    public var ask: ScreenAsk
    /// The screen as it is now, or nil when the picture could not be taken.
    public var picture: PromptImage?
    /// Pages of the task kept before its plan was asked for, oldest first: what one
    /// screen could not show. They go with the plan and with its solution.
    public var pages: [PromptImage]
    /// The plan and the solution already given for the task on the screen.
    public var plan: AnswerRecord?
    public var solution: AnswerRecord?

    public init(
        ask: ScreenAsk, picture: PromptImage? = nil, pages: [PromptImage] = [], plan: AnswerRecord? = nil,
        solution: AnswerRecord? = nil
    ) {
        self.ask = ask
        self.picture = picture
        self.pages = pages
        self.plan = plan
        self.solution = solution
    }
}

/// A single-turn request: one system prompt, one user message. Every answer is a
/// fresh request built from the transcript, never a growing conversation.
public struct ModelRequest: Sendable, Equatable {
    public var settings: ModelSettings
    public var system: String
    /// Cache the system prompt too. Only worth it when it is long enough to cache.
    public var cacheSystem: Bool
    /// Someone is watching for the answer, so a provider may send the request a second
    /// time alongside the first when the first is slow to start.
    public var isUrgent: Bool
    public var user: [PromptBlock]

    public init(
        settings: ModelSettings, system: String, cacheSystem: Bool = false, isUrgent: Bool = false,
        user: [PromptBlock]
    ) {
        self.settings = settings
        self.system = system
        self.cacheSystem = cacheSystem
        self.isUrgent = isUrgent
        self.user = user
    }
}

public struct TokenUsage: Sendable, Codable, Equatable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadInputTokens: Int
    public var cacheCreationInputTokens: Int

    public init(
        inputTokens: Int = 0, outputTokens: Int = 0, cacheReadInputTokens: Int = 0, cacheCreationInputTokens: Int = 0
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadInputTokens = cacheReadInputTokens
        self.cacheCreationInputTokens = cacheCreationInputTokens
    }

    /// Everything the model read, cached or not. Pricing tiers key off this.
    public var promptTokens: Int { inputTokens + cacheReadInputTokens + cacheCreationInputTokens }

    public static func += (lhs: inout TokenUsage, rhs: TokenUsage) {
        lhs.inputTokens += rhs.inputTokens
        lhs.outputTokens += rhs.outputTokens
        lhs.cacheReadInputTokens += rhs.cacheReadInputTokens
        lhs.cacheCreationInputTokens += rhs.cacheCreationInputTokens
    }
}

public enum ModelEvent: Sendable, Equatable {
    /// The response began: its headers arrived. Before this are the connection, the
    /// upload, the API's queue and the model reading the prompt; streamed answers can
    /// hold their headers until the first output is ready.
    case accepted
    /// The model has read the prompt. That much is paid for from here on, even if the
    /// rest of the stream is abandoned.
    case started(TokenUsage)
    /// Visible answer text, in order.
    case text(String)
    /// The last event of a successful stream.
    case finished(TokenUsage, stopReason: String?)
}

public protocol LanguageModelProvider: Sendable {
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error>

    /// Writes the request's prompt to the cache without writing an answer, and returns
    /// what that cost.
    func prewarm(_ request: ModelRequest) async throws -> TokenUsage

    /// Opens the connection ahead of the first request so the first answer doesn't
    /// pay for DNS and the TLS handshake. Safe to call repeatedly.
    func warmUp() async

    /// Whether answers can work: the key is accepted and each model exists. Says what
    /// is wrong, or nil when all is well or the provider could not tell (offline).
    func check(models: [String]) async -> String?
}

extension LanguageModelProvider {
    /// Streams the request and keeps only its usage.
    public func prewarm(_ request: ModelRequest) async throws -> TokenUsage {
        var usage = TokenUsage()
        for try await event in stream(request) {
            if case .finished(let final, _) = event {
                usage = final
            }
        }
        return usage
    }

    public func check(models: [String]) async -> String? {
        nil
    }
}
