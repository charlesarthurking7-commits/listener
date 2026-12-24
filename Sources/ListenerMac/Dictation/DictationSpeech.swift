import ListenerCore

/// The recognizer dictation.recognizer asks for, shared by the app and `listener dictate`.
public enum DictationSpeech {
    /// Parakeet is English only here. Apple covers it while its model is not ready, where
    /// the Mac has Apple's recognizer: that needs macOS 26, and Parakeet does not.
    public static func provider(
        settings: Settings, parakeet: ParakeetSpeechProvider? = nil
    ) throws -> any SpeechToTextProvider {
        guard settings.dictation.recognizer == "parakeet", settings.speech.languageCode.hasPrefix("en") else {
            return try AppleSpeech.makeDictationProvider(settings: settings)
        }
        let parakeet = parakeet ?? ParakeetSpeechProvider()
        guard let apple = try? AppleSpeech.makeDictationProvider(settings: settings) else {
            return parakeet
        }
        return FallbackSpeechToText(primary: parakeet, fallback: apple) { error in
            Log.dictation.notice("Dictating with Apple's recognizer: \(ErrorText.describe(error), privacy: .public)")
        }
    }
}
