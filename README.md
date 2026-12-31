# SlapBack

A macOS menu bar app that detects physical slaps on your MacBook and responds with sounds, screen effects, a floating combo HUD, haptic feedback, and custom automations.

SlapBack reads your MacBook's built-in Apple Silicon accelerometer via IOKit HID, classifies impacts by intensity (`Light`, `Medium`, `Hard`, `Extreme`), and triggers configurable audio-visual feedback in real time.

## Download

Signed `.dmg`, `.pkg`, and `.app.zip` releases are available on [GitHub Releases](https://github.com/jayluxferro/SlapBack/releases).

- **PKG Installer (`SlapBack-<version>.pkg`)** — signed macOS installer package that installs directly to `/Applications/SlapBack.app`
- **DMG Disk Image (`SlapBack-<version>.dmg`)** — signed disk image with drag-to-Applications install
- **App Archive (`SlapBack-<version>.app.zip`)** — standalone signed `SlapBack.app` bundle

## Requirements

- macOS 14.0+ (Sonoma or newer)
- Apple Silicon MacBook with built-in accelerometer (desktop Macs can still use **Test Slap** to preview all audio, visual, HUD, and scripting features)
- Xcode 15.0+ (to build from source)

## Building, Signing & Packaging

```bash
# Debug build (ad-hoc signed)
./build.sh debug

# Release build — signs with Developer ID Application + Hardened Runtime,
# signs the DMG, builds & signs the PKG with Developer ID Installer,
# and generates SHA256SUMS.txt
./build.sh release

# Release build without Developer ID signing (ad-hoc)
./build.sh release --no-sign

# Release build with Apple notarization & stapling
./build.sh release --notarize <keychain-profile>

# Run the built app
open build/SlapBack.app
```

Environment overrides supported by `build.sh`:
- `APP_SIGN_IDENTITY` — SHA-1 hash or common name of a `Developer ID Application` certificate
- `INSTALLER_SIGN_IDENTITY` — SHA-1 hash or common name of a `Developer ID Installer` certificate
- `NOTARY_PROFILE` — `xcrun notarytool` keychain profile name

### Running Tests

```bash
xcodebuild -project SlapBack.xcodeproj -scheme SlapBack -configuration Debug \
  CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual test
```

## How It Works

SlapBack activates and reads the MacBook's `AppleSPUHIDDevice` accelerometer via IOKit HID and processes samples through a drift-free STA/LTA (Short-Term Average / Long-Term Average) seismology ratio algorithm with hysteresis arming:

1. **AccelerometerReader** powers on `AppleSPUHIDDriver`, reads raw HID reports on a dedicated thread (~125Hz decimated to ~15.6Hz), and re-activates the sensor cleanly across sleep/wake.
2. **SlapDetector** runs lock-safe STA/LTA impact detection using fixed ring buffers with automatic baseline seeding, hysteresis re-arming, cooldown enforcement, and optional auto-calibration.
3. **SlapEngine** orchestrates audio, visual effects, floating HUD, haptics, combos, challenges, beatbox recording, gesture detection, and script actions on `@MainActor`.
4. **ComboTracker** tracks consecutive hits within a 2-second window and fires tier upgrades.

## Features

### Sound Packs
- **Bundled** — 7 pre-loaded packs: `punch`, `gentleman`, `goat`, `fart`, `male`, `sexy`, `yamete` (plus `numbered` reserved for combo voice announcements), with individual sound pinning and preview
- **Speech** — Text-to-speech reactions scaled by intensity and combo tier
- **System Sounds** — macOS built-in alert sounds mapped to intensity levels
- **Custom** — Import `.zip` sound packs (select and preview any installed pack directly) or drop `.mp3`, `.wav`, `.aiff`, `.m4a`, `.caf` files into per-intensity folders (`Light`, `Medium`, `Hard`, `Extreme`), or record directly from your microphone with live timer & preview

### Visual Effects & HUD
- **Dynamic Island / Notch HUD** — Non-activating pitch-black (`#000000`) Dynamic Island fused seamlessly into the MacBook camera notch (or centered top pill on external monitors) with rotating conic energy rim, expanding shockwave halo, physical recoil jolt, live 5-bar seismic waveform, 16-segment G-force LED meter, combo countdown bar, and live challenge telemetry
- **Screen Flash** — Multi-monitor colored border flash scaled by intensity (yellow to red)
- **Confetti** — Multi-monitor particle burst on hard/extreme hits and 3x+ combos
- **Impact Shockwave & Screen Shake** — Multi-monitor shockwave ripple overlay plus gentle window jolt on hard/extreme impacts
- All animations automatically respect macOS **Reduce Motion**

### Combo System & Gestures
- Consecutive hits within 2 seconds build combos: `Double!`, `Triple!`, `Mega!`, `Ultra!`, `GODLIKE!`
- Optional combo voice announcer on tier transitions
- Cooldown-aware **Gesture Detection** recognizing single, double, and triple taps
- Force Touch trackpad haptics with optional morse-style accessibility patterns

### Challenges & Beatbox Mode
- **Timed Challenges** with live progress bars, retry/dismiss controls, and persisted completion badges:
  - **Warmup** — 10 slaps in 30 seconds
  - **Combo King** — Hit a 5x combo in 60 seconds
  - **Speed Demon** — 20 slaps in 15 seconds
  - **Berserker** — 50 slaps in 60 seconds
  - **Combo Master** — Hit a 10x combo in 120 seconds
  - **Lightning** — 30 slaps in 10 seconds
- **Beatbox Mode** — Record a slap rhythm with automatic start-time normalization, loop playback with `0.5x–2.0x` speed control, and instant clear

### Automation (Slap Actions)
Run custom scripts on every slap detection (with a built-in **Test** button and status readout):
- Shell & executable scripts (`.sh`, Python, zsh, etc. — preserves shebang when executable)
- AppleScript (`.scpt`, `.applescript` — executed via `osascript` with intensity argument)
- Shortcuts (`.shortcut` — executed via `shortcuts run -i`)

Environment variables passed to scripts:
- `SLAPBACK_INTENSITY` — `Light`, `Medium`, `Hard`, or `Extreme`
- `SLAPBACK_INTENSITY_RAW` — `1`, `2`, `3`, or `4`
- `SLAPBACK_MAGNITUDE` — peak deviation in `g`
- `SLAPBACK_COMBO` — current combo count

### System & Quality of Life
- **Interactive Menu Bar Popover** — Live sliders for sensitivity & volume, quick sound pack switcher, effect toggles, and one-click **Test Slap**
- **Global Hotkey** — `Ctrl+Shift+S` to toggle detection anytime
- **Focus / DND Awareness** — Reads macOS Do Not Disturb assertions to mute feedback automatically while Focus is active
- **CoreAudio Ducking** — Zero-latency, race-free system volume ducking that always restores your original volume
- **Idle Taunts** — Spoken taunts after configurable inactivity (auto-silenced when slapped)
- **USB Monitoring** — Debounced sounds on USB device connect/disconnect
- **Guided Calibration Wizard** — Interactive two-step tap/slap sensitivity calibration
- **Statistics** — Session & all-time counters, peak `g`-force, intensity breakdown bars, milestone & combo record notifications, and clipboard export
- **Keychain Backup** — Atomic Keychain backup/restore for all settings
- **Accelerometer Visualizer** — Live deviation & STA/LTA ratio graphs with threshold line and simulated slap triggers

## Settings

Click the hand icon in the menu bar for quick controls, or open the full resizable Settings window:

| Tab | What it configures |
|-----|-------------------|
| **General** | Sensitivity, cooldown, auto-calibrate, gesture detection, calibration wizard, test slap, Focus awareness, launch at login |
| **Sound** | Volume, dynamic volume, sound pack selection, bundled pack/file picker, custom pack selector, `.zip` pack import |
| **Effects** | Floating HUD, screen flash, confetti, shockwave/shake, combo announcer, CoreAudio ducking, haptics, idle taunts, notifications |
| **Fun** | Timed slap challenges, beatbox mode with speed control, accelerometer debug visualizer |
| **Stats** | Session & all-time statistics, intensity breakdown chart, copy stats, reset |
| **Advanced** | USB sounds, slap action scripts with Test button, microphone sound recorder with preview, Keychain backup/restore |

## Architecture

```text
SlapBack/
├── SlapBackApp.swift          App entry point, .window MenuBarExtra, lifecycle
├── SlapEngine.swift           Central @MainActor orchestrator
├── AccelerometerReader.swift  Thread-safe IOKit HID accelerometer interface
├── SlapDetector.swift         Lock-safe STA/LTA detector with ring buffers
├── SoundPlayer.swift          Bundled, speech, system, and custom pack playback
├── SoundRecorder.swift        Mic recorder with TCC permission & preview
├── SoundPackImporter.swift    Async sanitized .zip pack importer
├── SlapHUD.swift              Floating non-activating combo & intensity HUD
├── BrandTheme.swift           SPERIXLABS brand palette & high-contrast button styles
├── ScreenFlash.swift          Multi-monitor border flash overlay
├── ScreenShake.swift          Multi-monitor impact shockwave & window shake
├── ConfettiView.swift         Multi-monitor particle confetti overlay
├── HapticManager.swift        Force Touch trackpad haptics & morse patterns
├── ComboTracker.swift         Combo counting and tier progression
├── GestureDetector.swift      Cooldown-aware single/double/triple tap detection
├── SlapStats.swift            Session & all-time stats, intensity breakdown, notifications
├── SlapChallenge.swift        Timed challenges with persisted completions
├── BeatboxMode.swift          Normalized rhythm recording & variable-speed loop
├── SlapActions.swift          Shell, AppleScript, and Shortcuts runner
├── IdleTaunts.swift           Inactivity speech taunts
├── FocusMonitor.swift         Focus/DND detection & CoreAudio volume ducking
├── USBMonitor.swift           IOKit USB attach/detach notifications
├── GlobalHotkey.swift         Carbon Ctrl+Shift+S global toggle
├── KeychainStore.swift        Atomic Keychain settings backup/restore
├── WindowManager.swift        Centralized window lifecycle & deminiaturize
├── SettingsStore.swift        @AppStorage persistence, engine sync, Login Items
├── MenuBarView.swift          Interactive menu bar popover UI
├── SettingsView.swift         6-tab resizable Settings window
├── OnboardingView.swift       First-launch setup wizard with live test
├── CalibrationView.swift      Two-step guided sensitivity calibration
└── DebugVisualizerView.swift  Real-time accelerometer & STA/LTA graphs

SlapBackTests/
└── SlapBackTests.swift        Unit & regression tests
```

## License

[MIT License](LICENSE)
