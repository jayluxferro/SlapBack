import AVFoundation
import AppKit

@MainActor
final class SoundRecorder: ObservableObject {
    @Published var isRecording = false
    @Published var isPlayingPreview = false
    @Published var recordingDuration: TimeInterval = 0
    @Published var recordedURL: URL?
    @Published var error: String?

    private var audioRecorder: AVAudioRecorder?
    private var previewPlayer: AVAudioPlayer?
    private var durationTimer: Timer?
    private var recordingStartTime: TimeInterval = 0

    private var recordingsDir: URL {
        let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return supportDir.appendingPathComponent("SlapBack/Recordings", isDirectory: true)
    }

    func startRecording() {
        stopPreview()
        error = nil

        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            beginRecordingSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    if granted {
                        self.beginRecordingSession()
                    } else {
                        self.error = "Microphone access denied. Enable it in System Settings > Privacy & Security > Microphone."
                    }
                }
            }
        case .denied, .restricted:
            error = "Microphone access denied. Enable it in System Settings > Privacy & Security > Microphone."
        @unknown default:
            error = "Unable to determine microphone permission status."
        }
    }

    private func beginRecordingSession() {
        do {
            try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        } catch {
            self.error = "Cannot create recordings directory: \(error.localizedDescription)"
            return
        }

        let filename = "recording_\(Int(Date().timeIntervalSince1970)).m4a"
        let url = recordingsDir.appendingPathComponent(filename)

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.prepareToRecord()
            guard recorder.record() else {
                self.error = "Failed to start microphone recording."
                return
            }
            audioRecorder = recorder
            isRecording = true
            recordedURL = nil
            recordingDuration = 0
            recordingStartTime = ProcessInfo.processInfo.systemUptime

            durationTimer?.invalidate()
            durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isRecording else { return }
                    self.recordingDuration = ProcessInfo.processInfo.systemUptime - self.recordingStartTime
                }
            }
        } catch {
            self.error = "Failed to start recording: \(error.localizedDescription)"
        }
    }

    func stopRecording() {
        durationTimer?.invalidate()
        durationTimer = nil
        let url = audioRecorder?.url
        audioRecorder?.stop()
        audioRecorder = nil
        isRecording = false
        recordedURL = url
    }

    func previewRecording() {
        guard let url = recordedURL else { return }
        stopPreview()
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.play()
            previewPlayer = player
            isPlayingPreview = true
            let duration = player.duration
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.2, duration + 0.05)) { [weak self] in
                guard let self, self.previewPlayer === player else { return }
                self.isPlayingPreview = false
            }
        } catch {
            self.error = "Cannot preview recording: \(error.localizedDescription)"
        }
    }

    func stopPreview() {
        previewPlayer?.stop()
        previewPlayer = nil
        isPlayingPreview = false
    }

    /// Save the last recording to a custom sound pack or intensity folder.
    func saveToCustomPack(name: String) -> Bool {
        guard let url = recordedURL else { return false }
        stopPreview()
        let destDir = SoundPlayer.customSoundsRoot.appendingPathComponent(name, isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let destURL = destDir.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: url, to: destURL)
            error = nil
            return true
        } catch {
            self.error = "Failed to save: \(error.localizedDescription)"
            return false
        }
    }

    func listRecordings() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: recordingsDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "m4a" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }) ?? []
    }

    deinit {
        durationTimer?.invalidate()
        audioRecorder?.stop()
        previewPlayer?.stop()
    }
}
