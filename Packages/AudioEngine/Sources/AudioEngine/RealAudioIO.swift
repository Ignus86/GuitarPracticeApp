import AVFoundation
import CoreAudioKit
import AudioCore
import Darwin
import UIKit

public enum AudioEngineError: Error, Sendable {
    case noInput
    case pluginFailed(String)
    case pluginFormat
    case invalidPluginState
    case sampleRateChanged(Double)
}

/// Wraps non-Sendable framework objects crossing a callback boundary we control.
private struct Unchecked<T>: @unchecked Sendable {
    let value: T
}

/// Host clock → seconds without Objective-C calls (safe on the real-time thread).
private struct HostClock: Sendable {
    let secondsPerTick: Double

    init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        secondsPerTick = Double(info.numer) / Double(info.denom) / 1_000_000_000
    }

    func seconds(_ hostTime: UInt64) -> Double { Double(hostTime) * secondsPerTick }
}

/// The real audio system: low-latency session, iRig input, ToneX hosted as AUv3, clean signal read before
/// the plugin with an `AVAudioSinkNode` into the lock-free `TimedSampleRing`, count-in/metronome/guide from
/// the `PlaybackMixer` through an `AVAudioSourceNode`.
///
/// Stream time = host clock in seconds. Input timestamps are corrected by the input latency (when the string
/// was played) and output timestamps by the output latency (when the sound reaches the ears); the calibration
/// measures the small residual (see `LatencyReport`).
///
/// To verify on a device (Alpha 1 checklist): the sink on a fan-out of the input node is called, and with a
/// loopback cable the measured residual is a few ms at both 128 and 256-frame buffers.
@MainActor
public final class RealAudioIO: AudioIO {
    public nonisolated let sampleRate: Double
    public nonisolated let input: TimedSampleRing
    public nonisolated let mixer: PlaybackMixer
    public nonisolated let meter: LevelMeter
    public private(set) var latency: LatencyReport
    public var onEvent: (@MainActor (AudioEvent) -> Void)?

    /// The hosted effect (nil = clean monitoring; also the fallback when the plugin cannot be loaded).
    public private(set) var plugin: AVAudioUnit?
    public private(set) var pluginInfo: PluginInfo?

    /// Monitoring volume of the guitar through the plugin, 0...1.
    public var guitarVolume: Float = 1 { didSet { guitarMixer.outputVolume = guitarVolume } }

    private let preferredBufferFrames: Int
    private let session = AVAudioSession.sharedInstance()
    private let clock = HostClock()
    private var engine = AVAudioEngine()
    private var guitarMixer = AVAudioMixerNode()
    private var pluginAdapter = AVAudioMixerNode()
    private var sink: AVAudioSinkNode?
    private var source: AVAudioSourceNode?
    private let inputFrames = AtomicCounter()
    private var lastSeenFrames: Int64 = 0
    private var stallReported = false
    private var stallTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var running = false
    private var inputLost = false

    /// Requests the microphone permission (asked once; the Info.plist explains why).
    public static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    public init(preferredBufferFrames: Int = 128, meter: LevelMeter = LevelMeter()) throws {
        self.preferredBufferFrames = preferredBufferFrames
        self.meter = meter
        let session = AVAudioSession.sharedInstance()
        try Self.configure(session, bufferFrames: preferredBufferFrames)
        sampleRate = session.sampleRate
        input = TimedSampleRing(capacity: Int(2 * session.sampleRate), sampleRate: session.sampleRate)
        mixer = PlaybackMixer(sampleRate: session.sampleRate)
        latency = LatencyReport(sampleRate: session.sampleRate, ioBufferDuration: session.ioBufferDuration,
                                inputLatency: session.inputLatency, outputLatency: session.outputLatency)
        engine.attach(guitarMixer)
        engine.attach(pluginAdapter)
        observeSystem()
    }

    /// 48 kHz, the smallest buffer the hardware accepts, measurement mode (minimal system processing),
    /// USB interface (iRig) preferred. Called again on every (re)start, so the session is reactivated
    /// after interruptions.
    private static func configure(_ session: AVAudioSession, bufferFrames: Int) throws {
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
        try session.setPreferredSampleRate(48_000)
        try session.setPreferredIOBufferDuration(Double(bufferFrames) / 48_000)
        try session.setActive(true)
        if let usb = session.availableInputs?.first(where: { $0.portType == .usbAudio }) {
            try? session.setPreferredInput(usb)
        }
    }

    public nonisolated var streamTime: Double { clock.seconds(mach_absolute_time()) }

    /// True when an external (USB) interface such as the iRig is the input.
    public var hasExternalInput: Bool {
        session.currentRoute.inputs.contains { $0.portType == .usbAudio }
    }

