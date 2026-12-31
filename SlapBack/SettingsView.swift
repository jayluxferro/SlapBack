import SwiftUI
import UniformTypeIdentifiers

enum SettingsPage: String, CaseIterable {
    case general = "General"
    case sound = "Sound"
    case effects = "Effects"
    case fun = "Fun"
    case stats = "Stats"
    case advanced = "Advanced"

    var icon: String {
        switch self {
        case .general:  return "gear"
        case .sound:    return "speaker.wave.2"
        case .effects:  return "sparkles"
        case .fun:      return "gamecontroller"
        case .stats:    return "chart.bar"
        case .advanced: return "wrench.and.screwdriver"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var engine: SlapEngine
    @ObservedObject var settings: SettingsStore
    @State private var selectedPage: SettingsPage = .general

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, id: \.self, selection: $selectedPage) { page in
                Label(page.rawValue, systemImage: page.icon)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 145, ideal: 165, max: 190)
        } detail: {
            ScrollView {
                detailView
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(selectedPage.rawValue)
        }
        .frame(minWidth: 580, idealWidth: 660, minHeight: 460, idealHeight: 540)
        .tint(SperixBrand.accent)
    }

    @ViewBuilder
    private var detailView: some View {
        switch selectedPage {
        case .general:  GeneralTab(engine: engine, settings: settings)
        case .sound:    SoundTab(engine: engine, settings: settings)
        case .effects:  FeedbackTab(engine: engine, settings: settings)
        case .fun:      FunTab(engine: engine, challenge: engine.challenge, beatbox: engine.beatbox)
        case .stats:    StatsTab(stats: engine.stats)
        case .advanced: AdvancedTab(engine: engine, settings: settings, actions: engine.actions)
        }
    }
}

// MARK: - General

private struct GeneralTab: View {
    @ObservedObject var engine: SlapEngine
    @ObservedObject var settings: SettingsStore
    @State private var showResetConfirm = false

    private var appVersion: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "2"
        return "SlapBack v\(ver) (\(build))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("Detection") {
                VStack(alignment: .leading, spacing: 10) {
                    LabeledSlider(
                        label: "Sensitivity",
                        value: $settings.sensitivity,
                        range: 0...1,
                        trailing: sensitivityLabel
                    ) {
                        engine.applySensitivity(settings.sensitivity)
                    }
                    LabeledSlider(
                        label: "Cooldown",
                        value: $settings.cooldown,
                        range: 0.3...2.0,
                        trailing: String(format: "%.1fs", settings.cooldown)
                    ) {
                        engine.applyCooldown(settings.cooldown)
                    }
                    Toggle("Auto-calibrate (adapts to your slap strength)", isOn: $settings.autoCalibrate)
                        .onChange(of: settings.autoCalibrate) { _, v in engine.applyAutoCalibrate(v) }
                    Toggle("Gesture detection (double / triple tap)", isOn: $settings.gestureDetection)
                        .onChange(of: settings.gestureDetection) { _, v in engine.applyGestureDetection(v) }

                    HStack(spacing: 10) {
                        Button("Run Calibration Wizard…") { openCalibrationWindow() }
                            .controlSize(.small)
                        Button("Test Slap") { engine.simulateSlap(intensity: .hard) }
                            .controlSize(.small)
                    }
                }
                .padding(6)
            }

            GroupBox("System") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Show slap count in menu bar", isOn: $settings.showCountInMenuBar)
                    Toggle("Mute when Focus / Do Not Disturb is active", isOn: $settings.focusAwareness)
                        .onChange(of: settings.focusAwareness) { _, v in engine.applyFocusAwareness(v) }
                    Toggle("Launch at login", isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { settings.setLaunchAtLogin($0) }
                    ))
                    if let loginErr = settings.loginItemError {
                        Text(loginErr)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(6)
            }

            HStack {
                Text(appVersion)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Reset All to Defaults") { showResetConfirm = true }
                    .foregroundStyle(.red)
                    .controlSize(.small)
            }
            .alert("Reset Settings?", isPresented: $showResetConfirm) {
                Button("Cancel", role: .cancel) { }
                Button("Reset", role: .destructive) { settings.resetToDefaults(applying: engine) }
            } message: {
                Text("This will reset all preferences to their default values.")
            }
        }
        .padding()
        .onAppear { settings.syncLaunchAtLoginStatus() }
    }

    private var sensitivityLabel: String {
        switch settings.sensitivity {
        case 0..<0.2: return "Hard only"
        case 0.2..<0.4: return "Low"
        case 0.4..<0.6: return "Medium"
        case 0.6..<0.8: return "High"
        default: return "Very high"
        }
    }

    private func openCalibrationWindow() {
        WindowManager.shared.openSwiftUI(
            id: "calibration",
            title: "Calibration Wizard",
            width: 420,
            height: 320,
            view: CalibrationView(engine: engine, settings: settings)
        )
    }
}

