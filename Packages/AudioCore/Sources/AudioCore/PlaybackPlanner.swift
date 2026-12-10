import Foundation
import PracticeCore
import TabSynth
import Timeline

/// Turns a `PracticeSchedule` into pre-rendered tracks for the `PlaybackMixer` (off the real-time thread):
/// count-in clicks (once), metronome clicks and the guide guitar (one pass, repeated every pass).
public struct PlaybackPlanner: Sendable {
    public let sampleRate: Double
    public let synth: TabSynthConfig

    public init(sampleRate: Double, synth: TabSynthConfig = TabSynthConfig()) {
        self.sampleRate = sampleRate
        self.synth = synth
    }

    public struct Tracks: Sendable {
        public var countIn: ScheduledAudio?
        public var metronome: ScheduledAudio?
        public var guide: ScheduledAudio?
    }

    public func tracks(for schedule: PracticeSchedule) -> Tracks {
        let repeats = schedule.passCount ?? 0
        let firstPass = schedule.firstPassStart
        let nextPass = schedule.passStart(1)

        var tracks = Tracks()
        let countInClicks = schedule.clicks(from: schedule.takeStart, to: firstPass).filter(\.isCountIn)
        if !countInClicks.isEmpty {
            tracks.countIn = ScheduledAudio(start: schedule.takeStart,
                                            samples: render(clicks: countInClicks, from: schedule.takeStart, length: firstPass - schedule.takeStart))
        }
        if schedule.metronome {
            let clicks = schedule.clicks(from: firstPass, to: nextPass).filter { !$0.isCountIn }
            tracks.metronome = ScheduledAudio(start: firstPass, samples: render(clicks: clicks, from: firstPass, length: schedule.passDuration),
                                              period: schedule.passDuration, repeats: repeats)
        }
        if schedule.guide {
            let notes = schedule.guide(from: firstPass, to: nextPass).map { n -> PerformedNote in
                var shifted = n
                shifted.time -= firstPass
                return shifted
            }
            let audio = TabSynth(sampleRate: sampleRate, config: synth).render(notes, duration: schedule.passDuration)
            tracks.guide = ScheduledAudio(start: firstPass, samples: audio, period: schedule.passDuration, repeats: repeats)
        }
        return tracks
    }

    /// Publishes the tracks of a schedule into a mixer (nil tracks clear the slot).
    public func apply(_ schedule: PracticeSchedule, to mixer: PlaybackMixer, now: Double) {
        let t = tracks(for: schedule)
        mixer.set(t.countIn, for: .countIn, now: now)
        mixer.set(t.metronome, for: .metronome, now: now)
        mixer.set(t.guide, for: .guide, now: now)
    }

    /// Short percussive click: higher and louder on downbeats.
    func render(clicks: [ScheduledClick], from start: Double, length: Double) -> [Float] {
        var out = [Float](repeating: 0, count: max(0, Int((length * sampleRate).rounded())))
        let clickLength = Int(0.03 * sampleRate)
        for click in clicks {
            let frequency = click.isDownbeat ? 2000.0 : 1300.0
            let level: Float = click.isDownbeat ? 0.6 : 0.4
            let first = Int(((click.time - start) * sampleRate).rounded())
            for i in 0..<clickLength where first + i >= 0 && first + i < out.count {
                let t = Double(i) / sampleRate
                out[first + i] += level * Float(sin(2 * Double.pi * frequency * t) * exp(-t / 0.006))
            }
        }
        return out
    }
}
