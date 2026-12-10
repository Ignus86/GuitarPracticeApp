import AudioCore
import Foundation
import Observation
import Persistence
import PracticeCore
import TabImport
import AudioEngine
import TabModel

/// App-wide state shared by the screens: library, settings and the audio device. Glue only: every rule lives
/// in the modules (Persistence, PracticeCore, AudioCore, AudioEngine).
@MainActor
@Observable
final class AppModel {
    let store: FilePracticeStore
    let library: SongLibrary
    let config: PracticeConfig
    let isUITesting: Bool

    private(set) var songs: [SongEntry] = []
    var settings = AppSettings()
    var lastSession: LastSession?
    /// Message shown in an alert (import errors, audio problems, store warnings).
    var alert: AppAlert?
    /// Song to open after an import or a restore.
    var openSongID: String?
    /// Phrase to open in the practice screen at launch ("one tap and play").
    var resumePhrase: Phrase?
    /// Hidden diagnostic mode (records the clean input of every take).
    var diagnostics = false
    /// Increases at every change of a backing track: practice screens rebuild their runner when it differs.
    private(set) var backingRevision = 0
    @ObservationIgnored private var backingWrite: Task<Void, Never>?

    private(set) var audio: (any AudioIO)?
    @ObservationIgnored private var creatingDevice = false
    @ObservationIgnored private var deviceWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var settingsWrite: Task<Void, Never>?
    var realAudio: RealAudioIO? { audio as? RealAudioIO }

    init(store: FilePracticeStore, library: SongLibrary, config: PracticeConfig, isUITesting: Bool) {
        self.store = store
        self.library = library
        self.config = config
        self.isUITesting = isUITesting
    }

    // MARK: - Launch

    func load() async {
        songs = (try? await store.songs()) ?? []
        settings = (try? await store.appSettings()) ?? AppSettings()
        lastSession = try? await store.lastSession()
        if let warning = await store.warnings.first { alert = .storeWarning(warning) }
        if let last = lastSession, let phrase = try? await store.phrase(id: last.phraseID) {
            resumePhrase = phrase
        }
    }

    // MARK: - Library

    func importFile(at url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Files opened from Share / "Apri in" are copied into Documents/Inbox: remove the copy afterwards.
        defer { if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) } }
        do {
            let data = try Data(contentsOf: url)
            let imported = try await library.importFile(data, fileName: url.lastPathComponent)
            songs = (try? await store.songs()) ?? songs
            openSongID = imported.entry.id
        } catch let error as TabImportError {
            alert = .importFailed(error)
        } catch {
            alert = .importFailedGeneric
        }
    }

    func deleteSong(_ id: String) async {
        do {
            try await store.deleteSong(id: id)
        } catch {
            alert = .saveFailed
        }
        songs = (try? await store.songs()) ?? songs
        lastSession = try? await store.lastSession()
    }

    /// Saves in order: each write waits for the previous one, so the last settings always win.
    func saveSettings() {
        let settings = settings, store = store, previous = settingsWrite
        settingsWrite = Task { @MainActor [weak self] in
            await previous?.value
            do { try await store.saveAppSettings(settings) } catch { self?.alert = .saveFailed }
        }
    }

    // MARK: - Backing track

    /// The saved backing track, after any alignment change still being written.
    func backingTrack(songID: String) async -> BackingTrack? {
        await backingWrite?.value
        return try? await store.backingTrack(songID: songID)
    }

    /// Imports an audio file as the song's backing track (replacing any previous one). The start of the music
    /// is the first guess for bar 1; the user refines it in the alignment screen.
    func importBacking(at url: URL, songID: String) async -> BackingTrack? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Checked on a temporary copy first: a file that cannot be read never replaces a working backing.
        let ext = url.pathExtension.isEmpty ? "audio" : url.pathExtension
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("backing-" + UUID().uuidString + "." + ext)
        defer { try? FileManager.default.removeItem(at: temp) }
        let data: Data
        do {
            data = try await Task.detached(priority: .userInitiated) {
                let data = try Data(contentsOf: url)
                try data.write(to: temp)
                return data
            }.value
        } catch {
            alert = .backingUnreadable
            return nil
        }
        guard let duration = FileBackingRenderer.duration(of: temp) else {
            alert = .backingUnreadable
            return nil
        }
        let start = await FileBackingRenderer.firstSound(in: temp) ?? 0
        let track = BackingTrack(fileName: url.lastPathComponent, duration: duration, offset: start)
        await backingWrite?.value
        do {
            try await store.saveBackingTrack(track, audio: (data, ext), songID: songID)
            backingRevision += 1
            return track
        } catch {
            alert = .saveFailed
            return nil
        }
    }

    /// Alignment changes are written in order (each waits for the previous one); the revision changes at
    /// once so a practice screen knows it must prepare the backing again.
    func saveBacking(_ track: BackingTrack, songID: String) {
        let store = store, previous = backingWrite
        backingRevision += 1
        backingWrite = Task { @MainActor [weak self] in
            await previous?.value
            do { try await store.saveBackingTrack(track, audio: nil, songID: songID) } catch { self?.alert = .saveFailed }
        }
    }

    func deleteBacking(songID: String) async {
        await backingWrite?.value
        do {
            try await store.deleteBackingTrack(songID: songID)
            backingRevision += 1
        } catch {
            alert = .saveFailed
        }
    }

    func remember(phrase: Phrase, settings: PracticeSettings) {
        let session = LastSession(phraseID: phrase.id, settings: settings)
        lastSession = session
        Task { try? await store.saveLastSession(session) }
    }

    // MARK: - Audio

    /// The audio device, created on first use (after the microphone permission). Simulator: a fake device
    /// running in real time with a silent guitar.
    func audioDevice() async -> (any AudioIO)? {
        if let audio { return audio }
        // Only one device is ever created: callers arriving while it is being set up wait for it.
        if creatingDevice {
            await withCheckedContinuation { deviceWaiters.append($0) }
            return audio
        }
        creatingDevice = true
        defer {
            creatingDevice = false
            for waiter in deviceWaiters { waiter.resume() }
            deviceWaiters.removeAll()
        }
        if Self.usesFakeAudio {
            // Silent guitar: once its input runs out the fake device delivers silence.
            let fake = FakeAudioIO(sampleRate: 48_000, input: [], blockSize: 256)
            fake.keepsOutput = false
            try? fake.start()
            fake.runInRealTime()
            install(fake)
            return fake
        }
        guard await RealAudioIO.requestPermission() else {
            alert = .microphoneDenied
            return nil
        }
        do {
            let real = try RealAudioIO()
            install(real)
            await restorePlugin(on: real)
            return real
        } catch {
            alert = .audioUnavailable("\(error)")
            return nil
        }
    }

    /// The simulator has no iRig: it uses the fake device. Both paths are compiled everywhere.
    static var usesFakeAudio: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    private func install(_ device: any AudioIO) {
        device.setVolumes(guitar: settings.guitarVolume, metronome: settings.metronomeVolume, guide: settings.guideVolume,
                               backing: settings.backingVolume)
        audio = device
    }

    /// Called by the practice screen for events it does not handle itself.
    func audioEventNeedsNewDevice(_ event: AudioEvent) {
        guard case .sampleRateChanged = event else { return }
        realAudio?.invalidate()
        audio = nil
    }

    func applyVolumes() {
        audio?.setVolumes(guitar: settings.guitarVolume, metronome: settings.metronomeVolume, guide: settings.guideVolume,
                               backing: settings.backingVolume)
        saveSettings()
    }

    // MARK: - Plugin (ToneX)

    private func restorePlugin(on real: RealAudioIO) async {
        guard let id = settings.pluginID else { return }
        guard let info = PluginCatalog.effects().first(where: { $0.id == id }) else {
            alert = .pluginMissing
            return
        }
        do {
            try await real.loadPlugin(info, state: settings.pluginState)
        } catch {
            alert = .pluginFailed
        }
    }

    func selectPlugin(_ info: PluginInfo?) async {
        guard let real = realAudio else { return }
        do {
            if let info {
                try await real.loadPlugin(info)
                settings.pluginID = info.id
            } else {
                try real.removePlugin()
                settings.pluginID = nil
            }
            settings.pluginState = nil
            saveSettings()
        } catch {
            alert = .pluginFailed
        }
    }

    /// Remembers the preset chosen in the plugin's own interface.
    func savePluginState() {
        guard let real = realAudio else { return }
        settings.pluginState = real.pluginState()
        saveSettings()
    }

    // MARK: - Calibration

    func calibrate() async -> LatencyCalibrator.Estimate? {
        guard let audio = await audioDevice() else { return nil }
        let estimate = try? await LatencyCalibration.run(on: audio)
        if let estimate {
            settings.latency = estimate.latency
            saveSettings()
        }
        return estimate
    }
}