// MARK: - Sound

private struct SoundTab: View {
    @ObservedObject var engine: SlapEngine
    @ObservedObject var settings: SettingsStore
    @State private var importMessage = ""
    @State private var importSucceeded = true
    @State private var selectedIntensity = "Light"
    @State private var customPacks: [String] = SoundPlayer.customPacks()
    @State private var intensityCounts: [String: Int] = SoundPlayer.intensityFileCounts()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("Playback") {
                VStack(alignment: .leading, spacing: 10) {
                    LabeledSlider(
                        label: "Volume",
                        value: $settings.volume,
                        range: 0...1,
                        trailing: String(format: "%.0f%%", settings.volume * 100)
                    ) {
                        engine.applyVolume(Float(settings.volume))
                    }
                    Toggle("Dynamic volume (harder slaps play louder)", isOn: $settings.dynamicVolume)
                        .onChange(of: settings.dynamicVolume) { _, v in engine.applyDynamicVolume(v) }
                }
                .padding(6)
            }

            GroupBox("Sound Pack") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("", selection: Binding(
                        get: { settings.soundPack },
                        set: { settings.soundPack = $0; engine.applySoundPack($0) }
                    )) {
                        Text("Bundled — pre-loaded packs (punch, sexy, goat, etc.)").tag(SoundPack.bundled)
                        Text("Speech — text-to-speech voice reactions").tag(SoundPack.speech)
                        Text("System — macOS alert sounds (Basso, Funk, etc.)").tag(SoundPack.systemSounds)
                        Text("Custom — imported packs or per-intensity audio files").tag(SoundPack.custom)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                }
                .padding(6)
            }

            if settings.soundPack == .bundled {
                GroupBox("Bundled Pack") {
                    ScrollView {
                        VStack(spacing: 4) {
                            packRow(name: "all", display: "All Packs")
                            ForEach(engine.availableBundledPacks, id: \.self) { pack in
                                packRow(name: pack, display: pack.capitalized)
                            }
                        }
                        .padding(4)
                    }
                    .frame(maxHeight: 130)
                }

                if settings.bundledPack != "all" {
                    GroupBox("Sound — \(settings.bundledPack.capitalized)") {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Button {
                                    settings.bundledFile = ""
                                    engine.applyBundledFile("")
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: settings.bundledFile.isEmpty ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(settings.bundledFile.isEmpty ? SperixBrand.accent : .secondary)
                                            .frame(width: 16)
                                        Text("Random (any from pack)")
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                .buttonStyle(.plain)
                            }

                            Divider()

                            ScrollView(.vertical, showsIndicators: true) {
                                VStack(spacing: 3) {
                                    let files = engine.sound.soundFiles(for: settings.bundledPack)
                                    ForEach(files, id: \.lastPathComponent) { file in
                                        let name = file.deletingPathExtension().lastPathComponent
                                        let isSelected = settings.bundledFile == file.lastPathComponent
                                        HStack(spacing: 8) {
                                            Button {
                                                settings.bundledFile = file.lastPathComponent
                                                engine.applyBundledFile(file.lastPathComponent)
                                            } label: {
                                                HStack(spacing: 6) {
                                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                        .foregroundStyle(isSelected ? SperixBrand.accent : .secondary)
                                                        .frame(width: 16)
                                                    Text(name)
                                                        .font(.caption)
                                                        .lineLimit(1)
                                                        .frame(maxWidth: .infinity, alignment: .leading)
                                                }
                                            }
                                            .buttonStyle(.plain)

                                            Button { engine.sound.previewFile(file) } label: {
                                                Image(systemName: "play.circle")
                                                    .font(.system(size: 14))
                                            }
                                            .buttonStyle(.plain)
                                            .help("Preview this sound")
                                        }
                                        .padding(.trailing, 12)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .frame(maxHeight: 135)
                        }
                        .padding(4)
                    }
                }
            }

            if settings.soundPack == .custom {
                GroupBox("Active Custom Source") {
                    VStack(alignment: .leading, spacing: 6) {
                        customPackRow(
                            name: "",
                            display: "Intensity Folders (Light: \(intensityCounts["Light", default: 0]), Med: \(intensityCounts["Medium", default: 0]), Hard: \(intensityCounts["Hard", default: 0]), Ext: \(intensityCounts["Extreme", default: 0]))",
                            deletable: false
                        )
                        ForEach(customPacks, id: \.self) { pack in
                            let count = SoundPlayer.customSoundFiles(inPack: pack).count
                            customPackRow(name: pack, display: "\(pack) (\(count))", deletable: true)
                        }
                    }
                    .padding(6)
                }

                GroupBox("Add Custom Audio") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Supported formats: .mp3, .wav, .aiff, .m4a, .caf")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Picker("Folder:", selection: $selectedIntensity) {
                                ForEach(SoundPlayer.intensityFolderNames, id: \.self) { Text($0) }
                            }
                            .frame(width: 150)

                            Button("Add Files…") { browseAndAddFiles() }
                                .controlSize(.small)
                            Button("Import .zip Pack…") {
                                SoundPackImporter.showImportDialog { result in
                                    importSucceeded = result.success
                                    importMessage = result.message
                                    refreshCustomLists()
                                    if result.success {
                                        settings.customPack = result.packName
                                        engine.applyCustomPack(result.packName)
                                    }
                                }
                            }
                            .controlSize(.small)
                            Button("Open Folder") { openSoundsFolder() }
                                .controlSize(.small)
                        }
                        if !importMessage.isEmpty {
                            Text(importMessage)
                                .font(.caption)
                                .foregroundStyle(importSucceeded ? .green : .red)
                        }
                    }
                    .padding(6)
                }
            }
        }
        .padding()
        .onAppear { refreshCustomLists() }
    }

    private func refreshCustomLists() {
        customPacks = SoundPlayer.customPacks()
        intensityCounts = SoundPlayer.intensityFileCounts()
        if !settings.customPack.isEmpty && !customPacks.contains(settings.customPack) {
            settings.customPack = ""
            engine.applyCustomPack("")
        }
    }

    private func packRow(name: String, display: String) -> some View {
        HStack {
            Button {
                settings.bundledPack = name
                settings.bundledFile = ""
                engine.applyBundledPack(name)
                engine.applyBundledFile("")
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: settings.bundledPack == name ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(settings.bundledPack == name ? SperixBrand.accent : .secondary)
                        .frame(width: 16)
                    Text(display)
                    Spacer()
                    Text("\(engine.sound.soundCount(for: name))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            Button { engine.previewPack(name) } label: {
                Image(systemName: "play.circle").font(.caption)
            }
            .buttonStyle(.plain)
            .help("Preview")
        }
        .padding(.vertical, 2)
    }

    private func customPackRow(name: String, display: String, deletable: Bool) -> some View {
        HStack {
            Button {
                settings.customPack = name
                engine.applyCustomPack(name)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: settings.customPack == name ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(settings.customPack == name ? SperixBrand.accent : .secondary)
                        .frame(width: 16)
                    Text(display)
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                }
            }
            .buttonStyle(.plain)

            if !name.isEmpty {
                Button { engine.sound.previewCustomPack(name) } label: {
                    Image(systemName: "play.circle").font(.caption)
                }
                .buttonStyle(.plain)
                .help("Preview pack")
            }

            if deletable {
                Button("Delete") {
                    if SoundPlayer.deleteCustomPack(name) {
                        if settings.customPack == name {
                            settings.customPack = ""
                            engine.applyCustomPack("")
                        }
                        refreshCustomLists()
                    }
                }
                .foregroundStyle(.red)
                .controlSize(.mini)
            }
        }
    }

    private func browseAndAddFiles() {
        let intensity = selectedIntensity
        let panel = NSOpenPanel()
        panel.title = "Select Audio Files"
        panel.allowedContentTypes = [.audio, .mp3, .wav, .aiff, .mpeg4Audio]
        panel.allowsMultipleSelection = true
        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            let destDir = SoundPlayer.customSoundsRoot.appendingPathComponent(intensity, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
                var count = 0
                for url in panel.urls {
                    guard SoundPlayer.supportedExtensions.contains(url.pathExtension.lowercased()) else { continue }
                    let dest = destDir.appendingPathComponent(url.lastPathComponent)
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.copyItem(at: url, to: dest)
                    count += 1
                }
                if count > 0 {
                    importSucceeded = true
                    importMessage = "Added \(count) file(s) to \(intensity)."
                } else {
                    importSucceeded = false
                    importMessage = "No supported audio files selected."
                }
                refreshCustomLists()
            } catch {
                importSucceeded = false
                importMessage = "Failed to copy files: \(error.localizedDescription)"
            }
        }
    }

    private func openSoundsFolder() {
        let soundsDir = SoundPlayer.customSoundsRoot
        for folder in SoundPlayer.intensityFolderNames {
            try? FileManager.default.createDirectory(
                at: soundsDir.appendingPathComponent(folder),
                withIntermediateDirectories: true
            )
        }
        NSWorkspace.shared.open(soundsDir)
    }
}

