import SwiftUI

struct MenuBarView: View {
    @ObservedObject var engine: SlapEngine
    @ObservedObject var settings: SettingsStore
    @State private var customPacks: [String] = SoundPlayer.customPacks()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header & live status
            HStack(spacing: 8) {
                Circle()
                    .fill(engine.isRunning ? SperixBrand.accent : Color.secondary)
                    .frame(width: 8, height: 8)
                Text(engine.isRunning ? "Listening" : "Paused")
                    .font(.headline)
                Spacer()
                if engine.currentCombo.tier != .none {
                    Text("\(engine.currentCombo.count)x \(engine.currentCombo.tier.rawValue)")
                        .font(.caption.bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(SperixBrand.crimsonSoftBackground, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .foregroundStyle(SperixBrand.crimsonText)
                } else if let gesture = engine.lastGesture {
                    Text(gesture.rawValue)
                        .font(.caption.bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(SperixBrand.prussianSoftBackground, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .foregroundStyle(SperixBrand.accent)
                }
            }

            HStack {
                Label("\(engine.slapCount) slaps", systemImage: "hand.raised")
                    .font(.subheadline)
                    .monospacedDigit()
                Spacer()
                if let intensity = engine.lastIntensity {
                    Text("\(intensity.label) — \(String(format: "%.2fg", engine.lastMagnitude))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let error = engine.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            // Quick sliders (fully interactive in .window MenuBarExtra)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "dial.low")
                        .frame(width: 16)
                        .foregroundStyle(.secondary)
                        .help("Sensitivity")
                    Slider(value: $settings.sensitivity, in: 0...1)
                        .controlSize(.small)
                    Text(sensitivityLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 54, alignment: .trailing)
                }
                .onChange(of: settings.sensitivity) { _, v in
                    engine.applySensitivity(v)
                }

                HStack(spacing: 8) {
                    Image(systemName: "speaker.wave.2")
                        .frame(width: 16)
                        .foregroundStyle(.secondary)
                        .help("Volume")
                    Slider(value: $settings.volume, in: 0...1)
                        .controlSize(.small)
                    Text(String(format: "%.0f%%", settings.volume * 100))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 54, alignment: .trailing)
                }
                .onChange(of: settings.volume) { _, v in
                    engine.applyVolume(Float(v))
                }
            }

            Divider()

            // Sound pack selector
            HStack {
                Text("Sound")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Menu("Bundled Sounds") {
                        Button { selectBundledPack("all") } label: {
                            if settings.soundPack == .bundled && settings.bundledPack == "all" {
                                Image(systemName: "checkmark")
                            }
                            Text("All Packs (\(engine.sound.soundCount(for: "all")))")
                        }
                        Divider()
                        ForEach(engine.availableBundledPacks, id: \.self) { pack in
                            Button { selectBundledPack(pack) } label: {
                                if settings.soundPack == .bundled && settings.bundledPack == pack {
                                    Image(systemName: "checkmark")
                                }
                                Text("\(pack.capitalized) (\(engine.sound.soundCount(for: pack)))")
                            }
                        }
                    }
                    Divider()
                    Button {
                        settings.soundPack = .speech
                        engine.applySoundPack(.speech)
                    } label: {
                        if settings.soundPack == .speech { Image(systemName: "checkmark") }
                        Text("Speech")
                    }
                    Button {
                        settings.soundPack = .systemSounds
                        engine.applySoundPack(.systemSounds)
                    } label: {
                        if settings.soundPack == .systemSounds { Image(systemName: "checkmark") }
                        Text("System Sounds")
                    }
                    Menu("Custom Sounds") {
                        Button { selectCustomPack("") } label: {
                            if settings.soundPack == .custom && settings.customPack.isEmpty {
                                Image(systemName: "checkmark")
                            }
                            Text("By Intensity Folder")
                        }
                        if !customPacks.isEmpty {
                            Divider()
                            ForEach(customPacks, id: \.self) { pack in
                                Button { selectCustomPack(pack) } label: {
                                    if settings.soundPack == .custom && settings.customPack == pack {
                                        Image(systemName: "checkmark")
                                    }
                                    Text(pack)
                                }
                            }
                        }
                    }
                } label: {
                    Text(currentPackLabel)
                        .font(.caption.weight(.medium))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Divider()

            // Quick toggles
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Screen Flash", isOn: $settings.screenFlash)
                    .onChange(of: settings.screenFlash) { _, v in engine.applyScreenFlash(v) }
                Toggle("Confetti", isOn: $settings.confetti)
                    .onChange(of: settings.confetti) { _, v in engine.applyConfetti(v) }
                Toggle("Dynamic Island HUD", isOn: $settings.hudEnabled)
                    .onChange(of: settings.hudEnabled) { _, v in engine.applyHUD(v) }
                Toggle("Combo Announcer", isOn: $settings.comboAnnouncer)
                    .onChange(of: settings.comboAnnouncer) { _, v in engine.applyComboAnnouncer(v) }
                Toggle("USB Sounds", isOn: $settings.usbSounds)
                    .onChange(of: settings.usbSounds) { _, v in engine.applyUSBSounds(v) }
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Divider()

            // Quick Actions
            HStack(spacing: 8) {
                Button {
                    engine.toggle()
                } label: {
                    Label(engine.isRunning ? "Pause" : "Start", systemImage: engine.isRunning ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SperixButtonStyle(role: engine.isRunning ? .crimson : .primary, compact: true))

                Button {
                    engine.simulateSlap(intensity: .hard)
                } label: {
                    Label("Test Slap", systemImage: "hand.tap")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SperixButtonStyle(role: .secondary, compact: true))
            }

            HStack {
                Button("Reset Count") { engine.resetCount() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Visualizer") { DebugWindow.open(engine: engine) }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            // Footer
            HStack {
                Button {
                    openSettingsWindow()
                } label: {
                    Label("Settings…", systemImage: "gear")
                }
                .buttonStyle(.plain)
                .keyboardShortcut(",")

                Spacer()

                Button {
                    engine.stop()
                    NSApplication.shared.terminate(nil)
                } label: {
                    Text("Quit")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("q")
            }
            .font(.subheadline)
        }
        .padding(14)
        .frame(width: 290)
        .tint(SperixBrand.accent)
        .onAppear {
            customPacks = SoundPlayer.customPacks()
        }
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

    private var currentPackLabel: String {
        switch settings.soundPack {
        case .bundled:
            return settings.bundledPack == "all" ? "All Bundled" : settings.bundledPack.capitalized
        case .speech: return "Speech"
        case .systemSounds: return "System"
        case .custom:
            return settings.customPack.isEmpty ? "Custom (Intensity)" : settings.customPack
        }
    }

    private func openSettingsWindow() {
        WindowManager.shared.openSwiftUI(
            id: "settings",
            title: "SlapBack Settings",
            width: 660,
            height: 540,
            resizable: true,
            minSize: NSSize(width: 580, height: 460),
            view: SettingsView(engine: engine, settings: settings)
        )
    }

    private func selectBundledPack(_ name: String) {
        settings.soundPack = .bundled
        settings.bundledPack = name
        settings.bundledFile = ""
        engine.applySoundPack(.bundled)
        engine.applyBundledPack(name)
        engine.applyBundledFile("")
    }

    private func selectCustomPack(_ name: String) {
        settings.soundPack = .custom
        settings.customPack = name
        engine.applySoundPack(.custom)
        engine.applyCustomPack(name)
    }
}
