import AVFoundation
import AppKit

enum SoundPack: String, CaseIterable, Identifiable {
    case bundled = "Bundled Sounds"
    case speech = "Speech"
    case systemSounds = "System Sounds"
    case custom = "Custom"

    var id: String { rawValue }
}

@MainActor
final class SoundPlayer {
    var volume: Float = 0.7
    var dynamicVolume: Bool = true
    var selectedPack: SoundPack = .bundled
    var selectedBundledPack: String = "all"
    var selectedBundledFile: String = ""
    /// Empty string means intensity folders (Light/Medium/Hard/Extreme); non-empty selects a named custom pack.
    var selectedCustomPack: String = ""

    private let synthesizer = AVSpeechSynthesizer()
    private var playerPool: [AVAudioPlayer] = []
    private let maxPoolSize = 6

    /// Supported audio formats natively decoded by AVAudioPlayer on macOS.
    static let supportedExtensions: Set<String> = ["mp3", "wav", "aiff", "m4a", "caf"]
    static let intensityFolderNames: [String] = ["Light", "Medium", "Hard", "Extreme"]
    private static let intensityFolderSet: Set<String> = Set(intensityFolderNames.map { $0.lowercased() })

    /// Packs reserved for combo announcements — excluded from "all" rotation.
    private let announcementPacks: Set<String> = ["numbered"]

    // Bundled sounds: folder name -> [URLs]
    private(set) var bundledSounds: [String: [URL]] = [:]
    private(set) var bundledSoundsLoaded = false

    var availableBundledPacks: [String] {
        bundledSounds.keys
            .filter { !announcementPacks.contains($0) }
            .sorted()
    }

    private let speechPhrases: [SlapIntensity: [String]] = [
        .light: ["Hey!", "Watch it.", "Excuse me?", "Hmm?", "I felt that.", "Easy there.", "Ahem."],
        .medium: ["Ow!", "That hurt!", "What was that for?", "Cut it out!", "Rude.", "Seriously?", "Not cool."],
        .hard: ["OUCH!", "Stop it!", "That's gonna leave a mark!", "This is abuse!", "WHY?!"],
        .extreme: ["HELP!", "I'M DYING!", "CALL 911!", "MAYDAY!", "WHAT DID I EVER DO TO YOU?!"]
    ]

    private let comboPhrases: [ComboTier: [String]] = [
        .double: ["Again?!", "Round two!"],
        .triple: ["Combo!", "A triple!"],
        .mega: ["Mega combo!", "STOP! I YIELD!"],
        .ultra: ["ULTRA COMBO!", "I need a doctor!"],
        .godlike: ["GODLIKE!", "THIS IS MADNESS!"]
    ]

    private let systemSoundMap: [SlapIntensity: [String]] = [
        .light: ["Tink", "Pop", "Morse"],
        .medium: ["Basso", "Frog", "Purr"],
        .hard: ["Funk", "Sosumi", "Blow"],
        .extreme: ["Hero", "Submarine", "Glass"]
    ]

    init() {
        loadBundledSounds()
    }

    static var customSoundsRoot: URL {
        let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return supportDir.appendingPathComponent("SlapBack/Sounds", isDirectory: true)
    }

    func play(for event: SlapEvent, combo: ComboState) {
        let effectiveVolume: Float
        if dynamicVolume {
            let scale = Float(min(1.0, max(0.3, event.magnitude * 1.5)))
            effectiveVolume = volume * scale
        } else {
            effectiveVolume = volume
        }

        switch selectedPack {
        case .bundled:
            playBundledSound(for: event, volume: effectiveVolume)
        case .speech:
            playSpeech(for: event, combo: combo, volume: effectiveVolume)
        case .systemSounds:
            playSystemSound(for: event, volume: effectiveVolume)
        case .custom:
            playCustomSound(for: event, volume: effectiveVolume)
        }
    }

    func previewPack(_ packName: String) {
        guard let file = candidatesForPack(packName).randomElement() else { return }
        playAudioFile(file, volume: volume)
    }