// MARK: - Feedback / Effects

private struct FeedbackTab: View {
    @ObservedObject var engine: SlapEngine
    @ObservedObject var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("Visual") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Dynamic Island / notch combo HUD", isOn: $settings.hudEnabled)
                        .onChange(of: settings.hudEnabled) { _, v in engine.applyHUD(v) }
                    Toggle("Screen border flash on slap", isOn: $settings.screenFlash)
                        .onChange(of: settings.screenFlash) { _, v in engine.applyScreenFlash(v) }
                    Toggle("Confetti on hard hits & 3x+ combos", isOn: $settings.confetti)
                        .onChange(of: settings.confetti) { _, v in engine.applyConfetti(v) }
                    Toggle("Impact shockwave & window shake on hard/extreme hits", isOn: $settings.screenShake)
                        .onChange(of: settings.screenShake) { _, v in engine.applyScreenShake(v) }
                }
                .padding(6)
            }

            GroupBox("Audio") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Combo announcer voice", isOn: $settings.comboAnnouncer)
                        .onChange(of: settings.comboAnnouncer) { _, v in engine.applyComboAnnouncer(v) }
                    Toggle("Audio ducking (briefly lower system volume during slap)", isOn: $settings.audioDucking)
                        .onChange(of: settings.audioDucking) { _, v in engine.applyAudioDucking(v) }
                }
                .padding(6)
            }

            GroupBox("Haptic") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Trackpad haptic feedback", isOn: $settings.hapticFeedback)
                        .onChange(of: settings.hapticFeedback) { _, v in engine.applyHaptic(v) }
                    if settings.hapticFeedback {
                        Toggle("Morse-style intensity & combo patterns (accessibility)", isOn: $settings.hapticPatterns)
                            .onChange(of: settings.hapticPatterns) { _, v in engine.applyHapticPatterns(v) }
                            .padding(.leading, 20)
                    }
                }
                .padding(6)
            }

            GroupBox("Other") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Idle taunts (speak after inactivity)", isOn: $settings.idleTaunts)
                        .onChange(of: settings.idleTaunts) { _, v in engine.applyIdleTaunts(v) }
                    if settings.idleTaunts {
                        LabeledSlider(
                            label: "After",
                            value: $settings.idleMinutes,
                            range: 1...30,
                            trailing: String(format: "%.0f min", settings.idleMinutes)
                        ) {
                            engine.applyIdleMinutes(settings.idleMinutes)
                        }
                    }
                    Toggle("Milestone & combo record notifications", isOn: $settings.notifications)
                        .onChange(of: settings.notifications) { _, v in engine.applyNotifications(v) }
                }
                .padding(6)
            }
        }
        .padding()
    }
}

