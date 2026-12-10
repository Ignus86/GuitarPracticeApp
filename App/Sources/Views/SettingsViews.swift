import AVFoundation
import AudioCore
import AudioEngine
import PracticeCore
import SwiftUI

/// Volumes and effect plugin (also reachable from the practice screen).
struct AudioSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var app = app
        Form {
            Section("audio.volumes") {
                volume("audio.guitar", value: $app.settings.guitarVolume)
                volume("audio.metronome", value: $app.settings.metronomeVolume)
                volume("audio.guide", value: $app.settings.guideVolume)
                volume("audio.backing", value: $app.settings.backingVolume)
            }
            PluginSection()
        }
        .navigationTitle("practice.audio")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("common.done") { dismiss() } }
        }
    }

    private func volume(_ title: LocalizedStringKey, value: Binding<Float>) -> some View {
        LabeledContent(title) {
            Slider(value: value, in: 0...1) { editing in
                if !editing { app.applyVolumes() }
            }
            .onChange(of: value.wrappedValue) { _, _ in
                app.audio?.setVolumes(guitar: app.settings.guitarVolume, metronome: app.settings.metronomeVolume,
                                      guide: app.settings.guideVolume, backing: app.settings.backingVolume)
            }
        }
    }
}

/// Choice of the effect plugin (ToneX first) and its own interface for the preset.
struct PluginSection: View {
    @Environment(AppModel.self) private var app
    @State private var plugins: [PluginInfo] = []
    @State private var showingEditor = false
    @State private var loading = false

    var body: some View {
        Section {
            if plugins.isEmpty {
                Text("plugin.none.installed").foregroundStyle(.secondary)
            }
            Picker("plugin.selected", selection: Binding(get: { app.settings.pluginID }, set: { select($0) })) {
                Text("plugin.clean").tag(String?.none)
                ForEach(plugins) { plugin in
                    Text(verbatim: "\(plugin.name) (\(plugin.manufacturer))").tag(String?.some(plugin.id))
                }
            }
            .disabled(loading)
            if app.realAudio?.plugin != nil {
                Button("plugin.openEditor") { showingEditor = true }
            }
        } header: {
            Text("plugin.title")
        } footer: {
            Text("plugin.footer")
        }
        .task { plugins = PluginCatalog.effects() }
        .sheet(isPresented: $showingEditor, onDismiss: { app.savePluginState() }) {
            NavigationStack {
                PluginEditorView()
                    .navigationTitle(app.realAudio?.pluginInfo?.name ?? "")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("common.done") { showingEditor = false } }
                    }
            }
        }
    }

    private func select(_ id: String?) {
        loading = true
        Task {
            _ = await app.audioDevice()
            await app.selectPlugin(plugins.first { $0.id == id })
            loading = false
        }
    }
}

/// The plugin's own editor (e.g. ToneX preset browser).
struct PluginEditorView: View {
    @Environment(AppModel.self) private var app
    @State private var controller: UIViewController?
    @State private var loaded = false

    var body: some View {
        Group {
            if let controller {
                ControllerHost(controller: controller)
            } else if loaded {
                ContentUnavailableView("plugin.noEditor", systemImage: "slider.horizontal.3")
            } else {
                ProgressView()
            }
        }
        .task {
            controller = await app.realAudio?.pluginViewController()
            loaded = true
        }
    }
}

private struct ControllerHost: UIViewControllerRepresentable {
    let controller: UIViewController
    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

/// Settings: real latency, calibration, plugin, hidden diagnostic mode.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var calibrating = false
    @State private var calibrationResult: LatencyCalibrator.Estimate?
    @State private var calibrationFailed = false
    @State private var versionTaps = 0

    var body: some View {
        @Bindable var app = app
        Form {
            Section {
                if let report = app.audio?.latency {
                    LabeledContent("settings.latency.hardware", value: String(localized: "unit.ms \(Int((report.displayedRoundTrip * 1000).rounded()))"))
                    LabeledContent("settings.latency.buffer", value: "\(Int((report.ioBufferDuration * report.sampleRate).rounded()))")
                } else {
                    Text("settings.latency.unknown").foregroundStyle(.secondary)
                }
                if let latency = app.settings.latency {
                    LabeledContent("settings.latency.calibrated", value: String(localized: "unit.ms \(Int((latency * 1000).rounded()))"))
                } else {
                    Text("settings.latency.notCalibrated").foregroundStyle(.secondary)
                }
                Button {
                    Task { await calibrate() }
                } label: {
                    if calibrating {
                        HStack { ProgressView(); Text("settings.calibrate.running") }
                    } else {
                        Text("settings.calibrate")
                    }
                }
                .disabled(calibrating)
                .accessibilityIdentifier("settings.calibrate")
            } header: {
                Text("settings.latency")
            } footer: {
                Text("settings.calibrate.help")
            }
            Section("audio.volumes") {
                NavigationLink("practice.audio") { AudioSettingsView() }
            }
            if app.diagnostics {
                Section("diagnostic.title") {
                    Toggle("diagnostic.enabled", isOn: $app.diagnostics)
                    Text("diagnostic.help").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent("settings.version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // Hidden diagnostic mode: five taps on the version.
                        versionTaps += 1
                        if versionTaps >= 5 { app.diagnostics = true; versionTaps = 0 }
                    }
                    .accessibilityIdentifier("settings.version")
            }
        }
        .navigationTitle("settings.title")
        .task { _ = await app.audioDevice() }
        .alert("settings.calibrate.failed.title", isPresented: $calibrationFailed) {
            Button("common.ok") {}
        } message: {
            Text("settings.calibrate.failed.message")
        }
    }

    private func calibrate() async {
        calibrating = true
        calibrationResult = await app.calibrate()
        calibrating = false
        calibrationFailed = calibrationResult == nil
    }
}

/// Attempts of a phrase, newest first.
struct HistoryView: View {
    let phrase: Phrase
    @Environment(AppModel.self) private var app
    @State private var attempts: [Attempt] = []

    var body: some View {
        List {
            if attempts.isEmpty {
                Text("history.empty").foregroundStyle(.secondary)
            }
            ForEach(attempts) { attempt in
                HStack {
                    VStack(alignment: .leading) {
                        Text(attempt.date, format: .dateTime.day().month().hour().minute())
                        Text("history.details \(Int((attempt.speed * 100).rounded())) \(Int(attempt.bpm.rounded()))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("result.percentage \(Int(attempt.result.summary.percentage.rounded()))")
                        .font(.title3.monospacedDigit())
                }
            }
        }
        .navigationTitle(phrase.name)
        .task { attempts = ((try? await app.store.attempts(forPhrase: phrase.id)) ?? []).reversed() }
    }
}
