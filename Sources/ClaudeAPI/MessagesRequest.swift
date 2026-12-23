import Foundation
import ListenerCore

/// The JSON body of POST /v1/messages for one single-turn request, encoded with
/// snake-case keys. Streamed, except a cache warm-up: `max_tokens` 0 can't stream.
struct MessagesRequest: Encodable {
    struct TextBlock: Encodable {
        var type = "text"
        var text: String
        var cacheControl: CacheControl?
    }

    struct ImageBlock: Encodable {
        struct Source: Encodable {
            var type = "base64"
            var mediaType: String
            var data: String
        }

        var type = "image"
        var source: Source
    }

    enum ContentBlock: Encodable {
        case text(TextBlock)
        case image(ImageBlock)

        func encode(to encoder: any Encoder) throws {
            switch self {
            case .text(let block): try block.encode(to: encoder)
            case .image(let block): try block.encode(to: encoder)
            }
        }
    }

    struct CacheControl: Encodable {
        var type = "ephemeral"
    }

    struct Message: Encodable {
        var role: String
        var content: [ContentBlock]
    }

    struct Thinking: Encodable {
        var type: String
    }

    struct OutputConfig: Encodable {
        var effort: String
    }

    var model: String
    var maxTokens: Int
    var stream = true
    var system: [TextBlock]?
    var messages: [Message]
    var thinking: Thinking?
    var outputConfig: OutputConfig?
    /// Server-side fallback when the model declines: "default" lets the API pick the
    /// fallback model by refusal category. Needs `ModelProfile.fallbackBetaHeader`.
    var fallbacks: String?

    init(_ request: ModelRequest) {
        let settings = request.settings
        let profile = ModelProfile(model: settings.model)
        let thinking = profile.thinking(settings.thinking, effort: settings.effort)

        model = settings.model
        maxTokens = settings.maxTokens
        stream = settings.maxTokens > 0
        if !request.system.isEmpty {
            let text = request.system + (profile.systemSuffix(settings.thinking, effort: settings.effort) ?? "")
            system = [TextBlock(text: text, cacheControl: request.cacheSystem ? CacheControl() : nil)]
        }
        // The API rejects empty and whitespace-only text blocks.
        let content = request.user.compactMap { block -> ContentBlock? in
            if let image = block.image {
                let source = ImageBlock.Source(mediaType: image.mediaType, data: image.data.base64EncodedString())
                return .image(ImageBlock(source: source))
            }
            if block.text.allSatisfy(\.isWhitespace) {
                return nil
            }
            return .text(TextBlock(text: block.text, cacheControl: block.cacheBreakpoint ? CacheControl() : nil))
        }
        messages = [Message(role: "user", content: content)]
        self.thinking = thinking.map { Thinking(type: $0.rawValue) }
        if !settings.effort.isEmpty {
            outputConfig = OutputConfig(effort: settings.effort)
        }
        if profile.usesServerSideFallback(thinking: thinking) {
            fallbacks = "default"
        }
    }

    var usesServerSideFallback: Bool { fallbacks != nil }
}

/// What a model accepts, where models differ in ways the request has to respect.
struct ModelProfile {
    enum ThinkingType: String {
        case adaptive
        case disabled
        case betweenTools = "between_tools"
    }

    static let fallbackBetaHeader = "server-side-fallback-2026-07-01"

    /// Ends the system prompt of a model that can't turn thinking off but can be asked
    /// not to. On 28 presses it brought Sonnet 5.6's first word from 1.0 s to 0.55 s.
    static let noThinkingRequest = """


        Use zero thinking. Go on instinct and reply immediately. Even one line of thinking is too slow. The one \
        exception is arithmetic that takes several steps: always work that out in your thinking, using only \
        numbers. Your reply should still be complete.
        """

    /// What turning thinking off sends, or nil to leave the field out. Every model accepts
    /// a request without it, so that is also what a model not listed here gets.
    var thinkingOff: ThinkingType?
    /// Whether turning thinking off adds `noThinkingRequest` to the system prompt.
    var asksForNoThinking = false
    /// Sonnet and Opus offer server-side fallback; Haiku 5.5 rejects it.
    var supportsServerSideFallback = false

    init(model: String) {
        if model.hasPrefix("claude-sonnet-5-6") {
            // Sonnet 5.6 always thinks, and rejects both "disabled" and `between_tools`.
            asksForNoThinking = true
            supportsServerSideFallback = true
        } else if model.hasPrefix("claude-sonnet-5-5") {
            // Sonnet 5.5 rejects "disabled"; `between_tools` is its lowest setting, also
            // only at effort high or below.
            thinkingOff = .betweenTools
            supportsServerSideFallback = true
        } else if model.hasPrefix("claude-opus-5-6") || model.hasPrefix("claude-opus-5-5") {
            // Opus always thinks. Omit the field and let effort set the depth.
            supportsServerSideFallback = true
        } else if model.hasPrefix("claude-haiku-5-5") {
            // Accepted at effort high or below.
            thinkingOff = .disabled
        }
    }

    /// The `thinking.type` to send, or nil to leave the field out.
    func thinking(_ mode: ThinkingMode, effort: String) -> ThinkingType? {
        switch mode {
        case .adaptive:
            return .adaptive
        case .off:
            return Self.alwaysThinks(at: effort) ? .adaptive : thinkingOff
        }
    }

    /// What to add to the system prompt, or nil for nothing.
    func systemSuffix(_ mode: ThinkingMode, effort: String) -> String? {
        asksForNoThinking && mode == .off && !Self.alwaysThinks(at: effort) ? Self.noThinkingRequest : nil
    }

    /// Neither "disabled" nor "between_tools" is allowed above effort high, so thinking
    /// stays on there rather than failing the request.
    private static func alwaysThinks(at effort: String) -> Bool {
        effort == "xhigh" || effort == "max"
    }

    /// Fallback is sent wherever the model offers it. A `between_tools` request that
    /// falls back runs on the fallback model with thinking disabled.
    func usesServerSideFallback(thinking: ThinkingType?) -> Bool {
        supportsServerSideFallback && thinking != .disabled
    }
}