/// Messages for the user (texts in the string catalog).
enum AppAlert: Identifiable, Equatable {
    case importFailed(TabImportError)
    case importFailedGeneric
    case saveFailed
    case storeWarning(String)
    case microphoneDenied
    case audioUnavailable(String)
    case pluginMissing
    case pluginFailed
    case audioStalled
    case inputLost
    case backingUnreadable
    case backingFailed
    case backingTooLong

    var id: String { "\(self)" }

    var title: LocalizedStringResource {
        switch self {
        case .importFailed, .importFailedGeneric: "alert.import.title"
        case .saveFailed: "alert.save.title"
        case .storeWarning: "alert.store.title"
        case .microphoneDenied: "alert.microphone.title"
        case .audioUnavailable: "alert.audio.title"
        case .pluginMissing, .pluginFailed: "alert.plugin.title"
        case .audioStalled: "alert.stalled.title"
        case .inputLost: "alert.inputLost.title"
        case .backingUnreadable, .backingFailed, .backingTooLong: "alert.backing.title"
        }
    }

    var message: LocalizedStringResource {
        switch self {
        case .importFailed(.unsupportedFormat): "alert.import.unsupported"
        case .importFailed(.unsupportedVersion(let version)): "alert.import.version \(version)"
        case .importFailed(.corruptArchive), .importFailed(.invalidContent): "alert.import.damaged"
        case .importFailed(.noTracks): "alert.import.noTracks"
        case .importFailedGeneric: "alert.import.generic"
        case .saveFailed: "alert.save.message"
        case .storeWarning(let text): "alert.store.message \(text)"
        case .microphoneDenied: "alert.microphone.message"
        case .audioUnavailable(let detail): "alert.audio.message \(detail)"
        case .pluginMissing: "alert.plugin.missing"
        case .pluginFailed: "alert.plugin.failed"
        case .audioStalled: "alert.stalled.message"
        case .inputLost: "alert.inputLost.message"
        case .backingUnreadable: "alert.backing.unreadable"
        case .backingFailed: "alert.backing.failed"
        case .backingTooLong: "alert.backing.tooLong"
        }
    }
}
