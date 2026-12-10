import AudioCore
import PracticeCore
import Scoring
import SwiftUI
import TabUI

/// The practice screen: scrolling tab, transport, speed/BPM, metronome/guide/loop, volumes, level meter,
/// results of each pass.
struct PracticeView: View {
    let phrase: Phrase
    @Environment(AppModel.self) private var app
    @State private var model: PracticeModel?
    @State private var showingAudio = false
    @State private var showingAlignment = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Group {
            if let model {
                content(model)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(phrase.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Runs at every appearance: the runner is released whenever the screen is left (History, back).
            let current = model ?? PracticeModel(phrase: phrase, app: app)
            model = current
            await current.open()
        }
        .onDisappear {
            if let model { Task { await model.close() } }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showingAudio = true } label: { Label("practice.audio", systemImage: "slider.horizontal.3") }
                    .accessibilityIdentifier("practice.audio")
            }
            ToolbarItem(placement: .secondaryAction) {
                Button { showingAlignment = true } label: { Label("backing.align", systemImage: "metronome") }
                    .disabled((model?.isRunning ?? true) || !(model?.backingAvailable ?? false))
            }
            ToolbarItem(placement: .secondaryAction) {
                NavigationLink(value: Route.history(phrase)) { Label("practice.history", systemImage: "list.bullet") }
                    .disabled(model?.isRunning ?? false)
            }
        }
        .sheet(isPresented: $showingAlignment, onDismiss: { if let model { Task { await model.backingChanged() } } }) {
            NavigationStack { BackingAlignView(songID: phrase.songID) }
        }
        .sheet(isPresented: $showingAudio) {
            NavigationStack { AudioSettingsView() }
                .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private func content(_ model: PracticeModel) -> some View {
        let compact = sizeClass == .compact
        VStack(spacing: 12) {
            if compact {
                // iPhone: everything stacked.
                HStack { transport(model); Spacer() }
                HStack { statusText(model); Spacer(); LevelMeterView(active: model.isRunning).frame(width: 120) }
            } else {
                HStack {
                    transport(model)
                    Spacer()
                    statusText(model)
                    Spacer()
                    LevelMeterView(active: model.isRunning).frame(width: 160)
                }
            }
            if let layout = model.layout {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in
                    ScrollingTabView(layout: layout, position: model.position, loops: model.settings.loop,
                                     pixelsPerSecond: compact ? 120 : 160)
                }
                .frame(minHeight: compact ? 150 : 180, maxHeight: 260)
            }
            if compact {
                if let result = model.lastResult {
                    ResultCard(pass: result, allPasses: model.results)
                }
                controls(model)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    controls(model)
                    if let result = model.lastResult {
                        ResultCard(pass: result, allPasses: model.results)
                            .frame(maxWidth: 360)
                    }
                }
            }
        }
        .padding(compact ? 8 : 16)
    }

    @ViewBuilder
    private func statusText(_ model: PracticeModel) -> some View {
        Group {
            switch model.mode {
            case .practicing where model.countInBeatsLeft > 0:
                Text("practice.countIn \(model.countInBeatsLeft)")
            case .practicing:
                Text("practice.pass \(model.currentPass ?? 1)")      // already 1-based
            case .paused:
                Text("practice.paused")
            case .listening:
                Text("practice.listening")
            case .finished:
                Text("practice.finished")
            case .idle:
                Text("practice.ready")
            }
        }
        .font(.title3.monospacedDigit())
        .accessibilityIdentifier("practice.status")
        .overlay(alignment: .bottom) {
            if model.preparingBacking {
                Label("practice.preparingBacking", systemImage: "hourglass")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize()
                    .offset(y: 18)
            }
        }
    }

    @ViewBuilder
    private func transport(_ model: PracticeModel) -> some View {
        HStack(spacing: 12) {
            switch model.mode {
            case .practicing:
                Button { Task { await model.pause() } } label: { Label("practice.pause", systemImage: "pause.fill") }
                    .accessibilityIdentifier("practice.pause")
                Button(role: .destructive) { Task { await model.stop() } } label: { Label("practice.stop", systemImage: "stop.fill") }
                    .accessibilityIdentifier("practice.stop")
            case .paused:
                Button { Task { await model.resume() } } label: { Label("practice.resume", systemImage: "play.fill") }
                    .accessibilityIdentifier("practice.resume")
                Button(role: .destructive) { Task { await model.stop() } } label: { Label("practice.stop", systemImage: "stop.fill") }
                    .accessibilityIdentifier("practice.stop")
            case .listening:
                Button { model.stopListening() } label: { Label("practice.stopListening", systemImage: "stop.fill") }
            case .idle, .finished:
                Button { Task { await model.start() } } label: { Label("practice.start", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.isReady)
                    .accessibilityIdentifier("practice.start")
                Button { Task { await model.listen() } } label: { Label("practice.listen", systemImage: "ear") }
                    .disabled(!model.isReady)
                    .accessibilityIdentifier("practice.listen")
            }
            if model.hasBacking {
                // Always visible: the phrase plays with the backing track.
                Image(systemName: "music.note.list")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("practice.backingOn"))
                    .accessibilityIdentifier("practice.backing")
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    @ViewBuilder
    private func controls(_ model: PracticeModel) -> some View {
        let settings = Binding(get: { model.settings }, set: { model.update($0) })
        Form {
            Section {
                VStack(alignment: .leading) {
                    Text("practice.speed \(Int((settings.wrappedValue.speed * 100).rounded())) \(SongText.tempo(model.bpm))")
                        .monospacedDigit()
                    Slider(value: settings.speed, in: PracticeSettings.speedRange, step: 0.05)
                        .accessibilityIdentifier("practice.speedSlider")
                }
                Picker("practice.difficulty", selection: settings.difficulty) {
                    Text("difficulty.easy").tag(Difficulty.easy)
                    Text("difficulty.normal").tag(Difficulty.normal)
                    Text("difficulty.hard").tag(Difficulty.hard)
                }
                .pickerStyle(.segmented)
                Toggle("practice.metronome", isOn: settings.metronome)
                Toggle("practice.guide", isOn: settings.guide)
                Toggle("practice.loop", isOn: settings.loop)
                    .accessibilityIdentifier("practice.loop")
            }
            .disabled(model.isRunning)
            if !model.diagnosticURLs.isEmpty {
                Section("diagnostic.title") {
                    ShareLink("diagnostic.export", items: model.diagnosticURLs)
                }
            }
        }
        .frame(maxWidth: 480)
    }
}

/// Summary of a pass: percentage, counts per outcome, mean timing offset, bars with most errors, extras.
struct ResultCard: View {
    let pass: PassResult
    let allPasses: [PassResult]

    var body: some View {
        let summary = pass.result.summary
        VStack(alignment: .leading, spacing: 8) {
            Text("result.percentage \(Int(summary.percentage.rounded()))")
                .font(.largeTitle.bold().monospacedDigit())
                .accessibilityIdentifier("result.percentage")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                row("result.perfect", summary.counts[.perfect] ?? 0, .green)
                row("result.early", summary.counts[.early] ?? 0, .yellow)
                row("result.late", summary.counts[.late] ?? 0, .yellow)
                row("result.wrong", summary.counts[.wrong] ?? 0, .red)
                row("result.missed", summary.counts[.missed] ?? 0, .red)
                row("result.extra", summary.extraNotes, .secondary)
            }
            if let offset = summary.meanOffsetMs {
                Text("result.meanOffset \(Int(offset.rounded()))").monospacedDigit()
            }
            if !summary.barsWithMostErrors.isEmpty {
                Text("result.worstBars \(summary.barsWithMostErrors.map { "\($0.barIndex + 1)" }.joined(separator: ", "))")
            }
            if allPasses.count > 1 {
                Divider()
                ForEach(allPasses, id: \.pass) { p in
                    Text("result.passScore \(p.pass) \(Int(p.result.summary.percentage.rounded()))")
                        .font(.caption.monospacedDigit())
                }
            }
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("result.card")
    }

    private func row(_ title: LocalizedStringKey, _ count: Int, _ color: Color) -> some View {
        GridRow {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(title)
            Text(verbatim: "\(count)").monospacedDigit()
        }
    }
}

/// Input level with "too low" / "clipping" warnings (the detection depends on the right level).
struct LevelMeterView: View {
    /// Warnings only while playing (silence between takes is not "too low").
    var active = true
    @Environment(AppModel.self) private var app

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let reading = app.audio?.meter.read()
            let warning = !active ? nil : reading.flatMap { app.audio?.meter.warning(for: $0) }
            VStack(alignment: .leading, spacing: 2) {
                GeometryReader { geo in
                    let level = CGFloat(max(0, min(1, ((reading?.peakDB ?? -60) + 60) / 60)))
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(warning == .clipping ? Color.red : Color.green)
                            .frame(width: geo.size.width * level)
                    }
                }
                .frame(height: 8)
                switch warning {
                case .tooLow: Text("meter.tooLow").font(.caption2).foregroundStyle(.orange)
                case .clipping: Text("meter.clipping").font(.caption2).foregroundStyle(.red)
                case nil: Text("meter.input").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("practice.meter")
    }
}
