import ListenerCore
import SwiftUI

/// How both sides of a call are heard.
struct SpeechPage: View {
    let model: SettingsModel

    var body: some View {
        let speech = model.settings.speech
        OptionGroup(title: "Speech to text", note: "Changes apply from the next call.") {
            OptionMenu(
                title: "Recognition", detail: providerDetail(speech.provider), value: providerTitle(speech.provider)
            ) {
                Button("Automatic") { model.store.set("auto", at: "speech.provider") }
                Button("On this Mac") { model.store.set("apple", at: "speech.provider") }
                Button("Google Cloud") { model.store.set("google", at: "speech.provider") }
            }
            OptionMenu(title: "Language", value: languageTitle(speech.languageCode)) {
                ForEach(Self.languages, id: \.code) { language in
                    Button(language.name) { model.store.set(language.code, at: "speech.languageCode") }
                }
            }
            OptionSlider(
                title: "Pause that ends a turn", value: Double(model.settings.turns.silenceMs), range: 300...1500,
                format: { "\(Int(($0 / 50).rounded()) * 50) ms" }
            ) { model.store.set(Int(($0 / 50).rounded()) * 50, at: "turns.silenceMs") }
        }
        if speech.provider == "google" {
            googleCloud(speech)
        }
        OptionGroup(title: "Audio") {
            OptionMenu(
                title: "System audio", detail: "How the other side of the call is heard.",
                value: model.settings.capture.systemAudioBackend == "sck" ? "Screen capture" : "Audio tap"
            ) {
                Button("Audio tap") { model.store.set("tap", at: "capture.systemAudioBackend") }
                Button("Screen capture") { model.store.set("sck", at: "capture.systemAudioBackend") }
            }
            OptionSwitch(
                title: "Echo cancellation",
                detail: "Only for calls on speakers, where the microphone hears the other side too.",
                isOn: model.settings.capture.voiceProcessing
            ) { model.store.set($0, at: "capture.voiceProcessing") }
        }
    }

    private func googleCloud(_ speech: SpeechSettings) -> some View {
        OptionGroup(title: "Google Cloud") {
            OptionField(title: "Project", value: speech.googleProjectID ?? "", prompt: "your-gcp-project-id") {
                model.store.set($0.isEmpty ? nil : JSONValue.string($0), at: "speech.googleProjectID")
            }
            OptionField(title: "Location", value: speech.googleLocation, prompt: "eu") {
                model.store.set($0, at: "speech.googleLocation")
            }
            OptionField(title: "Model", value: speech.model, prompt: "chirp_3") {
                model.store.set($0, at: "speech.model")
            }
            OptionRow(
                title: "Credentials", detail: speech.googleCredentialsFile ?? "Application Default Credentials"
            ) {
                HStack(spacing: 8) {
                    if speech.googleCredentialsFile != nil {
                        Button("Default") { model.store.set(nil, at: "speech.googleCredentialsFile") }
                    }
                    Button("Choose…", action: model.chooseCredentialsFile)
                }
                .buttonStyle(QuietButtonStyle(small: true))
            }
        }
    }

    private static let languages: [(code: String, name: String)] = [
        ("en-GB", "English (UK)"), ("en-US", "English (US)"), ("en-IE", "English (Ireland)"),
        ("en-AU", "English (Australia)"), ("en-IN", "English (India)"), ("fr-FR", "French"), ("de-DE", "German"),
        ("es-ES", "Spanish"), ("it-IT", "Italian"), ("nl-NL", "Dutch"), ("pt-PT", "Portuguese"),
    ]

    private func languageTitle(_ code: String) -> String {
        Self.languages.first { $0.code == code }?.name ?? code
    }

    private func providerTitle(_ provider: String) -> String {
        switch provider {
        case "apple": "On this Mac"
        case "google": "Google Cloud"
        case "fake": "Scripted"
        default: "Automatic"
        }
    }

    private func providerDetail(_ provider: String) -> String {
        switch provider {
        case "apple": "Free, and nothing leaves this Mac."
        case "google": "Chirp 3 in Google's EU region, billed by the minute."
        default: "On this Mac where it can, otherwise Google Cloud."
        }
    }
}
