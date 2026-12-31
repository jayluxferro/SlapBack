import SwiftUI

struct CalibrationView: View {
    @ObservedObject var engine: SlapEngine
    @ObservedObject var settings: SettingsStore
    @State private var step = 0
    @State private var lightMag: Double = 0
    @State private var hardMag: Double = 0
    @State private var isHooked = false

    var body: some View {
        VStack(spacing: 20) {
            switch step {
            case 0: introStep
            case 1: lightStep
            case 2: hardStep
            case 3: doneStep
            default: EmptyView()
            }
        }
        .frame(width: 400, height: 300)
        .padding()
        .tint(SperixBrand.accent)
        .onDisappear { finishCalibrationSession() }
    }

    private var introStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 40))
                .foregroundStyle(SperixBrand.accent)
            Text("Calibration Wizard")
                .font(.title2.bold())
            Text("We'll calibrate sensitivity for your MacBook.\nYou'll perform a gentle tap and a firm slap.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if let error = engine.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(SperixBrand.crimsonText)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            Button("Start") {
                lightMag = 0
                hardMag = 0
                startCalibrationSession()
                step = 1
            }
            .buttonStyle(SperixButtonStyle(role: .primary))
        }
    }

    private var lightStep: some View {
        VStack(spacing: 14) {
            Image(systemName: "hand.tap")
                .font(.system(size: 40))
                .foregroundStyle(SperixBrand.accent)
            Text("Step 1: Light Tap")
                .font(.title2.bold())
            Text("Give the area beside your trackpad a gentle tap.")
                .foregroundStyle(.secondary)
            if lightMag > 0 {
                Text(String(format: "Detected: %.3fg", lightMag))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(SperixBrand.accent)
                HStack(spacing: 12) {
                    Button("Retry") { lightMag = 0 }
                        .buttonStyle(SperixButtonStyle(role: .secondary))
                    Button("Next") {
                        hardMag = 0
                        step = 2
                    }
                    .buttonStyle(SperixButtonStyle(role: .primary))
                }
            } else {
                ProgressView().scaleEffect(0.8)
                Text("Waiting for tap…").foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var hardStep: some View {
        VStack(spacing: 14) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 40))
                .foregroundStyle(SperixBrand.crimsonText)
            Text("Step 2: Hard Slap")
                .font(.title2.bold())
            Text("Now give it a firm slap.")
                .foregroundStyle(.secondary)
            if hardMag > 0 {
                Text(String(format: "Detected: %.3fg", hardMag))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(SperixBrand.accent)
                HStack(spacing: 12) {
                    Button("Retry") { hardMag = 0 }
                        .buttonStyle(SperixButtonStyle(role: .secondary))
                    Button("Apply") {
                        applyCalibration()
                        finishCalibrationSession()
                        step = 3
                    }
                    .buttonStyle(SperixButtonStyle(role: .primary))
                }
            } else {
                ProgressView().scaleEffect(0.8)
                Text("Waiting for slap…").foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var doneStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(SperixBrand.accent)
            Text("Calibrated!")
                .font(.title2.bold())
            Text(String(format: "Sensitivity: %.0f%%   Cooldown: %.1fs",
                        settings.sensitivity * 100, settings.cooldown))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button("Done") {
                finishCalibrationSession()
                WindowManager.shared.close(id: "calibration")
            }
            .buttonStyle(SperixButtonStyle(role: .primary))
        }
    }

    private func startCalibrationSession() {
        isHooked = true
        engine.beginCalibration { event in
            if step == 1 && lightMag == 0 {
                lightMag = event.magnitude
            } else if step == 2 && hardMag == 0 {
                hardMag = event.magnitude
            }
        }
    }

    private func finishCalibrationSession() {
        guard isHooked else { return }
        isHooked = false
        engine.endCalibration(sensitivity: settings.sensitivity, cooldown: settings.cooldown)
    }

    private func applyCalibration() {
        guard lightMag > 0, hardMag > 0 else { return }
        let (light, hard) = lightMag <= hardMag ? (lightMag, hardMag) : (hardMag, lightMag)
        let targetMinDev = light * 0.8
        let sens = max(0.05, min(0.95, (0.25 - targetMinDev) / 0.20))
        settings.sensitivity = sens
        let cd = max(0.35, min(1.5, 1.0 - hard * 0.3))
        settings.cooldown = cd
    }
}
