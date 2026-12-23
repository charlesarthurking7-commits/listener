/// Every tunable in one place, loaded from settings.json (see SettingsLoader). Missing
/// keys keep these defaults, so a settings file only needs the values you want to change.
public struct Settings: Sendable, Codable, Equatable {
    public var speech = SpeechSettings()
    public var turns = TurnSettings()
    public var answers = AnswerSettings()
    public var summary = SummarySettings()
    public var capture = CaptureSettings()
    public var storage = StorageSettings()
    public var hotkeys = HotkeySettings()
    public var window = WindowSettings()
    public var dictation = DictationSettings()
    public var prices = PriceTable.standard

    public init() {}
}

public struct SpeechSettings: Sendable, Codable, Equatable {
    /// "auto" (on-device where the Mac supports it, otherwise Google), "apple" (on-device,
    /// macOS 26 and later, free), "google" (Google Cloud, EU), or "fake" to replay a
    /// fixture's script without any network.
    public var provider = "auto"
    public var googleProjectID: String?
    public var googleLocation = "eu"
    public var googleEndpoint = "eu-speech.googleapis.com"
    public var model = "chirp_3"
    public var languageCode = "en-GB"
    /// "standard", "short" or "supershort". Shorter finalises sooner but may cut
    /// slow speakers off mid-sentence.
    public var endpointingSensitivity = "short"
    /// Path to a Google credentials JSON. Nil means Application Default Credentials
    /// (~/.config/gcloud/application_default_credentials.json).
    public var googleCredentialsFile: String?
    /// Google closes streams after five minutes, so we move to a new one at the
    /// first pause after this many seconds.
    public var rotateAfterSeconds = 240.0
    /// Only send audio while the local VAD hears speech (plus a short pre-roll).
    /// Cuts speech-to-text cost; off until measured not to clip words.
    public var skipSilence = false

    public init() {}
}

public struct TurnSettings: Sendable, Codable, Equatable {
    /// A turn ends after this much silence, once its final text has arrived.
    public var silenceMs = 700
    /// Energy above this counts as speech for the local VAD.
    public var vadThresholdDBFS = -45.0
    /// Bursts of "speech" shorter than this are treated as noise (a click, a cough).
    public var minSpeechMs = 150

    public init() {}
}

public struct AnswerSettings: Sendable, Codable, Equatable {
    /// Sonnet, not Haiku: replayed on real calls, Haiku missed questions aimed at the user,
    /// volunteered them for work and made up times. Sonnet's first word comes in under a second.
    /// The token limit is a screen question's, since it can be part of the cached prompt
    /// that both read.
    public var quick = ModelSettings(
        model: "claude-sonnet-5-6", effort: "low", thinking: .off, maxTokens: Self.quickScreenMaxTokens)
    /// Opus at low effort: it knew platform details Sonnet confidently got wrong, and its
    /// first word comes in about 2 s.
    public var deep = ModelSettings(model: "claude-opus-5-6", effort: "low", thinking: .off, maxTokens: 4000)
    /// The plan and the solution for a task on the screen. They are read through before
    /// they are used, so they think harder than `deep` and take longer.
    /// On a hard kata, one of three of Opus 5.5's solutions at effort low ran correctly and
    /// all three at medium. The token limit leaves room for that thinking: one of the hard
    /// answers used 7,000.
    public var deepScreen = ModelSettings(
        model: "claude-opus-5-6", effort: "medium", thinking: .off, maxTokens: 16_000)
    /// Sonnet, not Haiku: over a long call Haiku mixes up who asked and agreed what, and
    /// hands the user other people's requests. Asked not to think, Sonnet listed a question
    /// the user had already answered as open, and was no quicker to speak of.
    public var recap = ModelSettings(model: "claude-sonnet-5-6", effort: "low", thinking: .adaptive, maxTokens: 4000)
    /// Transcript tokens sent with each answer: about 20 minutes of non-stop conversation,
    /// longer for a real call with pauses.
    public var transcriptBudgetTokens = 8_000
    /// Never send more than this, whatever the budget says, so a recap of a long call
    /// costs cents: at most about 12 on Sonnet.
    public var transcriptHardCapTokens = 60_000
    /// Who you are and what your calls are about. Goes into the system prompt.
    public var context = ""
    /// Start drafting an answer whenever "Them" finishes a turn, so the hotkey shows
    /// it instantly. Costs under a cent per turn on Sonnet.
    public var draftAhead = false

    public init() {}

    /// Tidying a web page for a call's background: the quick model, with room for a
    /// long job posting.
    public var webPageImport: ModelSettings {
        ModelSettings(model: quick.model, effort: quick.effort, thinking: .adaptive, maxTokens: 8_000)
    }

    /// The least a screen answer gets: a limit sized for a few spoken sentences cut it
    /// short as soon as it carried code.
    public static let quickScreenMaxTokens = 2_000

    /// A question about the screen runs as any quick answer but for its length, so it
    /// reads the same cached prompt. The plan and the solution have settings of their own.
    public func settings(for ask: ScreenAsk) -> ModelSettings {
        guard ask == .question else {
            return deepScreen
        }
        var settings = quick
        settings.maxTokens = max(quick.maxTokens, Self.quickScreenMaxTokens)
        return settings
    }

    public func settings(for tier: AnswerTier) -> ModelSettings {
        switch tier {
        case .quick: quick
        case .deep: deep
        case .recap: recap
        }
    }
}

