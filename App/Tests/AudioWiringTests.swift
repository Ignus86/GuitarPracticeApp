import AVFoundation
import Testing
import AudioCore
import AudioEngine

/// The iOS audio module on the simulator: catalog, ToneX matching, and the system-event handling
/// driven by synthetic notifications.
@MainActor
struct AudioWiringTests {
    @Test func pluginCatalogCanBeQueried() {
        let plugins = PluginCatalog.effects()
        #expect(plugins.allSatisfy { !$0.id.isEmpty })
    }

    @Test func toneXIsRecognised() {
        #expect(PluginInfo(name: "TONEX", manufacturer: "IK Multimedia", type: 1, subType: 2, manufacturerCode: 3).isToneX)
        #expect(!PluginInfo(name: "AUDelay", manufacturer: "Apple", type: 1, subType: 2, manufacturerCode: 3).isToneX)
    }

    @Test func fakeDeviceIsAvailableToTheApp() throws {
        let io = FakeAudioIO(sampleRate: 48_000, input: [Float](repeating: 0, count: 1024))
        try io.start()
        io.pump(blocks: 2)
        #expect(io.input.read().samples.count == 512)
    }

    @Test func interruptionNotificationBecomesAnEvent() throws {
        // The simulator may have no audio input: skip if the session cannot be configured.
        guard let io = try? RealAudioIO() else { return }
        defer { io.invalidate() }
        var events: [AudioEvent] = []
        io.onEvent = { events.append($0) }
        let session = AVAudioSession.sharedInstance()
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: session,
                                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: session,
                                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                                                   AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])
        #expect(events == [.interrupted, .interruptionEnded(shouldResume: true)])
        #expect(io.latency.sampleRate > 0)
    }
}