    func previewCustomPack(_ packName: String) {
        guard let file = Self.customSoundFiles(inPack: packName).randomElement() else { return }
        playAudioFile(file, volume: volume)
    }

    func previewFile(_ url: URL) {
        playAudioFile(url, volume: volume)
    }

    func soundFiles(for packName: String) -> [URL] {
        bundledSounds[packName] ?? []
    }

    /// Delete a named custom sound pack from Application Support (refuses to delete intensity folders).
    static func deleteCustomPack(_ name: String) -> Bool {
        guard !intensityFolderSet.contains(name.lowercased()),
              !name.contains("/"),
              !name.contains("..") else {
            return false
        }
        let packDir = customSoundsRoot.appendingPathComponent(name, isDirectory: true)
        do {
            try FileManager.default.removeItem(at: packDir)
            return true
        } catch {
            print("[SlapBack] Failed to delete pack \(name): \(error)")
            return false
        }
    }

    /// List imported/named custom packs in Application Support (excluding Light/Medium/Hard/Extreme intensity folders).
    static func customPacks() -> [String] {
        guard let dirs = try? FileManager.default.contentsOfDirectory(
            at: customSoundsRoot,
            includingPropertiesForKeys: [.isDirectoryKey]
        ).filter({ url in
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            guard isDir else { return false }
            let name = url.lastPathComponent
            guard !name.hasPrefix("."), !intensityFolderSet.contains(name.lowercased()) else { return false }
            return !customSoundFiles(inPack: name).isEmpty
        }) else {
            return []
        }
        return dirs.map(\.lastPathComponent).sorted()
    }

    /// Audio files inside a named custom pack or intensity folder.
    static func customSoundFiles(inPack name: String) -> [URL] {
        let dir = customSoundsRoot.appendingPathComponent(name, isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { url in
                !url.lastPathComponent.hasPrefix(".") &&
                supportedExtensions.contains(url.pathExtension.lowercased())
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }) ?? []
    }

    /// File counts for each intensity folder (Light, Medium, Hard, Extreme).
    static func intensityFileCounts() -> [String: Int] {
        var result: [String: Int] = [:]
        for folder in intensityFolderNames {
            result[folder] = customSoundFiles(inPack: folder).count
        }
        return result
    }

    func soundCount(for packName: String) -> Int {
        if packName == "all" {
            return bundledSounds
                .filter { !announcementPacks.contains($0.key) }
                .values.reduce(0) { $0 + $1.count }
        }
        return bundledSounds[packName]?.count ?? 0
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        playerPool.forEach { $0.stop() }
        playerPool.removeAll()
    }

    /// Play a combo tier announcement from the numbered sounds.
    func playComboAnnouncement(tier: Int) {
        playerPool.forEach { $0.stop() }
        playerPool.removeAll()
        synthesizer.stopSpeaking(at: .immediate)

        let tierStr = "\(max(1, min(tier, 9)))"
        if let files = bundledSounds["numbered"]?.filter({ $0.lastPathComponent.hasPrefix("\(tierStr)_") }),
           let file = files.randomElement() {
            playAudioFile(file, volume: volume)
        }
    }

    private func candidatesForPack(_ packName: String) -> [URL] {
        if packName == "all" {
            return bundledSounds
                .filter { !announcementPacks.contains($0.key) }
                .values.flatMap { $0 }
        }
        return bundledSounds[packName] ?? []
    }

    // MARK: - Bundled Sounds

    private func loadBundledSounds() {
        guard let resourcePath = Bundle.main.resourcePath else { return }
        let soundsPath = (resourcePath as NSString).appendingPathComponent("Sounds")
        let fm = FileManager.default

        guard let enumerator = fm.enumerator(atPath: soundsPath) else { return }
        while let relativePath = enumerator.nextObject() as? String {
            let url = URL(fileURLWithPath: soundsPath).appendingPathComponent(relativePath)
            guard !url.lastPathComponent.hasPrefix("."),
                  Self.supportedExtensions.contains(url.pathExtension.lowercased()) else { continue }
            let folder = (relativePath as NSString).deletingLastPathComponent
            guard !folder.isEmpty else { continue }
            bundledSounds[folder, default: []].append(url)
        }
        for key in bundledSounds.keys {
            bundledSounds[key]?.sort { $0.lastPathComponent < $1.lastPathComponent }
        }
        bundledSoundsLoaded = !bundledSounds.isEmpty
    }