// MARK: - Fun

private struct FunTab: View {
    @ObservedObject var engine: SlapEngine
    @ObservedObject var challenge: SlapChallengeManager
    @ObservedObject var beatbox: BeatboxMode

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Challenges
            GroupBox("Slap Challenges") {
                VStack(alignment: .leading, spacing: 10) {
                    if let ch = challenge.activeChallenge, challenge.isRunning {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ch.name).font(.subheadline.bold())
                                Text(challenge.progressText).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(String(format: "%.1fs", challenge.timeRemaining))
                                .font(.title3.bold().monospacedDigit())
                                .foregroundStyle(challenge.timeRemaining < 5 ? .red : .primary)
                        }
                        ProgressView(value: challenge.progressFraction, total: 1.0)
                        ProgressView(value: max(0, challenge.timeRemaining), total: ch.timeLimit)
                            .tint(.orange)
                        HStack {
                            Button("Cancel") { challenge.cancel() }
                                .foregroundStyle(.red)
                                .controlSize(.small)
                            Spacer()
                            if !engine.isRunning {
                                Text("Detection paused — starting automatically or use Test Slap")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                    } else if let result = challenge.result {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: result == .success ? "trophy.fill" : "xmark.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(result == .success ? .yellow : .red)
                                VStack(alignment: .leading) {
                                    Text(result == .success ? "Challenge Complete!" : "Time's Up!")
                                        .font(.headline)
                                    if let ch = challenge.activeChallenge {
                                        Text("\(ch.name) — \(challenge.progressText)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            HStack(spacing: 10) {
                                Button("Try Again") {
                                    if !engine.isRunning { engine.start() }
                                    challenge.retryLast()
                                }
                                .buttonStyle(SperixButtonStyle(role: .primary, compact: true))

                                Button("All Challenges") {
                                    challenge.dismissResult()
                                }
                                .buttonStyle(SperixButtonStyle(role: .secondary, compact: true))
                            }
                        }
                    } else {
                        ForEach(Challenge.presets) { ch in
                            HStack {
                                Image(systemName: challenge.completedChallengeIDs.contains(ch.id) ? "checkmark.seal.fill" : "circle")
                                    .foregroundStyle(challenge.completedChallengeIDs.contains(ch.id) ? .green : .secondary)
                                VStack(alignment: .leading) {
                                    Text(ch.name).font(.caption.bold())
                                    Text(ch.description).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Go") {
                                    if !engine.isRunning { engine.start() }
                                    challenge.start(challenge: ch)
                                }
                                .buttonStyle(SperixButtonStyle(role: .primary, compact: true))
                            }
                        }
                    }
                }
                .padding(6)
            }

            // Beatbox
            GroupBox("Beatbox Mode") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Record a rhythm of slaps, then loop it at any speed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        if beatbox.isRecordingPattern {
                            Button("Stop Recording (\(beatbox.patternLength))") {
                                beatbox.stopRecording()
                            }
                            .foregroundStyle(.red)
                            .controlSize(.small)
                            Circle().fill(.red).frame(width: 8, height: 8)
                        } else if beatbox.isPlaying {
                            Button("Stop Playback") { beatbox.stopPlayback() }
                                .foregroundStyle(.orange)
                                .controlSize(.small)
                        } else {
                            Button("Record") {
                                if !engine.isRunning { engine.start() }
                                beatbox.startRecording()
                            }
                            .controlSize(.small)

                            if beatbox.patternLength > 0 {
                                Button("Play (\(beatbox.patternLength) beats)") {
                                    beatbox.startPlayback()
                                }
                                .buttonStyle(SperixButtonStyle(role: .primary, compact: true))

                                Button("Clear") {
                                    beatbox.clearPattern()
                                }
                                .buttonStyle(SperixButtonStyle(role: .secondary, compact: true))
                            }
                        }
                    }

