import AppKit
import ListenerCore

#if DEBUG
    /// The main window with its models.
    @MainActor
    struct MainStage {
        let call: CallModel
        let imports: ImportsModel
        let model: MainWindowModel
        let controller: MainWindowController

        init(_ environment: AppEnvironment) {
            call = CallModel(environment: environment)
            call.hotkeysRegistered(environment.launchSettings.settings.hotkeys.hotkeys, failures: [])
            imports = ImportsModel(call: call, environment: environment)
            model = MainWindowModel(
                call: call, dictation: .quiet(environment), imports: imports,
                environment: environment)
            controller = MainWindowController(model: model)
        }
    }

    /// The floating window over something to see through it.
    @MainActor
    final class FloatingStage {
        let call: CallModel
        let panel: FloatingPanel
        private let backdrop: NSWindow

        init(_ environment: AppEnvironment, over backdrop: NSWindow) {
            call = CallModel(environment: environment)
            self.backdrop = backdrop
            let settings = environment.launchSettings.settings
            call.hotkeysRegistered(settings.hotkeys.hotkeys, failures: [])
            let room = PanelRoom()
            panel = FloatingPanel(window: settings.window, room: room) { [call] fitHeight in
                ListenerWindowView(model: call, room: room, hide: {}, showMain: { _ in }, fitHeight: fitHeight)
            }
            panel.show()
        }

        /// `drop` points under the top of the backdrop.
        func pose(_ state: CallViewState, width: CGFloat, drop: CGFloat) {
            call.show(state)
            // Between answers Clear fades the window. It is pictured as it is under the pointer.
            call.pointerMoved(over: true)
            let height = panel.frame.height
            panel.setFrame(
                NSRect(
                    x: backdrop.frame.midX - width / 2, y: backdrop.frame.maxY - drop - height, width: width,
                    height: height),
                display: true)
            panel.apply(transparency: call.transparency, opacity: call.windowOpacity, hiddenFromSharing: false)
        }
    }

    extension AppEnvironment {
        /// An app that never reaches the network, the Keychain or the microphone. Not set up,
        /// it has no speech recognition and no key.
        static func sample(_ paths: ListenerPaths, isSetUp: Bool = true) -> AppEnvironment {
            var settings = Settings()
            settings.speech.provider = isSetUp ? "apple" : "google"
            let loaded = LoadedSettings(settings: settings)
            return AppEnvironment(
                paths: paths,
                settingsFile: paths.settingsFile,
                launchSettings: loaded,
                loadSettings: { loaded },
                makeComponents: { _, _ in throw CancellationError() },
                googleSetup: { _ in GoogleSetup(projectID: nil, credentialsProblem: "no credentials file was found.") },
                prepareOnDeviceSpeech: { _, report in report(.ready(locale: "en-GB")) },
                hasAnthropicKey: { isSetUp },
                anthropicKeySource: { isSetUp ? "Keychain" : nil },
                storeAnthropicKey: { _ in },
                importWebPage: { _, _ in "" },
                finishDueSummaries: { _ in [] },
                makeLanguageModel: { isSetUp ? ScriptedLanguageModel(answer: "") : nil })
        }
    }

    extension DictationController {
        /// Dictation that neither watches the fn key nor downloads a model.
        static func quiet(_ environment: AppEnvironment) -> DictationController {
            var environment = environment
            environment.launchSettings.settings.dictation.enabled = false
            return DictationController(environment: environment) { false }
        }
    }
#endif
