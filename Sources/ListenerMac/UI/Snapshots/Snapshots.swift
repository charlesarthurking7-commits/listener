import AppKit
import ListenerCore

#if DEBUG
    /// Pictures of every screen and state, light and dark, with made-up data: for judging a
    /// change to the interface without a Mac to hand, and for the documentation. The views,
    /// the models and the windows are the app's own; only what is in them is invented.
    ///
    /// Debug builds only, like the rest of this folder: it uses parts of macOS that are not
    /// public, which the released app has no need of.
    @MainActor
    public enum Snapshots {
        /// Writes the PNGs into `folder` and exits, with 1 if any could not be made. Must be
        /// called from the program's synchronous entry point, like the app itself.
        public static func run(into folder: URL) -> Never {
            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            Task {
                let photographer = Photographer(folder: folder)
                do {
                    try await photographer.pictureEverything()
                } catch {
                    photographer.failures.append(ErrorText.describe(error))
                }
                for failure in photographer.failures {
                    FileHandle.standardError.write(Data("\(failure)\n".utf8))
                }
                exit(photographer.failures.isEmpty ? 0 : 1)
            }
            app.run()
            exit(0)
        }
    }

    @MainActor
    private final class Photographer {
        let folder: URL
        var failures: [String] = []
        private var pictures = 0
        /// The state each picture is of. Two that come out the same show less than they claim.
        private var states: [Data: String] = [:]
        private var openMenu: CGImage?
        /// Where the windows are put, and its pixels to the point.
        private var studio = NSRect.zero
        private var scale: CGFloat = 1

        init(folder: URL) {
            self.folder = folder
        }

        /// The windows remember where they were left, and the call model how it was set up.
        /// Those preferences are put back afterwards.
        func pictureEverything() async throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("listener-\(UUID().uuidString)")
            let preferences = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
            let kept = UserDefaults.standard.persistentDomain(forName: preferences) ?? [:]
            UserDefaults.standard.removePersistentDomain(forName: preferences)
            defer {
                UserDefaults.standard.setPersistentDomain(kept, forName: preferences)
                try? FileManager.default.removeItem(at: scratch)
            }

            let studioScreen = await StudioScreen.make()
            guard let screen = studioScreen?.screen ?? NSScreen.main else {
                throw CocoaError(.featureUnsupported)
            }
            studio = screen.visibleFrame
            scale = screen.backingScaleFactor
            print("Pictures are taken at \(Int(scale))x on \(screen.localizedName), \(studio)")

            await setScrollBars(staysInView: false)
            let home = SampleHome(paths: ListenerPaths(home: scratch.appendingPathComponent("home")))
            try home.write()
            try await pictureMainWindow(home)
            await pictureEmptyWindow(ListenerPaths(home: scratch.appendingPathComponent("empty")))
            await pictureFloatingWindow(home.paths)
            await pictureDictation()
            await pictureMenuBar(home.paths)
            await pictureScrollBars(home.paths)
            print("Wrote \(pictures) pictures to \(folder.path)")
            withExtendedLifetime(studioScreen) {}
        }

        /// As macOS sets them for someone with a trackpad, or with a mouse.
        private func setScrollBars(staysInView: Bool) async {
            UserDefaults.standard.set(staysInView ? "Always" : "WhenScrolling", forKey: "AppleShowScrollBars")
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("AppleShowScrollBarsSettingChanged"), object: nil, deliverImmediately: true)
            await wait { NSScroller.preferredScrollerStyle == (staysInView ? .legacy : .overlay) }
        }

        // MARK: The main window

        private func pictureMainWindow(_ home: SampleHome) async throws {
            let stage = MainStage(environment(home.paths))
            let (model, calls, window) = (stage.model, stage.model.calls, stage.controller.window)
            stage.controller.show(.calls)
            place(window)
            await wait { calls.detail != nil }

            await picturePage("calls-summary", window)
            calls.tab = .transcript
            await picturePage("calls-transcript", window)
            calls.tab = .answers
            await picturePage("calls-answers", window)
            calls.tab = .summary

            await open("Fenwick", in: calls)
            await picturePage("calls-long-title", window)
            await open(where: { !$0.hasSummary && !$0.summaryDue }, in: calls)
            await picturePage("calls-no-summary", window)
            await open(where: \.summaryDue, in: calls)
            await picturePage("calls-summary-due", window)

            calls.query = "slippage"
            await wait { !calls.isSearching }
            await picturePage("calls-search", window)
            calls.query = "zeppelin"
            await wait { !calls.isSearching }
            await picturePage("calls-no-matches", window)
            calls.query = ""
            await open("Kestrelmoor", in: calls)

            stage.imports.show(Self.imports)
            model.section = .recordings
            await wait { model.recordings.detail != nil }
            await picturePage("recordings", window)

            model.section = .callTypes
            model.callTypes.select("Client call")
            await wait { !model.callTypes.isReadingFiles }
            await picturePage("call-types", window)
            model.section = .dictionary
            await picturePage("dictionary", window)
            model.section = .insights
            await picturePage("insights", window)
            model.section = .settings
            for page in SettingsModel.Page.allCases {
                model.settings.page = page
                await picturePage("settings-\(page.rawValue)", window)
            }

            await pictureOtherSizes(stage)
            try await pictureLiveCall(home, stage)
            window.close()
        }

        /// The smallest the window goes, and tall enough to show whole pages.
        private func pictureOtherSizes(_ stage: MainStage) async {
            let (model, window) = (stage.model, stage.controller.window)
            for (name, size) in [("small", window.minSize), ("tall", NSSize(width: 1200, height: 1500))] {
                place(window, size)
                for section in MainWindowModel.Section.allCases {
                    model.section = section
                    await picturePage("\(name)-\(section.rawValue)", window)
                }
                model.section = .calls
                for tab in [CallsModel.Tab.transcript, .answers] {
                    model.calls.tab = tab
                    await picturePage("\(name)-calls-\(tab)", window)
                }
                model.calls.tab = .summary
            }
            place(window)
        }

        private func pictureLiveCall(_ home: SampleHome, _ stage: MainStage) async throws {
            let calls = stage.model.calls
            stage.model.section = .calls
            let live = try home.startCall()
            stage.call.show(SampleCall.listening())
            await wait { calls.liveCallID != nil }
            calls.selection = calls.liveCallID
            stage.call.addAppNotice(
                .warning, "\u{2303}\u{2325}A is taken by another app. Choose another in Settings, under Shortcuts.")
            await picturePage("calls-live", stage.controller.window)
            stage.call.show(CallViewState())
            try FileManager.default.removeItem(at: live)
        }

        /// Before the first call: ready to go, then with things still to set up.
        private func pictureEmptyWindow(_ paths: ListenerPaths) async {
            let ready = MainStage(environment(paths))
            ready.controller.show(.calls)
            place(ready.controller.window)
            for section in MainWindowModel.Section.allCases where section != .settings {
                ready.model.section = section
                await picturePage("empty-\(section.rawValue)", ready.controller.window)
            }
            ready.controller.window.close()

            let blocked = MainStage(environment(paths, isSetUp: false))
            blocked.controller.show(.calls)
            place(blocked.controller.window)
            blocked.model.calls.showSetup()
            await picturePage("setup", blocked.controller.window)
            blocked.controller.window.close()
        }

        private static var imports: ImportQueue {
            var queue = ImportQueue()
            for link in ["watch?v=replication", "watch?v=tracing", "private/board-minutes"] {
                if let source = try? ImportSource("https://videos.example.com/\(link)") {
                    queue.add(source)
                }
            }
            if let failed = queue.startNext() {
                queue.fail(failed.id, reason: "The video is private.")
            }
            if let running = queue.startNext() {
                queue.apply(.title("Replication without tears"), to: running.id)
                queue.apply(.stage(.transcribing(0.62)), to: running.id)
            }
            return queue
        }

        private func place(_ window: NSWindow, _ size: NSSize = NSSize(width: 1200, height: 760)) {
            window.setFrame(
                NSRect(
                    x: studio.midX - size.width / 2, y: studio.maxY - size.height, width: size.width,
                    height: size.height),
                display: true)
        }

        private func open(_ title: String, in calls: CallsModel) async {
            await open(where: { $0.title?.contains(title) == true }, in: calls)
        }

        private func open(where matches: (SavedCall) -> Bool, in calls: CallsModel) async {
            calls.selection = calls.calls.first(where: matches)?.id
            await wait { calls.detail != nil && calls.detail?.call.id == calls.selection }
        }

        // MARK: The floating window

        private func pictureFloatingWindow(_ paths: ListenerPaths) async {
            let backdrop = Backdrop.window(size: NSSize(width: 900, height: 940), Backdrop())
            // At the foot of the screen, so there is as much room under the window as behind it.
            backdrop.setFrameOrigin(NSPoint(x: studio.midX - 450, y: studio.minY))
            backdrop.orderFrontRegardless()
            let stage = FloatingStage(environment(paths), over: backdrop)

            func shoot(
                _ name: String, width: CGFloat = 400, drop: CGFloat = 60, page: CGRect? = nil, _ state: CallViewState
            ) async {
                stage.pose(state, width: width, drop: drop)
                // The window is resized a turn after its content is laid out.
                try? await Task.sleep(for: .milliseconds(150))
                await picture("window-\(name)", stage.panel, over: backdrop, page: page)
            }

            var starting = CallViewState()
            starting.beginStarting()
            await shoot("start", CallViewState())
            await shoot("start-narrow", width: 320, CallViewState())
            await shoot("starting", starting)
            await shoot("listening", SampleCall.listening())
            await shoot("listening-narrow", width: 320, SampleCall.listening())
            await shoot("listening-wide", width: 560, SampleCall.listening())

            for (name, state) in Self.answers {
                await shoot(name, state)
            }
            await shoot("quick-narrow", width: 320, Self.answer("quick"))
            // Low on the screen, where a long answer has to scroll.
            await shoot("recap-scrolls", drop: 400, Self.answer("recap"))
            await shoot("saved", Self.saved(writingSummary: false))
            await shoot("saved-writing", Self.saved(writingSummary: true))

            // The other pictures are put together from the windows alone, which may leave out the blur.
            stage.pose(Self.answer("deep"), width: 400, drop: 60)
            try? await Task.sleep(for: .milliseconds(500))
            if let screen = WindowCamera.pictureOfScreen(in: stage.panel.frame.insetBy(dx: -28, dy: -28)) {
                save(screen, as: "window-deep-screen")
            } else {
                print("Listener may not picture the screen here")
            }

            for transparency in [WindowTransparency.solid, .clear] {
                stage.call.setTransparency(transparency)
                await shoot("\(transparency)-listening", SampleCall.listening())
                await shoot("\(transparency)-deep", Self.answer("deep"))
                await shoot("\(transparency)-quick", Self.answer("quick"))
            }
            stage.call.setTransparency(.glass)

            stage.call.toggleTranscriptInCall()
            await shoot("transcript", SampleCall.listening())
            await shoot("transcript-answer", Self.answer("quick"))
            await shoot("transcript-waiting", SampleCall.listening(for: 4, turns: 0))
            // Nothing shows through Solid, so an empty transcript under an answer is noticed.
            stage.call.setTransparency(.solid)
            await shoot("solid-transcript", SampleCall.listening())
            await shoot(
                "solid-transcript-answer", page: CGRect(x: 60, y: 450, width: 300, height: 200), Self.answer("quick"))
            stage.panel.orderOut(nil)
            backdrop.orderOut(nil)
        }

        /// Both windows with scroll bars that stay in view.
        private func pictureScrollBars(_ paths: ListenerPaths) async {
            await setScrollBars(staysInView: true)
            let main = MainStage(environment(paths))
            main.controller.show(.calls)
            place(main.controller.window)
            await wait { main.model.calls.detail != nil }
            main.model.calls.tab = .transcript
            await picturePage("scroll-bars-calls-transcript", main.controller.window)
            main.controller.window.close()

            let backdrop = Backdrop.window(size: NSSize(width: 900, height: 940), Backdrop())
            backdrop.setFrameOrigin(NSPoint(x: studio.midX - 450, y: studio.minY))
            backdrop.orderFrontRegardless()
            let floating = FloatingStage(environment(paths), over: backdrop)
            floating.call.toggleTranscriptInCall()
            floating.pose(Self.answer("quick"), width: 400, drop: 60)
            await picture("scroll-bars-window-transcript", floating.panel, over: backdrop)
            floating.panel.orderOut(nil)
            backdrop.orderOut(nil)
        }

        private static let answers: [(name: String, state: CallViewState)] = {
            func answering(_ change: (inout CallViewState) -> Void) -> CallViewState {
                var state = SampleCall.listening()
                change(&state)
                return state
            }
            return [
                ("thinking", answering { $0.sampleAnswer(1, .quick) }),
                ("quick", answering { $0.sampleAnswer(1, .quick, text: SampleAnswers.quick) }),
                (
                    "deep",
                    answering {
                        $0.sampleAnswer(1, .quick, text: SampleAnswers.quick)
                        $0.sampleAnswer(2, .deep, text: SampleAnswers.deep)
                    }
                ),
                (
                    "streaming",
                    answering { $0.sampleAnswer(1, .deep, text: "We saw it too. Volume at the", finished: false) }
                ),
                (
                    "plan",
                    answering {
                        $0.sampleAnswer(1, .deep, screen: .plan, text: SampleAnswers.plan)
                        $0.sampleAnswer(2, .deep, screen: .solution)
                    }
                ),
                (
                    "plan-solution-ready",
                    answering {
                        $0.sampleAnswer(1, .deep, screen: .plan, text: SampleAnswers.plan)
                        $0.sampleAnswer(2, .deep, screen: .solution, text: SampleAnswers.solution)
                    }
                ),
                ("solution", answering { $0.sampleAnswer(1, .deep, screen: .solution, text: SampleAnswers.solution) }),
                ("screen", answering { $0.sampleAnswer(1, .quick, screen: .question, text: SampleAnswers.screen) }),
                ("recap", answering { $0.sampleAnswer(1, .recap, text: SampleAnswers.recap) }),
                (
                    "failed",
                    answering { $0.sampleAnswer(1, .quick, failed: "Claude is overloaded. Try again in a moment.") }
                ),
                ("pages", answering { $0.apply(.pagesKept(2), now: Date()) }),
                (
                    "notices",
                    answering {
                        $0.sampleAnswer(1, .quick, text: SampleAnswers.quick)
                        $0.addNotice(.warning, "Nothing has been heard from your microphone for 30 seconds.")
                        $0.addNotice(.info, "The microphone changed to AirPods Pro.")
                        $0.addNotice(
                            .error, "The call could not be saved.", action: .revealInFinder(path: "/"))
                    }
                ),
            ]
        }()

        private static func answer(_ name: String) -> CallViewState {
            answers.first { $0.name == name }?.state ?? CallViewState()
        }

        private static func saved(writingSummary: Bool) -> CallViewState {
            var state = SampleCall.listening()
            let now = Date()
            state.apply(.cost(CostSummary(modelCost: 0.21)), now: now)
            state.apply(.stopped(directory: "/tmp/call"), now: now)
            state.apply(.summaryStarted, now: now)
            if !writingSummary {
                state.apply(.summaryFinished(markdownFile: "/tmp/call/summary.md"), now: now)
            }
            return state
        }

        // MARK: Dictation and the menu bar

        private func pictureDictation() async {
            let backdrop = Backdrop.window(size: NSSize(width: 640, height: 200), Backdrop())
            centre(backdrop)
            backdrop.orderFrontRegardless()
            let phases: [(String, DictationController.Phase)] = [
                ("listening", .listening), ("working", .working), ("note", .note("No words were heard.")),
                ("learned", .learned("Kestrelmoor")),
            ]
            for (name, phase) in phases {
                let pill = Backdrop.window(
                    size: NSSize(width: 440, height: 64), DictationPillView(phase: phase, level: 0.7) {})
                pill.level = .floating
                pill.setFrameOrigin(NSPoint(x: backdrop.frame.midX - 220, y: backdrop.frame.midY - 20))
                pill.orderFrontRegardless()
                await picture("dictation-\(name)", pill, over: backdrop)
                pill.orderOut(nil)
            }
            backdrop.orderOut(nil)
        }

        private func pictureMenuBar(_ paths: ListenerPaths) async {
            let environment = environment(paths)
            let call = CallModel(environment: environment)
            call.hotkeysRegistered(environment.launchSettings.settings.hotkeys.hotkeys, failures: [])
            let status = StatusItemController(
                model: call, dictation: Self.quietDictation(environment),
                actions: .init(
                    toggleWindow: {}, isWindowVisible: { true }, moveWindowToTopCentre: {}, openMainWindow: { _ in },
                    quit: {}))
            let backdrop = Backdrop.window(size: NSSize(width: 520, height: 700), Backdrop())
            centre(backdrop)
            backdrop.orderFrontRegardless()
            for (name, state) in [("idle", CallViewState()), ("listening", SampleCall.listening())] {
                call.show(state)
                for (suffix, appearance) in Self.appearances {
                    NSApp.appearance = NSAppearance(named: appearance)
                    pictureMenu(of: status, over: backdrop)
                    save(openMenu, as: "menu-\(name)-\(suffix)")
                }
            }
            backdrop.orderOut(nil)

            let icons = Backdrop.window(size: NSSize(width: 240, height: 48), MenuBarIcons())
            centre(icons)
            icons.orderFrontRegardless()
            // Shows both appearances side by side.
            try? await Task.sleep(for: .milliseconds(350))
            save(WindowCamera.picture(of: [icons]), as: "menu-bar-icons")
            icons.orderOut(nil)
        }

        /// An open menu keeps the run loop to itself, so a timer takes the picture and closes it.
        private func pictureMenu(of status: StatusItemController, over backdrop: NSWindow) {
            openMenu = nil
            // Not Sendable, but the timer fires on the main thread too.
            nonisolated(unsafe) let menu = NSMenu()
            menu.autoenablesItems = false
            menu.delegate = status
            let timer = Timer(timeInterval: 0.7, repeats: false) { _ in
                MainActor.assumeIsolated {
                    let open = NSApp.windows.filter {
                        $0.isVisible && $0.level.rawValue >= NSWindow.Level.popUpMenu.rawValue
                    }
                    self.openMenu = WindowCamera.picture(of: open + [backdrop], in: backdrop.frame)
                    menu.cancelTracking()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            menu.popUp(
                positioning: nil, at: NSPoint(x: backdrop.frame.minX + 90, y: backdrop.frame.maxY - 20), in: nil)
        }

        // MARK: Taking pictures

        private static let appearances: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]

        /// One picture in each appearance, once SwiftUI has settled in it. `page` is a part of it
        /// that must show something, in points from its top left.
        private func picture(
            _ name: String, _ window: NSWindow, over backdrop: NSWindow? = nil, page: CGRect? = nil
        ) async {
            for (suffix, appearance) in Self.appearances {
                NSApp.appearance = NSAppearance(named: appearance)
                try? await Task.sleep(for: .milliseconds(350))
                let frame = backdrop.map { window.frame.insetBy(dx: -28, dy: -28).intersection($0.frame) }
                let image = WindowCamera.picture(of: [window, backdrop].compactMap { $0 }, in: frame)
                save(image, as: "\(name)-\(suffix)", page: page)
            }
        }

        /// The main window, where a page that failed to draw leaves the sidebar and the bar.
        private func picturePage(_ name: String, _ window: NSWindow) async {
            let size = window.frame.size
            let left = Theme.sidebarWidth + Theme.sheetRadius
            let top = Theme.sheetInset + Theme.barHeight
            await picture(
                name, window,
                page: CGRect(
                    x: left, y: top, width: size.width - left - Theme.sheetInset - Theme.sheetRadius,
                    height: size.height - top - Theme.sheetInset - Theme.sheetRadius))
        }

        private func centre(_ window: NSWindow) {
            window.setFrameOrigin(
                NSPoint(x: studio.midX - window.frame.width / 2, y: studio.midY - window.frame.height / 2))
        }

        private func save(_ image: CGImage?, as name: String, page: CGRect? = nil) {
            guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else {
                failures.append("Could not picture \(name)")
                return
            }
            let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            let area = page.map { $0.applying(CGAffineTransform(scaleX: scale, y: scale)) } ?? whole
            if WindowCamera.isEmpty(image, in: area) {
                failures.append("Nothing shows on \(name)")
            }
            // Clear is dark in both modes, so one state may look the same in each.
            let state = name.replacing(/-(light|dark)$/, with: "")
            if let other = states.updateValue(state, forKey: png), other != state {
                failures.append("\(name) looks the same as \(other)")
            }
            do {
                try png.write(to: folder.appendingPathComponent("\(name).png"))
                pictures += 1
            } catch {
                failures.append("Could not save \(name): \(ErrorText.describe(error))")
            }
        }

        /// The models read files off the main thread.
        private func wait(until isReady: () -> Bool) async {
            for _ in 0..<100 where !isReady() {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }

        // MARK: Setting the scene

        /// An app that never reaches the network, the Keychain or the microphone. Not set up,
        /// it has no speech recognition and no key.
        private func environment(_ paths: ListenerPaths, isSetUp: Bool = true) -> AppEnvironment {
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

        /// Dictation that neither watches the fn key nor downloads a model.
        fileprivate static func quietDictation(_ environment: AppEnvironment) -> DictationController {
            var environment = environment
            environment.launchSettings.settings.dictation.enabled = false
            return DictationController(environment: environment) { false }
        }
    }

    /// The main window with its models.
    @MainActor
    private struct MainStage {
        let call: CallModel
        let imports: ImportsModel
        let model: MainWindowModel
        let controller: MainWindowController

        init(_ environment: AppEnvironment) {
            call = CallModel(environment: environment)
            call.hotkeysRegistered(environment.launchSettings.settings.hotkeys.hotkeys, failures: [])
            imports = ImportsModel(call: call, environment: environment)
            model = MainWindowModel(
                call: call, dictation: Photographer.quietDictation(environment), imports: imports,
                environment: environment)
            controller = MainWindowController(model: model)
        }
    }

    /// The floating window over something to see through it.
    @MainActor
    private final class FloatingStage {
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
#endif
