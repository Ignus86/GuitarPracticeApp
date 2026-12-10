import CAtomics

/// Events from the audio system that the practice flow reacts to.
public enum AudioEvent: Sendable, Hashable {
    /// A call or another app took the audio: pause.
    case interrupted
    /// The interruption ended (the system suggests resuming).
    case interruptionEnded(shouldResume: Bool)
    /// The input interface was unplugged: pause and wait.
    case inputLost
    /// Hardware format changed: the engine was restarted.
    case configurationChanged
    /// The audio stopped delivering (e.g. the plugin's own app grabbed the audio in the background).
    case stalled
}

/// Latencies reported by the system (the calibration measures the real round trip on top of these).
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

    public var roundTrip: Double { inputLatency + outputLatency + 2 * ioBufferDuration }
}

/// What the practice flow needs from the audio system. The iOS AudioEngine implements it with
/// AVAudioEngine; `FakeAudioIO` implements it from a buffer for tests and the simulator.
///
/// Control (start, stop, events) happens on the main actor. The members marked `nonisolated` are safe
/// from any thread: the analysis thread reads `input`, `meter` and `streamTime` and schedules into `mixer`.
@MainActor
public protocol AudioIO: AnyObject {
    nonisolated var sampleRate: Double { get }
    /// Clean (pre-effects) input, with capture timestamps in stream time.
    nonisolated var input: TimedSampleRing { get }
    /// Metronome, count-in and guide output.
    nonisolated var mixer: PlaybackMixer { get }
    nonisolated var meter: LevelMeter { get }
    /// Current stream time (seconds, the clock shared by input and output).
    nonisolated var streamTime: Double { get }
    var latency: LatencyReport { get }
    func start() throws
    func stop()
    /// Called with every audio event, on the main actor.
    var onEvent: (@MainActor (AudioEvent) -> Void)? { get set }
}

/// Deterministic audio "device" for tests and the simulator: `pump` advances time by blocks, writes the
/// next input samples into the ring and renders the mixer into `output`, like the real-time callbacks would.
@MainActor
public final class FakeAudioIO: AudioIO {
    public nonisolated let sampleRate: Double
    public nonisolated let input: TimedSampleRing
    public nonisolated let mixer: PlaybackMixer
    public nonisolated let meter = LevelMeter()
    public let blockSize: Int
    public var latency: LatencyReport
    public var onEvent: (@MainActor (AudioEvent) -> Void)?
    /// Everything the mixer played, for tests.
    public private(set) var output: [Float] = []
    public private(set) var isRunning = false

    private var source: [Float]
    private var sourcePosition = 0
    private nonisolated let frame = AtomicCounter()
    private nonisolated let startTime: Double
    private var outputBlock: [Float]

    /// - Parameters:
    ///   - input: samples the "guitar" produces, from stream time `startTime`.
    public init(sampleRate: Double = 48_000, input: [Float] = [], blockSize: Int = 256, startTime: Double = 0,
                ringSeconds: Double = 2) {
        self.sampleRate = sampleRate
        self.blockSize = blockSize
        self.startTime = startTime
        source = input
        self.input = TimedSampleRing(capacity: Int(ringSeconds * sampleRate), sampleRate: sampleRate)
        mixer = PlaybackMixer(sampleRate: sampleRate)
        outputBlock = [Float](repeating: 0, count: blockSize)
        latency = LatencyReport(sampleRate: sampleRate, ioBufferDuration: Double(blockSize) / sampleRate, inputLatency: 0, outputLatency: 0)
    }

    public nonisolated var streamTime: Double {
        startTime + Double(frame.value) / sampleRate
    }

    public func start() throws { isRunning = true }
    public func stop() { isRunning = false }

    /// Appends more "guitar" input (e.g. rendered per pass).
    public func feed(_ samples: [Float]) { source += samples }

    /// Advances by `blocks` audio callbacks.
    public func pump(blocks: Int = 1) {
        guard isRunning else { return }
        for _ in 0..<blocks {
            let time = streamTime
            var block = [Float](repeating: 0, count: blockSize)
            let available = min(blockSize, source.count - sourcePosition)
            if available > 0 {
                for i in 0..<available { block[i] = source[sourcePosition + i] }
                sourcePosition += available
            }
            block.withUnsafeBufferPointer { p in
                meter.measure(p.baseAddress!, count: blockSize)
                input.write(p.baseAddress!, count: blockSize, time: time)
            }
            for i in 0..<blockSize { outputBlock[i] = 0 }
            outputBlock.withUnsafeMutableBufferPointer { mixer.render(into: $0.baseAddress!, frames: blockSize, time: time) }
            output += outputBlock
            frame.add(Int64(blockSize))
        }
    }

    /// Simulates an audio event (interruption, unplug...).
    public func send(_ event: AudioEvent) { onEvent?(event) }
}
