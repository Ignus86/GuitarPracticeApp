import AVFoundation
import CoreAudioKit
import AudioCore
import Darwin
import UIKit

public enum AudioEngineError: Error, Sendable {
    case noInput
    case pluginFailed(String)
    case invalidPluginState
}

/// Wraps non-Sendable framework objects crossing a callback boundary we control.
private struct Unchecked<T>: @unchecked Sendable {
    let value: T
}

/// The real audio system: low-latency session, iRig input, ToneX hosted as AUv3, clean signal read before
/// the plugin with an `AVAudioSinkNode` into the lock-free `TimedSampleRing`, clicks and guide from the
/// `PlaybackMixer` through an `AVAudioSourceNode`.
///
/// Stream time = host clock in seconds, corrected so that input timestamps mean "when the string was played"
/// (minus input latency) and output timestamps mean "when the sound reaches the ears" (plus output latency).
/// The calibration measures whatever is left.
@MainActor
public final class RealAudioIO: AudioIO {
    public nonisolated let sampleRate: Double
    public nonisolated let input: TimedSampleRing
    public nonisolated let mixer: PlaybackMixer
    public nonisolated let meter = LevelMeter()
    public private(set) var latency: LatencyReport
    public var onEvent: (@MainActor (AudioEvent) -> Void)?

    /// The hosted effect (nil = clean monitoring).
    public private(set) var plugin: AVAudioUnit?
    public private(set) var pluginInfo: PluginInfo?

    /// Monitoring volumes (0...1): guitar through the plugin, and clicks + guide together.
    public var guitarVolume: Float = 1 { didSet { guitarMixer.outputVolume = guitarVolume } }
    public var playbackVolume: Float = 1 { didSet { source?.volume = playbackVolume } }

    private let session = AVAudioSession.sharedInstance()
    private let engine = AVAudioEngine()
    private let guitarMixer = AVAudioMixerNode()
    private var sink: AVAudioSinkNode?
    private var source: AVAudioSourceNode?
    private let inputFrames = AtomicCounter()
    private var lastSeenFrames: Int64 = 0
    private var stallTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var running = false

    /// Requests the microphone permission (asked once; the Info.plist explains why).
    public static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// Configures the session (48 kHz, smallest buffer the hardware accepts, measurement mode, iRig preferred).
    public init(preferredBufferFrames: Int = 128) throws {
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
        try session.setPreferredSampleRate(48_000)
        try session.setPreferredIOBufferDuration(Double(preferredBufferFrames) / 48_000)
        try session.setActive(true)
        if let usb = session.availableInputs?.first(where: { $0.portType == .usbAudio }) {
            try? session.setPreferredInput(usb)
        }
        sampleRate = session.sampleRate
        input = TimedSampleRing(capacity: Int(2 * session.sampleRate), sampleRate: session.sampleRate)
        mixer = PlaybackMixer(sampleRate: session.sampleRate)
        latency = LatencyReport(sampleRate: session.sampleRate, ioBufferDuration: session.ioBufferDuration,
                                inputLatency: session.inputLatency, outputLatency: session.outputLatency)
        engine.attach(guitarMixer)
        observeSystem()
    }

    public nonisolated var streamTime: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    /// True when an external (USB) interface such as the iRig is the input.
    public var hasExternalInput: Bool {
        session.currentRoute.inputs.contains { $0.portType == .usbAudio }
    }

    // MARK: - Start / stop

    public func start() throws {
        guard !running else { return }
        try buildGraph()
        engine.prepare()
        try engine.start()
        running = true
        lastSeenFrames = inputFrames.value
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
    ///        └─ plugin (ToneX) ─ guitarMixer ─┐
    /// source (clicks + guide) ───────────────┴─ mainMixer → output
    private func buildGraph() throws {
        let inputNode = engine.inputNode
        let inFormat = inputNode.outputFormat(forBus: 0)
        guard inFormat.channelCount > 0, inFormat.sampleRate > 0 else { throw AudioEngineError.noInput }

        latency = LatencyReport(sampleRate: session.sampleRate, ioBufferDuration: session.ioBufferDuration,
                                inputLatency: session.inputLatency, outputLatency: session.outputLatency)
        let inputOffset = session.inputLatency
        let outputOffset = session.outputLatency + session.ioBufferDuration

        if let sink { engine.detach(sink) }
        if let source { engine.detach(source) }

        let ring = input, levels = meter, frames = inputFrames
        let newSink = AVAudioSinkNode { timestamp, frameCount, bufferList -> OSStatus in
            // Real-time thread: no allocation, no locks, no logging.
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
            guard let data = buffers.first?.mData else { return noErr }
            let samples = data.assumingMemoryBound(to: Float.self)
            let count = Int(frameCount)
            let time = AVAudioTime.seconds(forHostTime: timestamp.pointee.mHostTime) - inputOffset
            ring.write(samples, count: count, time: time)
            levels.measure(samples, count: count)
            frames.add(Int64(count))
            return noErr
        }

        let outFormat = AVAudioFormat(standardFormatWithSampleRate: session.sampleRate, channels: 1)!
        let playback = mixer
        let newSource = AVAudioSourceNode(format: outFormat) { _, timestamp, frameCount, bufferList -> OSStatus in
            // Real-time thread: no allocation, no locks, no logging.
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            let count = Int(frameCount)
            let time = AVAudioTime.seconds(forHostTime: timestamp.pointee.mHostTime) + outputOffset
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                data.update(repeating: 0, count: count)
                playback.render(into: data, frames: count, time: time)
            }
            return noErr
        }

        engine.attach(newSink)
        engine.attach(newSource)
        sink = newSink
        source = newSource

        let guitarEntry: AVAudioNode = plugin ?? guitarMixer
        engine.connect(inputNode, to: [AVAudioConnectionPoint(node: newSink, bus: 0),
                                       AVAudioConnectionPoint(node: guitarEntry, bus: 0)],
                       fromBus: 0, format: inFormat)
        if let plugin {
            engine.connect(plugin, to: guitarMixer, format: nil)
        }
        engine.connect(guitarMixer, to: engine.mainMixerNode, format: nil)
        engine.connect(newSource, to: engine.mainMixerNode, format: outFormat)
        guitarMixer.outputVolume = guitarVolume
        newSource.volume = playbackVolume
    }

    // MARK: - Plugin (ToneX)

    /// Loads an effect plugin into the guitar path (replacing the current one) and restarts the engine.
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
        let wasRunning = running
        if wasRunning { stop() }
        if let plugin { engine.detach(plugin) }
        let unit = box.value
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
            MainActor.assumeIsolated {
                if reason == .oldDeviceUnavailable { self?.onEvent?(.inputLost) }
            }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            // The engine stopped itself; rebuild the connections with the new formats and restart.
            MainActor.assumeIsolated { self?.restartAfterConfigurationChange() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartAfterConfigurationChange() }
        })
    }

    private func handleInterruptionBegan() {
        running = false
        stallTimer?.invalidate()
        stallTimer = nil
        onEvent?(.interrupted)
    }

    private func restartAfterConfigurationChange() {
        let wasRunning = running
        running = false
        stallTimer?.invalidate()
        stallTimer = nil
        if wasRunning { try? start() }
        onEvent?(.configurationChanged)
    }

    /// No input for a while although running: typically another app (e.g. ToneX standalone) holds the audio.
    private func checkStall() {
        let frames = inputFrames.value
        if running && frames == lastSeenFrames { onEvent?(.stalled) }
        lastSeenFrames = frames
    }
}