    /// Removes the system observers (call before releasing the object).
    public func invalidate() {
        stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    // MARK: - Start / stop

    public func start() throws {
        guard !running else { return }
        try Self.configure(session, bufferFrames: preferredBufferFrames)
        try buildGraph()
        engine.prepare()
        try engine.start()
        running = true
        inputLost = false
        stallReported = false
        lastSeenFrames = -1                                   // first check only records the counter
        stallTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkStall() }
        }
    }

    public func stop() {
        stallTimer?.invalidate()
        stallTimer = nil
        engine.stop()
        running = false
    }

    // MARK: - Graph

    /// input ─┬─ sink (clean signal → ring buffer, meter)
    ///        └─ adapter (format for the plugin) ─ plugin (ToneX) ─ guitarMixer ─┐
    /// source (count-in, metronome, guide) ──────────────────────────────────────┴─ mainMixer → output
    private func buildGraph() throws {
        let inputNode = engine.inputNode
        let inFormat = inputNode.outputFormat(forBus: 0)
        guard inFormat.channelCount > 0, inFormat.sampleRate > 0 else { throw AudioEngineError.noInput }
        // The ring and the mixer place samples at a fixed rate: a different hardware rate needs a new object.
        guard abs(inFormat.sampleRate - sampleRate) < 1 else { throw AudioEngineError.sampleRateChanged(inFormat.sampleRate) }

        latency = LatencyReport(sampleRate: session.sampleRate, ioBufferDuration: session.ioBufferDuration,
                                inputLatency: session.inputLatency, outputLatency: session.outputLatency)
        let inputOffset = session.inputLatency
        let outputOffset = session.outputLatency
        let clock = self.clock

        if let sink { engine.detach(sink) }
        if let source { engine.detach(source) }

        let ring = input, levels = meter, frames = inputFrames
        let newSink = AVAudioSinkNode(receiverBlock: { timestamp, frameCount, bufferList -> OSStatus in
            // Real-time thread: no allocation, no locks, no Objective-C, no logging.
            guard timestamp.pointee.mFlags.contains(.hostTimeValid) else { return noErr }
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
            guard let data = buffers.first?.mData else { return noErr }
            let samples = data.assumingMemoryBound(to: Float.self)
            let count = Int(frameCount)
            let time = clock.seconds(timestamp.pointee.mHostTime) - inputOffset
            ring.write(samples, count: count, time: time)
            levels.measure(samples, count: count)
            frames.add(Int64(count))
            return noErr
        })

        let outFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let playback = mixer
        let newSource = AVAudioSourceNode(format: outFormat) { _, timestamp, frameCount, bufferList -> OSStatus in
            // Real-time thread: no allocation, no locks, no Objective-C, no logging.
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            let count = Int(frameCount)
            let valid = timestamp.pointee.mFlags.contains(.hostTimeValid)
            let time = clock.seconds(timestamp.pointee.mHostTime) + outputOffset
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                data.update(repeating: 0, count: count)
                if valid { playback.render(into: data, frames: count, time: time) }
            }
            return noErr
        }

        engine.attach(newSink)
        engine.attach(newSource)
        sink = newSink
        source = newSource

        if let plugin {
            // The adapter converts the interface's channel layout to what the plugin expects.
            engine.connect(inputNode, to: [AVAudioConnectionPoint(node: newSink, bus: 0),
                                           AVAudioConnectionPoint(node: pluginAdapter, bus: 0)],
                           fromBus: 0, format: inFormat)
            engine.connect(pluginAdapter, to: plugin, format: plugin.inputFormat(forBus: 0))
            engine.connect(plugin, to: guitarMixer, format: plugin.outputFormat(forBus: 0))
        } else {
            engine.connect(inputNode, to: [AVAudioConnectionPoint(node: newSink, bus: 0),
                                           AVAudioConnectionPoint(node: guitarMixer, bus: 0)],
                           fromBus: 0, format: inFormat)
        }
        engine.connect(guitarMixer, to: engine.mainMixerNode, format: nil)
        engine.connect(newSource, to: engine.mainMixerNode, format: outFormat)
        guitarMixer.outputVolume = guitarVolume
    }

    // MARK: - Plugin (ToneX)

    /// Loads an effect plugin into the guitar path (replacing the current one). If it cannot be loaded or its
    /// format is unusable, the current setup is kept and the error is thrown (the app can practise clean).
    public func loadPlugin(_ info: PluginInfo, state: Data? = nil) async throws {
        let box: Unchecked<AVAudioUnit> = try await withCheckedThrowingContinuation { continuation in
            AVAudioUnit.instantiate(with: info.componentDescription, options: .loadOutOfProcess) { unit, error in
                if let unit {
                    continuation.resume(returning: Unchecked(value: unit))
                } else {
                    continuation.resume(throwing: AudioEngineError.pluginFailed(error.map { "\($0)" } ?? "unknown"))
                }
            }
        }
        let unit = box.value
        // Validate before touching the running graph: an unusable format would raise an exception in connect.
        let inputFormat = unit.inputFormat(forBus: 0), outputFormat = unit.outputFormat(forBus: 0)
        guard inputFormat.channelCount > 0, outputFormat.channelCount > 0, inputFormat.sampleRate > 0 else {
            throw AudioEngineError.pluginFormat
        }
        let wasRunning = running
        if wasRunning { stop() }
        if let plugin { engine.detach(plugin) }
        engine.attach(unit)
        plugin = unit
        pluginInfo = info
        if let state { try? restorePluginState(state) }
        if wasRunning { try start() } else { try buildGraph() }
    }

    /// Removes the plugin: the guitar is monitored clean.
    public func removePlugin() throws {
        let wasRunning = running
        if wasRunning { stop() }
        if let plugin { engine.detach(plugin) }
        plugin = nil
        pluginInfo = nil
        if wasRunning { try start() }
    }

    /// The plugin's own editor (preset choice), to embed in the app's UI.
    public func pluginViewController() async -> UIViewController? {
        guard let unit = plugin?.auAudioUnit else { return nil }
        let box: Unchecked<UIViewController?> = await withCheckedContinuation { continuation in
            unit.requestViewController { controller in
                continuation.resume(returning: Unchecked(value: controller))
            }
        }
        return box.value
    }

    /// The plugin's full state (preset and parameters), to remember between launches.
    public func pluginState() -> Data? {
        guard let state = plugin?.auAudioUnit.fullState else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
    }

    public func restorePluginState(_ data: Data) throws {
        guard let state = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw AudioEngineError.invalidPluginState
        }
        plugin?.auAudioUnit.fullState = state
    }

    // MARK: - System events

    private func observeSystem() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init(rawValue:))
            let resume = options?.contains(.shouldResume) ?? false
            MainActor.assumeIsolated {
                switch type {
                case .began: self?.handleInterruptionBegan()
                case .ended: self?.onEvent?(.interruptionEnded(shouldResume: resume))
                default: break
                }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            MainActor.assumeIsolated { self?.handleRouteChange(reason) }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] note in
            let fromOurEngine = Unchecked(value: note.object as AnyObject?)
            MainActor.assumeIsolated {
                guard let self, fromOurEngine.value === self.engine else { return }
                self.restartAfterConfigurationChange()
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildAfterMediaReset() }
        })
    }

    private func handleInterruptionBegan() {
        stop()
        onEvent?(.interrupted)
    }

    private func handleRouteChange(_ reason: AVAudioSession.RouteChangeReason?) {
        switch reason {
        case .oldDeviceUnavailable where !hasExternalInput:
            // iRig unplugged: never continue on the built-in mic and speaker (feedback); wait for it.
            inputLost = true
            stop()
            onEvent?(.inputLost)
        case .newDeviceAvailable where inputLost:
            // Interface plugged back in: `start` re-prefers the USB input.
            guard session.availableInputs?.contains(where: { $0.portType == .usbAudio }) == true else { return }
            do {
                try start()
                onEvent?(.inputRestored)
            } catch {
                report(error)
            }
        default:
            break
        }
    }

    /// The engine stopped itself after a hardware format change: rebuild and restart (never while the input is lost).
    private func restartAfterConfigurationChange() {
        let wasRunning = running
        stop()
        guard wasRunning, !inputLost else { return }
        do {
            try start()
            onEvent?(.configurationChanged)
        } catch {
            report(error)
        }
    }

    /// Media services were reset: every audio object is invalid. Recreate the engine and reload the plugin
    /// with its saved state.
    private func rebuildAfterMediaReset() {
        let wasRunning = running
        let info = pluginInfo
        let state = pluginState()
        stallTimer?.invalidate()
        stallTimer = nil
        running = false
        plugin = nil
        pluginInfo = nil
        sink = nil
        source = nil
        engine = AVAudioEngine()
        guitarMixer = AVAudioMixerNode()
        pluginAdapter = AVAudioMixerNode()
        engine.attach(guitarMixer)
        engine.attach(pluginAdapter)
        Task { @MainActor in
            do {
                if let info { try? await self.loadPlugin(info, state: state) }
                if wasRunning { try self.start() }
                self.onEvent?(.configurationChanged)
            } catch {
                self.report(error)
            }
        }
    }

    private func report(_ error: Error) {
        if case AudioEngineError.sampleRateChanged(let rate) = error {
            onEvent?(.sampleRateChanged(rate))
        } else {
            onEvent?(.failed("\(error)"))
        }
    }

    /// No input for a while although running: typically another app (e.g. ToneX standalone) holds the audio.
    /// Reported once per stall.
    private func checkStall() {
        let frames = inputFrames.value
        defer { lastSeenFrames = frames }
        guard running, lastSeenFrames >= 0 else { return }
        if frames == lastSeenFrames {
            if !stallReported { onEvent?(.stalled) }
            stallReported = true
        } else {
            stallReported = false
        }
    }
}
