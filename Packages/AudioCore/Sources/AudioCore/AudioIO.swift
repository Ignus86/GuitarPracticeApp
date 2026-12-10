import Foundation

/// Events from the audio system that the practice flow reacts to.
public enum AudioEvent: Sendable, Hashable {
    /// A call or another app took the audio: pause.
    case interrupted
    /// The interruption ended (the system suggests resuming).
    case interruptionEnded(shouldResume: Bool)
    /// The input interface was unplugged: pause; the engine stays stopped until it comes back.
    case inputLost
    /// The input interface is back (the engine was restarted on it).
    case inputRestored
    /// Hardware format changed: the engine was restarted.
    case configurationChanged
    /// The hardware sample rate changed: the app must create a new audio object.
    case sampleRateChanged(Double)
    /// The audio stopped delivering (e.g. the plugin's own app holds the audio in the background).
    case stalled
    /// Restarting failed; the message is for diagnostics.
    case failed(String)
}

/// Latencies reported by the system.
///
/// Contract: stream times from an `AudioIO` are already corrected with these values (input timestamps mean
/// "when the string was played", output times "when the sound reaches the ears"). `PracticeSession.latency`
/// is only the *residual* measured by the calibration (usually a few ms), never these values.
public struct LatencyReport: Sendable, Hashable {
    public var sampleRate: Double
    public var ioBufferDuration: Double
    public var inputLatency: Double
    public var outputLatency: Double

    public init(sampleRate: Double, ioBufferDuration: Double, inputLatency: Double, outputLatency: Double) {
        self.sampleRate = sampleRate
        self.ioBufferDuration = ioBufferDuration
        self.inputLatency = inputLatency
        self.outputLatency = outputLatency
    }

    /// For display only ("latenza reale" in the settings): what the hardware adds end to end.
    public var displayedRoundTrip: Double { inputLatency + outputLatency + ioBufferDuration }

    /// How far ahead of `streamTime` audio must be scheduled to be heard completely.
    public var scheduleLead: Double { outputLatency + 2 * ioBufferDuration }
}

/// What the practice flow needs from the audio system. The iOS AudioEngine implements it with
/// AVAudioEngine; `FakeAudioIO` implements it for tests and the simulator.
///
/// Control (start, stop, volumes, events) happens on the main actor. The `nonisolated` members are safe from
/// any thread: the analysis thread reads `input`, `meter` and `streamTime`; tracks go into `mixer`.
@MainActor
public protocol AudioIO: AnyObject {
    nonisolated var sampleRate: Double { get }
    /// Clean (pre-effects) input, with capture timestamps in stream time.
    nonisolated var input: TimedSampleRing { get }
    /// Count-in, metronome, guide and backing track output.
    nonisolated var mixer: PlaybackMixer { get }
    nonisolated var meter: LevelMeter { get }
    /// Current stream time (seconds, the clock shared by input and output).
    nonisolated var streamTime: Double { get }
    var latency: LatencyReport { get }
    /// Monitoring volume of the guitar (through the plugin), 0...1.
    var guitarVolume: Float { get set }
    func start() throws
    func stop()
    /// Called with every audio event, on the main actor.
    var onEvent: (@MainActor (AudioEvent) -> Void)? { get set }
}

extension AudioIO {
    /// Earliest stream time at which something scheduled now is heard from its first sample:
    /// output latency, two buffers, plus `margin` for rendering the tracks.
    public nonisolated func earliestScheduleTime(lead: Double, margin: Double = 0.1) -> Double {
        streamTime + lead + margin
    }

    /// The volume sliders of the practice screen: guitar through ToneX, metronome incl. count-in, guide, backing track.
    public func setVolumes(guitar: Float, metronome: Float, guide: Float, backing: Float) {
        guitarVolume = guitar
        mixer.setGain(metronome, for: .countIn)
        mixer.setGain(metronome, for: .metronome)
        mixer.setGain(guide, for: .guide)
        mixer.setGain(backing, for: .backingLead)
        mixer.setGain(backing, for: .backing)
    }
}

