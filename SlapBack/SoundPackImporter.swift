import AppKit
import Foundation
import UniformTypeIdentifiers

struct SoundPackImportResult: Sendable {
    let success: Bool
    let packName: String
    let importedCount: Int
    let message: String
}

enum SoundPackImporter {
    private static let supportedExtensions: Set<String> = ["mp3", "wav", "aiff", "m4a", "caf"]
    private static let reservedNames: Set<String> = ["light", "medium", "hard", "extreme", "all", "numbered"]

    /// Sanitize an archive filename into a safe, non-reserved directory name.
    static func sanitizePackName(_ raw: String) -> String {
        let lower = raw.lowercased().replacingOccurrences(of: " ", with: "_")
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-")
        let scalars = lower.unicodeScalars.filter { allowed.contains($0) }
        var cleaned = String(String.UnicodeScalarView(scalars))
            .trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        if cleaned.isEmpty {
            cleaned = "custom_pack"
        }
        if reservedNames.contains(cleaned) {
            cleaned += "_pack"
        }
        return cleaned
    }

    /// Import a .zip file as a custom sound pack into `soundsRoot` (defaults to Application Support).
    /// Runs off the main thread when called from async context; never modifies an existing pack if validation fails.
    static func importZip(
        from url: URL,
        soundsRoot: URL? = nil
    ) -> SoundPackImportResult {
        let fm = FileManager.default
        let rootDir: URL
        if let soundsRoot {
            rootDir = soundsRoot
        } else {
            let supportDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.temporaryDirectory
            rootDir = supportDir.appendingPathComponent("SlapBack/Sounds", isDirectory: true)
        }

        let packName = sanitizePackName(url.deletingPathExtension().lastPathComponent)
        let destDir = rootDir.appendingPathComponent(packName, isDirectory: true)

        let tempDir = fm.temporaryDirectory.appendingPathComponent("slapback_import_\(UUID().uuidString)", isDirectory: true)
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("slapback_stage_\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: tempDir)
            try? fm.removeItem(at: stagingDir)
        }

        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            task.arguments = ["-xk", url.path, tempDir.path]
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try task.run()
            task.waitUntilExit()

            guard task.terminationStatus == 0 else {
                return SoundPackImportResult(
                    success: false,
                    packName: packName,
                    importedCount: 0,
                    message: "Failed to unzip archive."
                )
            }

            var count = 0
            if let enumerator = fm.enumerator(
                at: tempDir,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) {
                while let fileURL = enumerator.nextObject() as? URL {
                    let pathComponents = fileURL.pathComponents
                    if pathComponents.contains("__MACOSX") { continue }
                    let filename = fileURL.lastPathComponent
                    if filename.hasPrefix(".") || filename.hasPrefix("._") { continue }

                    let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard values?.isRegularFile == true, values?.isSymbolicLink != true else { continue }
                    guard supportedExtensions.contains(fileURL.pathExtension.lowercased()) else { continue }

                    let stagedDest = stagingDir.appendingPathComponent(filename)
                    if fm.fileExists(atPath: stagedDest.path) {
                        try? fm.removeItem(at: stagedDest)
                    }
                    try fm.copyItem(at: fileURL, to: stagedDest)
                    count += 1
                }
            }

            guard count > 0 else {
                return SoundPackImportResult(
                    success: false,
                    packName: packName,
                    importedCount: 0,
                    message: "No supported audio files (.mp3, .wav, .aiff, .m4a, .caf) found in zip."
                )
            }

            // Only now touch destination directory — existing pack stays intact on invalid zips.
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
            let stagedFiles = try fm.contentsOfDirectory(at: stagingDir, includingPropertiesForKeys: nil)
            for file in stagedFiles {
                let finalDest = destDir.appendingPathComponent(file.lastPathComponent)
                if fm.fileExists(atPath: finalDest.path) {
                    try fm.removeItem(at: finalDest)
                }
                try fm.moveItem(at: file, to: finalDest)
            }

            return SoundPackImportResult(
                success: true,
                packName: packName,
                importedCount: count,
                message: "Imported \(count) sound(s) as '\(packName)'."
            )
        } catch {
            return SoundPackImportResult(
                success: false,
                packName: packName,
                importedCount: 0,
                message: "Import failed: \(error.localizedDescription)"
            )
        }
    }

    /// Open file picker for .zip import and perform extraction asynchronously off the main thread.
    @MainActor
    static func showImportDialog(completion: @escaping @MainActor (SoundPackImportResult) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Import Sound Pack"
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task.detached(priority: .userInitiated) {
                let result = importZip(from: url)
                await MainActor.run {
                    completion(result)
                }
            }
        }
    }
}
