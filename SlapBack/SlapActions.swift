import AppKit
import Foundation

/// Executes user-configured shell scripts, AppleScripts, or Shortcuts on slap detection.
@MainActor
final class SlapActions: ObservableObject {
    var enabled: Bool = false
    var scriptPath: String = ""
    @Published var lastStatus: String = ""
    @Published var lastSucceeded: Bool = true

    func run(intensity: SlapIntensity, magnitude: Double = 0, comboCount: Int = 1) {
        guard enabled else { return }
        execute(path: scriptPath, intensity: intensity, magnitude: magnitude, comboCount: comboCount)
    }

    /// Manually test the configured script even if actions toggle is off.
    func testRun() {
        execute(path: scriptPath, intensity: .medium, magnitude: SlapIntensity.medium.simulatedMagnitude, comboCount: 1)
    }

    private func execute(path rawPath: String, intensity: SlapIntensity, magnitude: Double, comboCount: Int) {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastSucceeded = false
            lastStatus = "No script path configured."
            return
        }

        let expanded = (trimmed as NSString).expandingTildeInPath
        let isShortcut = expanded.lowercased().hasSuffix(".shortcut")
        let fm = FileManager.default

        // Shortcuts can be specified either as a `.shortcut` file path or as a shortcut name.
        if !isShortcut && !fm.fileExists(atPath: expanded) {
            lastSucceeded = false
            lastStatus = "Script not found: \(expanded)"
            return
        }

        Task.detached(priority: .utility) {
            let result = Self.runProcess(
                expandedPath: expanded,
                intensity: intensity,
                magnitude: magnitude,
                comboCount: comboCount
            )
            await MainActor.run { [weak self] in
                self?.lastSucceeded = result.success
                self?.lastStatus = result.message
            }
        }
    }

    nonisolated private static func runProcess(
        expandedPath: String,
        intensity: SlapIntensity,
        magnitude: Double,
        comboCount: Int
    ) -> (success: Bool, message: String) {
        let lower = expandedPath.lowercased()
        let task = Process()
        var tempInputURL: URL?
        defer {
            if let tempInputURL {
                try? FileManager.default.removeItem(at: tempInputURL)
            }
        }

        var env = ProcessInfo.processInfo.environment
        env["SLAPBACK_INTENSITY"] = intensity.label
        env["SLAPBACK_INTENSITY_RAW"] = "\(intensity.rawValue)"
        env["SLAPBACK_MAGNITUDE"] = String(format: "%.4f", magnitude)
        env["SLAPBACK_COMBO"] = "\(comboCount)"
        task.environment = env

        if lower.hasSuffix(".scpt") || lower.hasSuffix(".applescript") {
            // Use osascript subprocess for thread-safety and argument passing.
            task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            task.arguments = [expandedPath, intensity.label]
        } else if lower.hasSuffix(".shortcut") {
            let shortcutName = ((expandedPath as NSString).lastPathComponent as NSString).deletingPathExtension
            let inputURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("slapback_shortcut_\(UUID().uuidString).txt")
            try? intensity.label.write(to: inputURL, atomically: true, encoding: .utf8)
            tempInputURL = inputURL

            task.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            task.arguments = ["run", shortcutName, "-i", inputURL.path]
        } else {
            if FileManager.default.isExecutableFile(atPath: expandedPath) {
                // Run directly to preserve #!/usr/bin/env python3, #!/bin/zsh, etc.
                task.executableURL = URL(fileURLWithPath: expandedPath)
                task.arguments = [intensity.label]
            } else {
                task.executableURL = URL(fileURLWithPath: "/bin/sh")
                task.arguments = [expandedPath, intensity.label]
            }
        }

        let stderrPipe = Pipe()
        task.standardOutput = FileHandle.nullDevice
        task.standardError = stderrPipe

        do {
            try task.run()
            task.waitUntilExit()
            if task.terminationStatus == 0 {
                return (true, "Ran successfully (\(intensity.label))")
            } else {
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let detail = errStr.isEmpty ? "exit \(task.terminationStatus)" : errStr
                return (false, "Action failed: \(detail)")
            }
        } catch {
            return (false, "Failed to run script: \(error.localizedDescription)")
        }
    }
}
