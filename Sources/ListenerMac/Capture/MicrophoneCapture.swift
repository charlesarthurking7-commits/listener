import AVFoundation
import CoreAudio
import ListenerCore
import Synchronization

/// The "Me" channel: the default input device through AVAudioEngine, or the Mac's own
/// microphone when asked for.
///
/// AVAudioEngine stops itself when the audio hardware changes channel count or sample
/// rate and posts AVAudioEngineConfigurationChange. Whenever that happens, the default
/// input device changes or the Mac wakes from sleep, this class throws the engine away
/// and starts a new one on the current default device, with a converter for its format.
/// The channel carries silence in between, and while no microphone is present.
///
/// An engine thrown away is not freed there and then: see `release(later:)`.
///
/// Mutable state is only touched on `controlQueue`, hence @unchecked Sendable.
final class MicrophoneCapture: AudioCaptureSource, @unchecked Sendable {
    private let wantsVoiceProcessing: Bool
    private let prefersBuiltIn: Bool
    private let onEvent: (@Sendable (CaptureEvent) -> Void)?
    private let controlQueue = DispatchQueue(label: "listener.capture.microphone", qos: .userInitiated)
    private let delivery = Mutex<ContinuousAudioFeed?>(nil)

    private var feed: ContinuousAudioFeed?
    private var engine: AVAudioEngine?
    private var device: AudioDeviceID?
    private var configurationObserver: (any NSObjectProtocol)?
    private var inputListener: PropertyListener?
    private var sleepListener: SleepWakeListener?
    private var pacer = RestartPacer()
    /// Why the restart that is waiting to run was asked for.
    private var pendingRestart: CaptureRestartReason?
    private var lastFailure: String?
    /// Long enough for the hardware changes around a restart to have been handled:
    /// AirPods changing mode or a display joining take a few seconds.
    private static let engineReleaseDelay = DispatchTimeInterval.seconds(10)

    /// - Parameter voiceProcessing: turn on Apple's echo cancellation. Only useful when
    ///   the call plays through speakers instead of headphones. If it cannot run with the
    ///   current devices the mic runs without it and `onEvent` says so.
    /// - Parameter preferBuiltIn: use the Mac's own microphone whatever the default
    ///   input is, unless the lid is closed. Opening the mic of AirPods switches them to
    ///   their call mode, which sounds far worse until the mic closes again.
    init(voiceProcessing: Bool, preferBuiltIn: Bool = false, onEvent: (@Sendable (CaptureEvent) -> Void)? = nil) {
        wantsVoiceProcessing = voiceProcessing
        prefersBuiltIn = preferBuiltIn
        self.onEvent = onEvent
    }

    deinit {
        shutDown()
    }

    func start(onChunk: @escaping @Sendable (AudioChunk) -> Void) async throws -> ChannelInfo {
        try await CapturePermissions.requireMicrophone()
        return try await withCheckedThrowingContinuation { continuation in
            controlQueue.async {
                continuation.resume(with: Result { try self.startCapture(onChunk: onChunk) })
            }
        }
    }

    /// Returns at once. The consumer gets no audio after this returns.
    func stop() {
        delivery.withLock { $0 }?.stop()
        controlQueue.async { self.shutDown() }
    }

    private func startCapture(onChunk: @escaping @Sendable (AudioChunk) -> Void) throws -> ChannelInfo {
        if feed != nil {
            throw CaptureError.alreadyRunning
        }
        let feed = ContinuousAudioFeed(
            speaker: .me, threshold: CaptureSupport.deviceGapThreshold, onChunk: onChunk)
        feed.start()
        let info: ChannelInfo
        do {
            info = try startEngine(feeding: feed)
        } catch {
            feed.stop()
            throw error
        }
        self.feed = feed
        delivery.withLock { $0 = feed }

        do {
            inputListener = try PropertyListener(
                object: systemAudioObject, selector: kAudioHardwarePropertyDefaultInputDevice
            ) { [weak self] in
                self?.requestRestart(.inputDeviceChanged)
            }
        } catch {
            Log.capture.error(
                "Cannot follow input device changes: \(String(describing: error), privacy: .public)")
        }
        sleepListener = SleepWakeListener(speaker: .me) { [weak self] in
            self?.requestRestart(.wokeFromSleep)
        }
        return info
    }

    private func shutDown() {
        feed?.stop()
        feed = nil
        delivery.withLock { $0 = nil }
        inputListener?.remove()
        inputListener = nil
        sleepListener?.remove()
        sleepListener = nil
        stopEngine()
    }

    // MARK: Engine, all on controlQueue

    /// Starts an engine on the input to use, with voice processing if asked for and possible.
    private func startEngine(feeding feed: ContinuousAudioFeed) throws -> ChannelInfo {
        if wantsVoiceProcessing {
            do {
                return try startEngine(feeding: feed, voiceProcessing: true)
            } catch CaptureError.noInputDevice {
                throw CaptureError.noInputDevice
            } catch {
                // Typically the input and output are different devices that voice
                // processing cannot pair up. A mic without echo cancellation beats none.
                CaptureSupport.report(.voiceProcessingUnavailable(error: String(describing: error)), to: onEvent)
            }
        }
        return try startEngine(feeding: feed, voiceProcessing: false)
    }

