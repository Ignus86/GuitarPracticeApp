import Testing
import AudioCore
import AudioEngine

/// Smoke tests: the iOS audio module links and its catalog can be queried on the simulator.
@MainActor
struct AudioWiringTests {
    @Test func pluginCatalogCanBeQueried() {
        let plugins = PluginCatalog.effects()
        #expect(plugins.allSatisfy { !$0.id.isEmpty })
    }

    @Test func fakeDeviceIsAvailableToTheApp() throws {
        let io = FakeAudioIO(sampleRate: 48_000, input: [Float](repeating: 0, count: 1024))
        try io.start()
        io.pump(blocks: 2)
        #expect(io.input.read().samples.count == 512)
    }
}