public struct SummarySettings: Sendable, Codable, Equatable {
    public var enabled = true
    public var model = ModelSettings(
        model: "claude-sonnet-5-6", effort: "medium", thinking: .adaptive, maxTokens: 16_000)
}

public struct CaptureSettings: Sendable, Codable, Equatable {
    /// "tap" (Core Audio process tap) or "sck" (ScreenCaptureKit).
    public var systemAudioBackend = "tap"
    /// Apple echo cancellation on the mic. Only for calls on speakers.
    public var voiceProcessing = false

    public init() {}
}

public struct StorageSettings: Sendable, Codable, Equatable {
    /// Nil means ~/Library/Application Support/Listener/sessions.
    public var directory: String?
    /// Where imported recordings are kept, apart from calls. Nil means
    /// ~/Library/Application Support/Listener/recordings.
    public var recordingsDirectory: String?
    public var retentionDays = 30
    /// Keep me.wav and them.wav with each session. Off: transcripts only.
    public var saveAudio = false
}

public struct HotkeySettings: Sendable, Codable, Equatable {
    /// Modifier names: ctrl, option, shift, cmd. Key names: letters, digits, space,
    /// return, f1 to f12. Avoid option-only combinations, macOS 15 blocks them, and
    /// ctrl+option+space, which macOS uses to switch input sources.
    public var quickAnswer = "ctrl+option+a"
    public var deepAnswer = "ctrl+option+shift+a"
    public var plan = "ctrl+option+p"
    public var newPlan = "ctrl+option+shift+p"
    public var keepPage = "ctrl+option+k"
    public var solution = "ctrl+option+shift+d"
    public var screenAnswer = "ctrl+option+d"
    public var recap = "ctrl+option+s"
    public var previousAnswer = "ctrl+option+leftbracket"
    public var nextAnswer = "ctrl+option+rightbracket"
    public var toggleListening = "ctrl+option+l"
    public var toggleWindow = "ctrl+option+h"
}

public struct WindowSettings: Sendable, Codable, Equatable {
    public var alwaysOnTop = true
    public var opacity = 0.97
    /// "always", "whileOpen" (only while the main window is open) or "never".
    public var showDockIcon = DockIcon.whileOpen
    /// Off takes the icon out of the menu bar, and its menu with it. Opening Listener
    /// again, from Spotlight or Finder, brings the main window back, and the hotkeys
    /// still work.
    public var showMenuBarIcon = true
}

/// When Listener is in the Dock and the app switcher.
public enum DockIcon: String, Sendable, Codable, CaseIterable {
    case always
    case whileOpen
    case never

    /// Settings files written before "never" existed hold true or false here.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let kept = try? container.decode(Bool.self) {
            self = kept ? .always : .whileOpen
            return
        }
        guard let choice = Self(rawValue: try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a Dock icon choice")
        }
        self = choice
    }

    public func isShown(mainWindowOpen: Bool) -> Bool {
        switch self {
        case .always: true
        case .whileOpen: mainWindowOpen
        case .never: false
        }
    }
}

public struct DictationSettings: Sendable, Codable, Equatable {
    /// Press fn twice to dictate into any app, and once more to stop: the words are
    /// tidied up and typed where the cursor is. Needs Accessibility permission.
    public var enabled = true
    /// "built-in" (the Mac's own microphone, so AirPods keep playing in high quality
    /// instead of dropping to their call mode) or "default" (the system's input).
    public var microphone = "built-in"
    /// "parakeet" (Parakeet Ultra, more accurate, a 600 MB download) or "apple" (Apple's
    /// on-device recognizer). Both run on the Mac for free; Apple stands in for Parakeet
    /// while its model downloads or loads, and for languages other than English.
    public var recognizer = "parakeet"
    /// Tidy the words with Claude before typing them. Off types what was heard.
    public var tidy = true
    /// Start tidying at each pause instead of waiting for the stop, so the text arrives
    /// sooner. What is typed is the same; pauses you carry on from cost a little extra.
    public var tidyAhead = true
    /// Sonnet, not Haiku: Haiku keeps the sentences a speaker abandons and restarts, and
    /// once filled one in with words never said. Sonnet takes about 0.8 s, and no less when
    /// asked not to think.
    public var model = ModelSettings(model: "claude-sonnet-5-6", effort: "low", thinking: .adaptive, maxTokens: 4000)
    /// Apps where you talk to AI agents, by name or bundle ID. What you dictate there is
    /// written up as a prompt: what you want done first, with everything that goes with
    /// it. An empty list turns this off.
    public var promptApps = ["Warp", "cmux", "Terminal"]
    /// Paste lists as real lists in apps that take formatted text, such as Outlook,
    /// Notes, Teams and Slack. Other text, and other apps, get plain text.
    public var formattedLists = true
    /// Watch the text for a minute after pasting it, and learn the names and terms you
    /// correct into dictionary.txt in Listener's folder. The field's text is read on the
    /// Mac only; just the learned words go to Claude, with later dictations.
    public var learnWords = true
    /// Names and terms to spell exactly like this, e.g. colleagues and products.
    public var vocabulary: [String] = []
    /// A soft sound when dictation starts and stops.
    public var sounds = true

    /// Whether what is dictated into `target` is a prompt for an AI agent.
    public func isPrompt(for target: DictationTarget) -> Bool {
        let names = [target.appName, target.bundleID].compactMap { $0?.lowercased() }
        return promptApps.contains { names.contains($0.lowercased()) }
    }
}