    private func startEngine(feeding feed: ContinuousAudioFeed, voiceProcessing: Bool) throws -> ChannelInfo {
        // With no input device at all, touching the input node can raise an
        // Objective-C exception rather than an error, so check first.
        guard let device = try inputDevice() else {
            throw CaptureError.noInputDevice
        }
        let engine = AVAudioEngine()
        var isStarted = false
        defer {
            if !isStarted {
                Self.release(later: engine)
            }
        }
        let input = engine.inputNode
        if device != (try CoreAudioObjects.defaultInputDevice()), let unit = input.audioUnit {
            var id = device
            try CoreAudioObjects.check(
                AudioUnitSetProperty(
                    unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id,
                    UInt32(MemoryLayout<AudioDeviceID>.size)),
                "Choose the microphone")
        }
        if voiceProcessing {
            try input.setVoiceProcessingEnabled(true)
            // Voice processing ducks all other audio by default, which would turn the
            // call down. Minimum is the lowest setting macOS offers; there is no "off".
            input.voiceProcessingOtherAudioDuckingConfiguration = AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                enableAdvancedDucking: false, duckingLevel: .min)
        }
        // Read after enabling voice processing, which changes the channel count.
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw CaptureError.noInputDevice
        }

        let converter = try PCMConverter(inputFormat: format, mixAllChannels: !voiceProcessing)
        // Ask for 100 ms buffers. macOS treats this as a hint.
        let bufferSize = AVAudioFrameCount(format.sampleRate / 10)
        input.installTap(onBus: 0, bufferSize: bufferSize, format: format) { buffer, _ in
            let capturedAt = ContinuousClock.now
            guard let samples = try? converter.convert(buffer), !samples.isEmpty else {
                return
            }
            feed.accept(AudioChunk(speaker: .me, samples: samples, capturedAt: capturedAt))
        }
        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            // Only hand off: the engine must not be released inside this handler.
            self?.requestRestart(.audioConfigurationChanged)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            NotificationCenter.default.removeObserver(observer)
            input.removeTap(onBus: 0)
            engine.stop()
            throw error
        }
        isStarted = true
        self.engine = engine
        self.device = device
        configurationObserver = observer

        return ChannelInfo(
            speaker: .me,
            backend: voiceProcessing ? "AVAudioEngine with voice processing" : "AVAudioEngine",
            device: CoreAudioObjects.name(device) ?? "default input",
            nativeFormat: AudioFormatText.describe(format)
        )
    }

    private func stopEngine() {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        configurationObserver = nil
        guard let engine else {
            return
        }
        self.engine = nil
        device = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        Self.release(later: engine)
    }

    /// Keeps a stopped engine alive a while longer. AVFAudio handles a hardware change on
    /// a queue of its own, in a block that messages the engine's I/O unit without holding
    /// on to it, and a restart is most often what follows such a change. Freeing the old
    /// engine straight away crashed a call on 1 December 2026: the block ran as the unit
    /// was being torn down.
    private static func release(later engine: AVAudioEngine) {
        // Not Sendable, but the block only holds on to it.
        nonisolated(unsafe) let engine = engine
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + engineReleaseDelay) {
            withExtendedLifetime(engine) {}
        }
    }

    private func inputDevice() throws -> AudioDeviceID? {
        if prefersBuiltIn, !CaptureSupport.isLidClosed, let builtIn = try CoreAudioObjects.builtInInputDevice() {
            return builtIn
        }
        return try CoreAudioObjects.defaultInputDevice()
    }

    private func requestRestart(_ reason: CaptureRestartReason) {
        controlQueue.async { self.scheduleRestart(reason) }
    }

    /// Returns the delay, or nil when stopped or when a restart is already scheduled.
    @discardableResult
    private func scheduleRestart(_ reason: CaptureRestartReason) -> Duration? {
        guard feed != nil else {
            return nil
        }
        if let pending = pendingRestart {
            // A configuration change is skipped while the engine runs, so a device change
            // that comes in behind one must take its place or it is lost.
            if pending == .audioConfigurationChanged {
                pendingRestart = reason
            }
            return nil
        }
        pendingRestart = reason
        let delay = pacer.delay(at: .now)
        controlQueue.asyncAfter(deadline: .now() + CaptureSupport.dispatchInterval(delay)) {
            let reason = self.pendingRestart ?? reason
            self.pendingRestart = nil
            self.restart(reason)
        }
        return delay
    }

    private func restart(_ reason: CaptureRestartReason) {
        guard let feed else {
            return
        }
        // The engine stops itself before posting a configuration change. One that is
        // still running was not affected, for example by a change it caused itself.
        if reason == .audioConfigurationChanged, engine?.isRunning == true {
            return
        }
        // A new default input means nothing to a mic that keeps to the built-in one.
        if reason == .inputDeviceChanged, engine?.isRunning == true, let device, device == (try? inputDevice()) {
            return
        }
        stopEngine()
        feed.realign()
        pacer.restarted(at: .now)
        do {
            let info = try startEngine(feeding: feed)
            lastFailure = nil
            CaptureSupport.report(.restarted(.me, reason: reason), to: onEvent)
            Log.capture.notice(
                "Me now on \(info.device, privacy: .private), \(info.nativeFormat, privacy: .public)")
        } catch {
            // Retries repeat the same failure every few seconds, for example while no
            // microphone is plugged in; say it once.
            let message = String(describing: error)
            let isNewFailure = message != lastFailure
            lastFailure = message
            if let retryIn = scheduleRestart(reason), isNewFailure {
                CaptureSupport.report(
                    .restartFailed(.me, reason: reason, error: message, retryIn: retryIn),
                    to: onEvent)
            }
        }
    }
}