    private func playBundledSound(for event: SlapEvent, volume: Float) {
        guard bundledSoundsLoaded else {
            playSystemSound(for: event, volume: volume)
            return
        }

        if !selectedBundledFile.isEmpty {
            // Search inside the selected pack first to prevent cross-pack filename collisions (e.g. 1_1.mp3).
            let scopedFiles = candidatesForPack(selectedBundledPack)
            if let pinned = scopedFiles.first(where: { $0.lastPathComponent == selectedBundledFile }) {
                playAudioFile(pinned, volume: volume)
                return
            }
            let nonAnnouncementFiles = bundledSounds
                .filter { !announcementPacks.contains($0.key) }
                .values.flatMap { $0 }
            if let pinned = nonAnnouncementFiles.first(where: { $0.lastPathComponent == selectedBundledFile }) {
                playAudioFile(pinned, volume: volume)
                return
            }
        }

        let candidates = candidatesForPack(selectedBundledPack)
        guard let file = candidates.randomElement() else {
            playSystemSound(for: event, volume: volume)
            return
        }
        playAudioFile(file, volume: volume)
    }

    // MARK: - Speech

    private func playSpeech(for event: SlapEvent, combo: ComboState, volume: Float) {
        synthesizer.stopSpeaking(at: .immediate)
        let phrase: String
        if combo.tier != .none, let combos = comboPhrases[combo.tier], !combos.isEmpty {
            phrase = combos.randomElement() ?? "Combo!"
        } else if let phrases = speechPhrases[event.intensity], !phrases.isEmpty {
            phrase = phrases.randomElement() ?? "Ow!"
        } else {
            phrase = "Ow!"
        }

        let utterance = AVSpeechUtterance(string: phrase)
        utterance.volume = volume
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.1
        if let voice = AVSpeechSynthesisVoice(language: "en-US") {
            utterance.voice = voice
        }
        synthesizer.speak(utterance)
    }

    // MARK: - System / Custom

    private func playSystemSound(for event: SlapEvent, volume: Float) {
        guard let soundNames = systemSoundMap[event.intensity],
              let name = soundNames.randomElement() else { return }
        if let sound = NSSound(named: NSSound.Name(name)) {
            sound.volume = volume
            sound.play()
        }
    }

    private func playCustomSound(for event: SlapEvent, volume: Float) {
        // 1. If a specific custom pack is chosen, play from that pack.
        if !selectedCustomPack.isEmpty {
            let files = Self.customSoundFiles(inPack: selectedCustomPack)
            if let file = files.randomElement() {
                playAudioFile(file, volume: volume)
                return
            }
        }

        // 2. Otherwise check intensity-mapped folder (Light/Medium/Hard/Extreme).
        let intensityFiles = Self.customSoundFiles(inPack: event.intensity.label)
        if let file = intensityFiles.randomElement() {
            playAudioFile(file, volume: volume)
            return
        }

        // 3. Fall back to any installed custom pack or intensity folder with files, then speech.
        for pack in Self.customPacks() {
            if let file = Self.customSoundFiles(inPack: pack).randomElement() {
                playAudioFile(file, volume: volume)
                return
            }
        }
        for folder in Self.intensityFolderNames {
            if let file = Self.customSoundFiles(inPack: folder).randomElement() {
                playAudioFile(file, volume: volume)
                return
            }
        }

        playSpeech(for: event, combo: .none, volume: volume)
    }

    // MARK: - Player Pool

    private func playAudioFile(_ url: URL, volume: Float) {
        playerPool.removeAll { !$0.isPlaying }
        if playerPool.count >= maxPoolSize {
            playerPool.first?.stop()
            playerPool.removeFirst()
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = volume
            player.prepareToPlay()
            player.play()
            playerPool.append(player)
        } catch {
            print("[SlapBack] Failed to play \(url.lastPathComponent): \(error)")
        }
    }
}
