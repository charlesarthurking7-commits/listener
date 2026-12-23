import ArgumentParser
import Foundation
import ListenerCore
import ListenerMac
import os

struct ListenerCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "listener",
        abstract: "Transcribes both sides of a call and suggests answers on a hotkey.",
        discussion: """
            With no subcommand, Listener runs as a menu bar app with a floating window.
            Settings: ~/Library/Application Support/Listener/settings.json (see settings.example.json).
            """,
        version: AppVersion.text,
        subcommands: [
            LiveCommand.self,
            ReplayCommand.self,
            SessionsCommand.self,
            SummarizeCommand.self,
            TranscribeCommand.self,
            ReadPageCommand.self,
            DictateCommand.self,
            DemoCommand.self,
            SecretsCommand.self,
        ] + developerCommands
    )

    #if DEBUG
        private static let developerCommands: [any ParsableCommand.Type] = [SnapshotCommand.self]
    #else
        private static let developerCommands: [any ParsableCommand.Type] = []
    #endif

    @OptionGroup var options: GlobalOptions

    @MainActor
    func launchApp() -> Never {
        Self.launchApp(options: options, demo: nil)
    }

    /// Runs the menu bar app. Settings that fail to load don't stop the app: it starts
    /// with defaults and shows the problem, and every Start reads the file again. A demo
    /// plays a recorded call where a call would capture this Mac's audio.
    @MainActor
    static func launchApp(
        options: GlobalOptions, demo: DemoCall?, open: String? = nil, appearance: String? = nil
    ) -> Never {
        let paths = ListenerPaths.current
        let loader = SettingsLoader(paths: paths)
        let explicitPath = options.settings
        let launchSettings: LoadedSettings
        do {
            launchSettings = try loader.load(explicitPath: explicitPath).resolvingSpeechProvider(
                onDeviceAvailable: AppleSpeech.isSupported)
        } catch {
            let message = "Using default settings for now. \(ErrorText.describe(error))"
            Console.error(message)
            launchSettings = LoadedSettings(settings: Settings(), warnings: [message])
        }

        let settings = launchSettings.settings
        Task.detached(priority: .background) {
            // Audio left by an import that a crash or a force quit cut off.
            ImportScratch.onThisMac.sweep()
            for root in SessionStore.roots(for: settings.storage) {
                do {
                    let deleted = try SessionStore.deleteExpired(
                        in: root, retentionDays: settings.storage.retentionDays)
                    if !deleted.isEmpty {
                        Log.session.info("Deleted \(deleted.count) calls older than the retention period")
                    }
                } catch {
                    Log.session.error("Could not delete old calls: \(ErrorText.describe(error), privacy: .public)")
                }
            }
        }

        let secrets = StandardSecrets.chain(paths: paths)
        let makeComponents: @Sendable (Settings, SessionCallbacks) throws -> SessionComponents =
            if let demo {
                { try SessionFactory.demo(demo, settings: $0, secrets: secrets, callbacks: $1) }
            } else {
                { try SessionFactory.live(settings: $0, secrets: secrets, callbacks: $1) }
            }
        let environment = AppEnvironment(
            paths: paths,
            settingsFile: explicitPath.map { URL(fileURLWithPath: paths.expandingTilde($0)) } ?? paths.settingsFile,
            launchSettings: launchSettings,
            loadSettings: {
                try loader.load(explicitPath: explicitPath).resolvingSpeechProvider(
                    onDeviceAvailable: AppleSpeech.isSupported)
            },
            makeComponents: makeComponents,
            googleSetup: { SessionFactory.googleSetup($0) },
            prepareOnDeviceSpeech: { await SessionFactory.prepareOnDeviceSpeech($0, report: $1) },
            hasAnthropicKey: { demo?.scriptedAnswers == true || secrets.secret(.anthropicAPIKey) != nil },
            anthropicKeySource: {
                demo?.scriptedAnswers == true ? "the demo" : secrets.lookup(.anthropicAPIKey)?.source
            },
            storeAnthropicKey: { key in
                // A demo never touches the real key.
                guard demo == nil else {
                    throw DemoKeyError()
                }
                if let key {
                    try KeychainSecretStore().store(key, for: .anthropicAPIKey)
                } else {
                    try KeychainSecretStore().delete(.anthropicAPIKey)
                }
            },
            importWebPage: { try await SessionFactory.importWebPage($0, settings: $1, secrets: secrets) },
            finishDueSummaries: { settings in
                guard let demo else {
                    return await SessionFactory.finishDueSummaries(settings, secrets: secrets)
                }
                // A demo with Claude's answers leaves summaries owed by its calls alone.
                guard demo.scriptedAnswers else {
                    return []
                }
                var written: [URL] = []
                for root in SessionStore.roots(for: settings.storage) {
                    written += await SessionSummarizer.finishDue(in: root, settings: settings, model: DemoAnswers.model)
                }
                return written
            },
            makeLanguageModel: {
                demo?.scriptedAnswers == true ? DemoAnswers.model : SessionFactory.languageModel(secrets)
            },
            mainWindowAtLaunch: open,
            appearance: appearance
        )
        ListenerApplication.run(environment: environment)
    }
}

private struct DemoKeyError: LocalizedError {
    var errorDescription: String? { "The demo leaves your API key alone. Change it in the app itself." }
}

struct CallTypeOptions: ParsableArguments {
    @Option(
        name: .customLong("call-type"),
        help: """
            The kind of call, e.g. "Work call": its instructions and documents go to Claude with every answer. \
            A path to a folder laid out the same way works too.
            """)
    var callType: String?

    /// The call type's instructions and documents, or none without --call-type.
    func load() throws -> CallContext {
        guard var callType else {
            return .none
        }
        var library = CallTypeLibrary(paths: .current)
        if callType.contains("/") {
            let folder = URL(fileURLWithPath: ListenerPaths.current.expandingTilde(callType)).standardizedFileURL
            library = CallTypeLibrary(directory: folder.deletingLastPathComponent())
            callType = folder.lastPathComponent
        } else {
            try library.createIfMissing()
        }
        let names = library.names()
        guard names.contains(callType) else {
            throw ValidationError(
                "There is no call type \"\(callType)\". Choose one of: \(names.joined(separator: ", ")).")
        }
        let loaded = library.load(callType, readText: DocumentText.read)
        for file in loaded.files {
            if let problem = file.problem {
                Console.error("\(file.name): \(problem)")
            }
        }
        Console.write("Call type \(callType), with \(loaded.context.documents.count) documents.\n")
        return loaded.context
    }
}

struct GlobalOptions: ParsableArguments {
    @Option(help: "Settings file to use instead of ~/Library/Application Support/Listener/settings.json.")
    var settings: String?

    /// Loads settings and prints any warnings, such as misspelt keys, to stderr.
    func loadSettings() throws -> LoadedSettings {
        let loaded = try SettingsLoader().load(explicitPath: settings).resolvingSpeechProvider(
            onDeviceAvailable: AppleSpeech.isSupported)
        for warning in loaded.warnings {
            Console.error(warning)
        }
        return loaded
    }
}