                    if beatbox.patternLength > 0 {
                        LabeledSlider(
                            label: "Speed",
                            value: $beatbox.speedMultiplier,
                            range: 0.5...2.0,
                            trailing: String(format: "%.2fx", beatbox.speedMultiplier)
                        ) { }
                    }
                }
                .padding(6)
            }

            // Debug
            GroupBox("Diagnostics") {
                HStack(spacing: 10) {
                    Button("Open Accelerometer Visualizer") {
                        DebugWindow.open(engine: engine)
                    }
                    .controlSize(.small)

                    Button("Test Slap") {
                        engine.simulateSlap(intensity: .hard)
                    }
                    .controlSize(.small)
                }
                .padding(6)
            }
        }
        .padding()
    }
}

// MARK: - Stats

private struct StatsTab: View {
    @ObservedObject var stats: SlapStats
    @State private var showResetConfirm = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("This Session") {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                    GridRow {
                        Text("Slaps").foregroundStyle(.secondary)
                        Text("\(stats.sessionSlaps)").monospacedDigit().bold()
                    }
                    GridRow {
                        Text("Max Combo").foregroundStyle(.secondary)
                        Text("\(stats.sessionMaxCombo)x").monospacedDigit().bold()
                    }
                    GridRow {
                        Text("Hardest Hit").foregroundStyle(.secondary)
                        Text(String(format: "%.2fg", stats.sessionHardestHit)).monospacedDigit().bold()
                    }
                }
                .padding(6)
            }

            GroupBox("All Time") {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                    GridRow {
                        Text("Total Slaps").foregroundStyle(.secondary)
                        Text("\(stats.allTimeSlaps)").monospacedDigit().bold()
                    }
                    GridRow {
                        Text("Best Combo").foregroundStyle(.secondary)
                        Text("\(stats.allTimeMaxCombo)x").monospacedDigit().bold()
                    }
                    GridRow {
                        Text("Hardest Hit").foregroundStyle(.secondary)
                        Text(String(format: "%.2fg", stats.allTimeHardestHit)).monospacedDigit().bold()
                    }
                    GridRow {
                        Text("Sessions").foregroundStyle(.secondary)
                        Text("\(stats.allTimeSessions)").monospacedDigit().bold()
                    }
                }
                .padding(6)
            }

            GroupBox("Intensity Breakdown (All Time)") {
                VStack(alignment: .leading, spacing: 6) {
                    let total = max(1, stats.allTimeSlaps)
                    ForEach(SlapIntensity.allCases, id: \.self) { level in
                        let count = stats.allTimeCount(for: level)
                        HStack(spacing: 8) {
                            Text(level.label)
                                .font(.caption)
                                .frame(width: 60, alignment: .leading)
                            ProgressView(value: Double(count), total: Double(total))
                                .tint(barColor(for: level))
                            Text("\(count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
                .padding(6)
            }

            HStack {
                Button(copied ? "Copied!" : "Copy Stats") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(stats.exportText(), forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }
                .controlSize(.small)

                Button("Reset All-Time") { showResetConfirm = true }
                    .foregroundStyle(.red)
                    .controlSize(.small)
            }
            .alert("Reset All-Time Stats?", isPresented: $showResetConfirm) {
                Button("Cancel", role: .cancel) { }
                Button("Reset", role: .destructive) { stats.resetAllTime() }
            } message: {
                Text("This will permanently erase all accumulated statistics.")
            }
        }
        .padding()
    }

    private func barColor(for level: SlapIntensity) -> Color {
        switch level {
        case .light: return .yellow
        case .medium: return .orange
        case .hard: return .red
        case .extreme: return .pink
        }
    }
}

// MARK: - Advanced

private struct AdvancedTab: View {
    @ObservedObject var engine: SlapEngine
    @ObservedObject var settings: SettingsStore
    @ObservedObject var actions: SlapActions
    @StateObject private var recorder = SoundRecorder()
    @State private var recordIntensity = "Light"
    @State private var backupMessage = ""
    @State private var backupSucceeded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("USB Device Sounds") {
                Toggle("Play sound on USB plug / unplug", isOn: $settings.usbSounds)
                    .onChange(of: settings.usbSounds) { _, v in engine.applyUSBSounds(v) }
                    .padding(6)
            }

            GroupBox("Slap Actions") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Run script on slap", isOn: $settings.slapActionsEnabled)
                        .onChange(of: settings.slapActionsEnabled) { _, v in
                            engine.applySlapActions(enabled: v, script: settings.slapActionScript)
                        }
                    if settings.slapActionsEnabled {
                        HStack {
                            TextField("Script path or shortcut.shortcut", text: $settings.slapActionScript)
                                .textFieldStyle(.roundedBorder)
                            Button("Browse…") { browseScript() }
                                .controlSize(.small)
                            Button("Test") { actions.testRun() }
                                .controlSize(.small)
                                .disabled(settings.slapActionScript.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .onChange(of: settings.slapActionScript) { _, v in
                            engine.applySlapActions(enabled: settings.slapActionsEnabled, script: v)
                        }
                        Text("Supports shell scripts, Python/executable scripts, .applescript, .scpt, and .shortcut. Receives SLAPBACK_INTENSITY, SLAPBACK_INTENSITY_RAW, SLAPBACK_MAGNITUDE, SLAPBACK_COMBO.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !actions.lastStatus.isEmpty {
                            Text(actions.lastStatus)
                                .font(.caption)
                                .foregroundStyle(actions.lastSucceeded ? .green : .red)
                        }
                    }
                }
                .padding(6)
            }

            GroupBox("Record Custom Sound") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        if recorder.isRecording {
                            Button("Stop") { recorder.stopRecording() }
                                .foregroundStyle(.red)
                                .controlSize(.small)
                            Circle().fill(.red).frame(width: 8, height: 8)
                            Text(String(format: "Recording… %.1fs", recorder.recordingDuration))
                                .font(.caption.monospacedDigit())
                        } else {
                            Button("Record from Mic") { recorder.startRecording() }
                                .controlSize(.small)
                        }
                    }
                    if let url = recorder.recordedURL {
                        HStack(spacing: 8) {
                            Text(url.lastPathComponent)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            Button(recorder.isPlayingPreview ? "Stop" : "Preview") {
                                if recorder.isPlayingPreview { recorder.stopPreview() }
                                else { recorder.previewRecording() }
                            }
                            .controlSize(.small)
                            Picker("", selection: $recordIntensity) {
                                ForEach(SoundPlayer.intensityFolderNames, id: \.self) { Text($0) }
                            }
                            .frame(width: 95)
                            Button("Save") {
                                if recorder.saveToCustomPack(name: recordIntensity) {
                                    recorder.recordedURL = nil
                                }
                            }
                            .buttonStyle(SperixButtonStyle(role: .primary, compact: true))
                        }
                    }
                    if let error = recorder.error {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(6)
            }

            GroupBox("Keychain Backup") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button("Backup to Keychain") {
                            let ok = KeychainStore.backupSettings()
                            backupSucceeded = ok
                            backupMessage = ok ? "Backup saved to Keychain." : "Backup failed."
                        }
                        .controlSize(.small)
                        Button("Restore from Keychain") {
                            if KeychainStore.restoreSettings() {
                                settings.objectWillChange.send()
                                settings.applyAll(to: engine)
                                backupSucceeded = true
                                backupMessage = "Settings restored."
                            } else {
                                backupSucceeded = false
                                backupMessage = "No backup found in Keychain."
                            }
                        }
                        .controlSize(.small)
                    }
                    if !backupMessage.isEmpty {
                        Text(backupMessage)
                            .font(.caption)
                            .foregroundStyle(backupSucceeded ? .green : .red)
                    }
                }
                .padding(6)
            }

            GroupBox("Global Shortcut") {
                HStack {
                    Text("Toggle detection")
                    Spacer()
                    Text("Ctrl + Shift + S")
                        .font(.caption.monospaced())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(.quaternary)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .padding(6)
            }
        }
        .padding()
    }

    private func browseScript() {
        let panel = NSOpenPanel()
        panel.title = "Select Script"
        panel.allowedContentTypes = [.shellScript, .appleScript, .script, .unixExecutable, .item]
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            settings.slapActionScript = url.path
        }
    }
}

// MARK: - Reusable Slider

private struct LabeledSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let trailing: String
    var onChange: () -> Void

    var body: some View {
        HStack {
            Text(label)
                .frame(width: 75, alignment: .leading)
            Slider(value: $value, in: range)
            Text(trailing)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 64, alignment: .trailing)
        }
        .onChange(of: value) { _, _ in onChange() }
    }
}
