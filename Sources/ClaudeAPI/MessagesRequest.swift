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
            system = [TextBlock(text: request.system, cacheControl: request.cacheSystem ? CacheControl() : nil)]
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

    /// What turning thinking off sends, or nil to leave the field out.
    var thinkingOff: ThinkingType?
    /// Only Sonnet 5.5 and Opus 5.5 offer server-side fallback; Haiku 5.5 rejects it.
    var supportsServerSideFallback: Bool

    init(model: String) {
        if model.hasPrefix("claude-sonnet-5-5") {
            // Sonnet 5.5 rejects "disabled"; `between_tools` is its lowest setting, also
            // only at effort high or below.
            thinkingOff = .betweenTools
            supportsServerSideFallback = true
        } else if model.hasPrefix("claude-opus-5-5") {
            // Opus 5.5 always thinks. Omit the field and let effort set the depth.
            thinkingOff = nil
            supportsServerSideFallback = true
        } else {
            // `{"type": "disabled"}`, accepted at effort high or below.
            thinkingOff = .disabled
            supportsServerSideFallback = false
        }
    }

    /// The `thinking.type` to send, or nil to leave the field out.
    func thinking(_ mode: ThinkingMode, effort: String) -> ThinkingType? {
        switch mode {
        case .adaptive:
            return .adaptive
        case .off:
            // Neither "disabled" nor "between_tools" is allowed above effort high, so
            // thinking stays on there rather than failing the request.
            return effort == "xhigh" || effort == "max" ? .adaptive : thinkingOff
        }
    }

    /// Fallback is sent wherever the model offers it. A `between_tools` request that
    /// falls back runs on the fallback model with thinking disabled.
    func usesServerSideFallback(thinking: ThinkingType?) -> Bool {
        supportsServerSideFallback && thinking != .disabled
    }
}