/// Audio "device" for tests and the simulator. `pump` advances time by blocks: it writes the next input
/// samples into the ring and renders the mixer into `output`, like the real-time callbacks would.
/// The simulated hardware latencies shift times exactly as on a device (and are reported in `latency`).
@MainActor
public final class FakeAudioIO: AudioIO {
    public nonisolated let sampleRate: Double
    public nonisolated let input: TimedSampleRing
    public nonisolated let mixer: PlaybackMixer
    public nonisolated let meter = LevelMeter()
    public let blockSize: Int
    public var latency: LatencyReport
    public var guitarVolume: Float = 1
    public var onEvent: (@MainActor (AudioEvent) -> Void)?
    /// What the listener heard (mixer output, after the simulated output latency), for tests.
    public private(set) var output: [Float] = []
    /// False in the simulator: the output is not kept (it would grow without limit).
    public var keepsOutput = true
    public private(set) var isRunning = false

    private var source: [Float]
    private var sourcePosition = 0
    private nonisolated let frame = AtomicCounter()
    private nonisolated let startTime: Double
    private var outputBlock: [Float]
    private var realtimeTask: Task<Void, Never>?

    /// - Parameters:
    ///   - input: what the guitar plays, from stream time `startTime`.
    ///   - inputLatency / outputLatency: simulated hardware latencies (reported, and compensated like a device does).
    public init(sampleRate: Double = 48_000, input: [Float] = [], blockSize: Int = 256, startTime: Double = 0,
                ringSeconds: Double = 2, inputLatency: Double = 0, outputLatency: Double = 0) {
        self.sampleRate = sampleRate
        self.blockSize = blockSize
        self.startTime = startTime
        // What the guitar played reaches the ring `inputLatency` later: prepend that much silence.
        source = [Float](repeating: 0, count: Int((inputLatency * sampleRate).rounded())) + input
        self.input = TimedSampleRing(capacity: Int(ringSeconds * sampleRate), sampleRate: sampleRate)
        mixer = PlaybackMixer(sampleRate: sampleRate)
        outputBlock = [Float](repeating: 0, count: blockSize)
        latency = LatencyReport(sampleRate: sampleRate, ioBufferDuration: Double(blockSize) / sampleRate,
                                inputLatency: inputLatency, outputLatency: outputLatency)
    }

    /// Fake device playing a WAV file as the guitar (simulator, UI tests, real recordings in tests).
    public convenience init?(wav data: Data, blockSize: Int = 256) {
        guard let file = WAVFile.samples(from: data) else { return nil }
        self.init(sampleRate: Double(file.sampleRate), input: file.samples, blockSize: blockSize)
    }

    public nonisolated var streamTime: Double {
        startTime + Double(frame.value) / sampleRate
    }

    public func start() throws { isRunning = true }

    public func stop() {
        isRunning = false
        realtimeTask?.cancel()
        realtimeTask = nil
    }

    /// Appends more guitar input.
    public func feed(_ samples: [Float]) { source += samples }

    /// Advances by `blocks` audio callbacks.
    public func pump(blocks: Int = 1) {
        guard isRunning else { return }
        let inputDelay = latency.inputLatency, outputDelay = latency.outputLatency
        for _ in 0..<blocks {
            let now = streamTime
            var block = [Float](repeating: 0, count: blockSize)
            let available = min(blockSize, source.count - sourcePosition)
            if available > 0 {
                for i in 0..<available { block[i] = source[sourcePosition + i] }
                sourcePosition += available
            }
            block.withUnsafeBufferPointer { p in
                meter.measure(p.baseAddress!, count: blockSize)
                // Same correction as the device: captured now, played `inputLatency` earlier.
                input.write(p.baseAddress!, count: blockSize, time: now - inputDelay)
            }
            for i in 0..<blockSize { outputBlock[i] = 0 }
            // Rendered now, heard `outputLatency` later.
            outputBlock.withUnsafeMutableBufferPointer { mixer.render(into: $0.baseAddress!, frames: blockSize, time: now + outputDelay) }
            if keepsOutput { output += outputBlock }
            frame.add(Int64(blockSize))
        }
    }

    /// Simulator: pumps blocks at real-time pace until stopped.
    public func runInRealTime() {
        realtimeTask?.cancel()
        let blockDuration = Double(blockSize) / sampleRate
        realtimeTask = Task { @MainActor [weak self] in
            let start = Date()
            var pumped = 0
            while !Task.isCancelled, let self {
                let due = Int(Date().timeIntervalSince(start) / blockDuration)
                if due > pumped {
                    self.pump(blocks: due - pumped)
                    pumped = due
                }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
        }
    }

    /// Simulates an audio event (interruption, unplug...).
    public func send(_ event: AudioEvent) { onEvent?(event) }
}
