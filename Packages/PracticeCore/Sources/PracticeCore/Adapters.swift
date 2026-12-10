import PitchDSP
import Scoring
import Timeline

/// Turns clean input audio into note events. `PitchDSP.NoteTranscriber` is the real one;
/// tests can inject a fake. Runs on the analysis thread.
public protocol NoteDetecting: AnyObject {
    /// Feeds samples; returns events and pitch samples confirmed so far. Times are seconds since the first sample.
    func process(_ samples: [Float]) -> (events: [PlayedEvent], pitch: [PitchSample])
    /// Emits what is still waiting (end of a take).
    func flush() -> [PlayedEvent]
}

/// Adapter from `NoteTranscriber` to `NoteDetecting`.
public final class TranscriberDetector: NoteDetecting {
    private let transcriber: NoteTranscriber

    public init(sampleRate: Double, config: PitchDSPConfig, fftFactory: FFTFactory = RadixTwoFFT.factory) {
        transcriber = NoteTranscriber(sampleRate: sampleRate, config: config, fftFactory: fftFactory)
    }

    public func process(_ samples: [Float]) -> (events: [PlayedEvent], pitch: [PitchSample]) {
        let t = transcriber.process(samples)
        return (t.notes.map(ScoringAdapter.event), t.frames.compactMap { f in f.midi.map { PitchSample(time: f.time, midi: $0) } })
    }

    public func flush() -> [PlayedEvent] { transcriber.flush().map(ScoringAdapter.event) }
}

/// Conversions between module types (Scoring knows nothing about tablature or audio).
public enum ScoringAdapter {
    public static func notes(_ timeline: Timeline) -> [ScoringNote] {
        timeline.notes.map {
            ScoringNote(id: $0.id, time: $0.time, duration: $0.duration, onsetPitch: $0.onsetPitch, targetPitch: $0.targetPitch,
                        isLegato: $0.attack == .legato, isScored: $0.isScored, barIndex: $0.barIndex)
        }
    }

    public static func event(_ note: DetectedNote) -> PlayedEvent {
        let kind: PlayedEvent.Kind = switch note.kind {
        case .attack: .attack
        case .pitchChange: .pitchChange
        case .glide: .glide
        }
        return PlayedEvent(time: note.time, midi: note.midi, kind: kind)
    }
}
