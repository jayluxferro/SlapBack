import SwiftUI

struct OnboardingView: View {
    @ObservedObject var engine: SlapEngine
    @ObservedObject var settings: SettingsStore
    @Binding var hasCompletedOnboarding: Bool
    @State private var page = 0
    @State private var initialSlapCount = 0

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case 0: welcomePage
                case 1: menuBarPage
                default: tryItPage
                }
            }
            .frame(maxHeight: .infinity)

            HStack {
                if page > 0 {
                    Button("Back") { withAnimation { page -= 1 } }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if page < 2 {
                    Button("Next") { withAnimation { page += 1 } }
                        .buttonStyle(SperixButtonStyle(role: .primary))
                } else {
                    Button("Start Slapping") {
                        hasCompletedOnboarding = true
                    }
                    .buttonStyle(SperixButtonStyle(role: .primary))
                }
            }
            .padding()
        }
        .frame(width: 440, height: 360)
        .tint(SperixBrand.accent)
        .onChange(of: page) { _, newPage in
            if newPage == 2 {
                initialSlapCount = engine.slapCount
                settings.applyAll(to: engine)
                if !engine.isRunning {
                    engine.start()
                }
            }
        }
    }

    private var welcomePage: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 56))
                .foregroundStyle(SperixBrand.accent)
            Text("Welcome to SlapBack")
                .font(.title.bold())
            Text("Your Mac hits back.")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("Slap your MacBook and it responds with sounds, screen flashes, HUD combos, and haptic feedback.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
        }
    }

    private var menuBarPage: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "menubar.rectangle")
                .font(.system(size: 48))
                .foregroundStyle(SperixBrand.accent)
            Text("Lives in Your Menu Bar")
                .font(.title2.bold())
            Text("SlapBack runs quietly in the menu bar. Click the hand icon to adjust volume, change sound packs, or pause detection.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            HStack(spacing: 12) {
                Label("Ctrl+Shift+S", systemImage: "keyboard")
                    .font(.caption.monospaced())
                Text("Toggle detection anytime")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 6)
            Spacer()
        }
    }

    private var tryItPage: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: detectedLiveSlap ? "checkmark.circle.fill" : "hand.point.up.left.fill")
                .font(.system(size: 46))
                .foregroundStyle(detectedLiveSlap ? SperixBrand.accent : SperixBrand.crimsonText)
            Text(detectedLiveSlap ? "Nice Slap!" : "Give It a Slap!")
                .font(.title2.bold())
            Text("Tap next to your trackpad, or click Test Slap below to preview your sound and effects.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            HStack {
                Image(systemName: "speaker.wave.2")
                Slider(value: $settings.volume, in: 0...1)
                Text(String(format: "%.0f%%", settings.volume * 100))
                    .font(.caption).monospacedDigit().frame(width: 36)
            }
            .padding(.horizontal, 56)
            .onChange(of: settings.volume) { _, v in
                engine.applyVolume(Float(v))
            }

            HStack(spacing: 12) {
                Button("Test Slap") {
                    engine.simulateSlap(intensity: .medium)
                }
                .buttonStyle(SperixButtonStyle(role: .secondary, compact: true))

                Label("Turn down if in public!", systemImage: "speaker.wave.3")
                    .font(.caption.bold())
                    .foregroundStyle(SperixBrand.crimsonText)
            }
            Spacer()
        }
    }

    private var detectedLiveSlap: Bool {
        engine.slapCount > initialSlapCount
    }
}
