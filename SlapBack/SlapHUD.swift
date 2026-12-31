import AppKit
import SwiftUI

/// Computed display geometry for anchoring SlapHUD seamlessly around the MacBook notch
/// (or as a centered top Dynamic Island capsule on non-notched displays), including
/// transparent halo padding so outer glows, recoil physics, and shockwave rings never clip.
struct NotchGeometry: Equatable, Sendable {
    let hasNotch: Bool
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let wingWidth: CGFloat
    let trayHeight: CGFloat
    let islandWidth: CGFloat
    let islandHeight: CGFloat
    let sidePadding: CGFloat
    let bottomPadding: CGFloat
    let panelFrame: NSRect

    static func compute(
        screenFrame: NSRect,
        visibleFrame: NSRect,
        safeTopInset: CGFloat,
        auxLeft: NSRect?,
        auxRight: NSRect?
    ) -> NotchGeometry {
        let sidePadding: CGFloat = 28
        let bottomPadding: CGFloat = 28

        if safeTopInset > 0 {
            let notchWidth: CGFloat
            let centerX: CGFloat
            if let left = auxLeft, let right = auxRight, right.minX > left.maxX {
                notchWidth = max(150, min(260, right.minX - left.maxX))
                centerX = (left.maxX + right.minX) / 2.0
            } else {
                notchWidth = 185
                centerX = screenFrame.midX
            }

            let notchHeight = max(32, safeTopInset)
            let wingWidth: CGFloat = 134
            let trayHeight: CGFloat = 34
            let islandWidth = notchWidth + wingWidth * 2
            let islandHeight = notchHeight + trayHeight

            let panelWidth = islandWidth + sidePadding * 2
            let panelHeight = islandHeight + bottomPadding

            // Top edge sits strictly flush with screenFrame.maxY so pure #000000 fuses into the bezel.
            let x = round(centerX - panelWidth / 2.0)
            let y = round(screenFrame.maxY - panelHeight)

            return NotchGeometry(
                hasNotch: true,
                notchWidth: notchWidth,
                notchHeight: notchHeight,
                wingWidth: wingWidth,
                trayHeight: trayHeight,
                islandWidth: islandWidth,
                islandHeight: islandHeight,
                sidePadding: sidePadding,
                bottomPadding: bottomPadding,
                panelFrame: NSRect(x: x, y: y, width: panelWidth, height: panelHeight)
            )
        } else {
            // Non-notched display: sleek pitch-black Dynamic Island pill anchored near top center.
            let islandWidth: CGFloat = 320
            let islandHeight: CGFloat = 68
            let panelWidth = islandWidth + sidePadding * 2
            let panelHeight = islandHeight + bottomPadding + 8
            let x = round(screenFrame.midX - panelWidth / 2.0)
            let y = round(visibleFrame.maxY - panelHeight)

            return NotchGeometry(
                hasNotch: false,
                notchWidth: 0,
                notchHeight: 36,
                wingWidth: islandWidth / 2.0,
                trayHeight: 32,
                islandWidth: islandWidth,
                islandHeight: islandHeight,
                sidePadding: sidePadding,
                bottomPadding: bottomPadding,
                panelFrame: NSRect(x: x, y: y, width: panelWidth, height: panelHeight)
            )
        }
    }

    @MainActor
    static func forScreen(_ screen: NSScreen) -> NotchGeometry {
        compute(
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            safeTopInset: screen.safeAreaInsets.top,
            auxLeft: screen.auxiliaryTopLeftArea,
            auxRight: screen.auxiliaryTopRightArea
        )
    }
}

/// Non-activating Dynamic Island / Notch-centered HUD with pitch-black bezel blending,
/// animated conic energy rim, expanding shockwave halo, seismic equalizer bars,
/// 16-segment G-force meter, and combo countdown bar.
@MainActor
final class SlapHUD {
    var enabled: Bool = true

    private var panel: NSPanel?
    private let state = HUDState()
    private var dismissWorkItem: DispatchWorkItem?
    private var hidePanelWorkItem: DispatchWorkItem?
    private var recoilResetWorkItem: DispatchWorkItem?

    func show(
        intensity: SlapIntensity,
        magnitude: Double,
        combo: ComboState,
        challengeStatus: String? = nil
    ) {
        guard enabled else { return }

        state.intensity = intensity
        state.magnitude = magnitude
        state.combo = combo
        state.gestureLabel = nil
        state.challengeStatus = challengeStatus
        state.impactDate = Date()
        state.pulseToken &+= 1
        present(withRecoilFor: intensity)
    }

    func showGesture(_ gesture: GestureType) {
        guard enabled else { return }

        state.gestureLabel = gesture.rawValue
        state.impactDate = Date()
        state.pulseToken &+= 1
        present(withRecoilFor: .medium)
    }

    func hide() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        hidePanelWorkItem?.cancel()
        hidePanelWorkItem = nil
        recoilResetWorkItem?.cancel()
        recoilResetWorkItem = nil
        state.isExpanded = false
        state.isVisible = false
        state.recoilOffset = 0
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    private func targetScreen() -> NSScreen? {
        if let main = NSScreen.main, main.safeAreaInsets.top > 0 {
            return main
        }
        return NSScreen.main ?? NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first
    }

    private func present(withRecoilFor intensity: SlapIntensity) {
        guard let screen = targetScreen() else { return }
        let geometry = NotchGeometry.forScreen(screen)
        state.geometry = geometry
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        state.reduceMotion = reduceMotion

        let hudPanel: NSPanel
        if let existing = panel {
            hudPanel = existing
            hudPanel.setFrame(geometry.panelFrame, display: true)
        } else {
            let p = NSPanel(
                contentRect: geometry.panelFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            // Sit cleanly above the menu bar so the black island fuses directly with the hardware notch.
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.contentView = NSHostingView(rootView: DynamicIslandHUDView(state: state))
            panel = p
            hudPanel = p
        }

        dismissWorkItem?.cancel()
        hidePanelWorkItem?.cancel()
        recoilResetWorkItem?.cancel()

        state.isVisible = true
        hudPanel.alphaValue = 1
        hudPanel.orderFrontRegardless()

        if reduceMotion {
            state.isExpanded = true
            state.recoilOffset = 0
        } else {
            // Trigger elastic expand (if freshly opened) + tactile physical impact recoil + shockwave ring.
            let wasExpanded = state.isExpanded
            let jolt: CGFloat = switch intensity {
            case .light: 2.0
            case .medium: 3.5
            case .hard: 5.0
            case .extreme: 7.0
            }

            let fireImpact: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                withAnimation(.spring(response: 0.28, dampingFraction: 0.68)) {
                    self.state.isExpanded = true
                }
                withAnimation(.spring(response: 0.14, dampingFraction: 0.55)) {
                    self.state.recoilOffset = jolt
                }
                // Shockwave ring expansion from 0 -> 1
                self.state.shockwaveProgress = 0
                withAnimation(.easeOut(duration: 0.55)) {
                    self.state.shockwaveProgress = 1.0
                }
                // Combo window countdown bar reset 1 -> 0 over 2.0s
                self.state.comboCountdown = 1.0
                withAnimation(.linear(duration: 2.0)) {
                    self.state.comboCountdown = 0.0
                }

                let settle = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.52)) {
                        self.state.recoilOffset = 0
                    }
                }
                self.recoilResetWorkItem = settle
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: settle)
            }

            if wasExpanded {
                fireImpact()
            } else {
                Task { @MainActor in
                    fireImpact()
                }
            }
        }

        let retractWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.state.reduceMotion {
                self.state.isExpanded = false
                self.state.isVisible = false
                self.panel?.orderOut(nil)
                return
            }

            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                self.state.isExpanded = false
                self.state.recoilOffset = 0
            }

            let orderOutWork = DispatchWorkItem { [weak self] in
                guard let self, !self.state.isExpanded else { return }
                self.state.isVisible = false
                self.panel?.orderOut(nil)
            }
            self.hidePanelWorkItem = orderOutWork
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34, execute: orderOutWork)
        }
        dismissWorkItem = retractWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: retractWork)
    }
}

@MainActor
private final class HUDState: ObservableObject {
    @Published var intensity: SlapIntensity = .light
    @Published var magnitude: Double = 0
    @Published var combo: ComboState = .none
    @Published var gestureLabel: String?
    @Published var challengeStatus: String?
    @Published var isExpanded: Bool = false
    @Published var isVisible: Bool = false
    @Published var reduceMotion: Bool = false
    @Published var recoilOffset: CGFloat = 0
    @Published var shockwaveProgress: CGFloat = 1.0
    @Published var comboCountdown: CGFloat = 0.0
    @Published var impactDate: Date = Date()
    @Published var pulseToken: UInt64 = 0
    @Published var geometry: NotchGeometry = NotchGeometry(
        hasNotch: false,
        notchWidth: 0,
        notchHeight: 36,
        wingWidth: 160,
        trayHeight: 32,
        islandWidth: 320,
        islandHeight: 68,
        sidePadding: 28,
        bottomPadding: 28,
        panelFrame: NSRect(x: 0, y: 0, width: 376, height: 104)
    )
}

// MARK: - Seamless Hardware Notch Shapes

/// Filled Dynamic Island silhouette fused flush to the MacBook top bezel with concave shoulder ears.
private struct NotchIslandShape: Shape {
    var topEarRadius: CGFloat = 12
    var bottomCornerRadius: CGFloat = 20

    func path(in rect: CGRect) -> Path {
        let ear = min(topEarRadius, rect.height * 0.32)
        let br = min(bottomCornerRadius, rect.height * 0.48, max(0, (rect.width - ear * 2) * 0.5))

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + ear, y: rect.minY + ear),
            control: CGPoint(x: rect.minX + ear, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + ear, y: rect.maxY - br))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + ear + br, y: rect.maxY),
            control: CGPoint(x: rect.minX + ear, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - ear - br, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - ear, y: rect.maxY - br),
            control: CGPoint(x: rect.maxX - ear, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - ear, y: rect.minY + ear))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - ear, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

/// Open perimeter path (left ear -> bottom -> right ear, NO top line!) so the glowing rim
/// melts invisibly into the pitch-black MacBook bezel without any seam across the top edge.
private struct NotchOpenRimShape: Shape {
    var topEarRadius: CGFloat = 12
    var bottomCornerRadius: CGFloat = 20

    func path(in rect: CGRect) -> Path {
        let ear = min(topEarRadius, rect.height * 0.32)
        let br = min(bottomCornerRadius, rect.height * 0.48, max(0, (rect.width - ear * 2) * 0.5))

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + ear, y: rect.minY + ear),
            control: CGPoint(x: rect.minX + ear, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + ear, y: rect.maxY - br))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + ear + br, y: rect.maxY),
            control: CGPoint(x: rect.minX + ear, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - ear - br, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - ear, y: rect.maxY - br),
            control: CGPoint(x: rect.maxX - ear, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - ear, y: rect.minY + ear))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - ear, y: rect.minY)
        )
        return path
    }
}

// MARK: - Dynamic Island View

private struct DynamicIslandHUDView: View {
    @ObservedObject var state: HUDState

    // SPERIXLABS dark-plate luminous palette on pure #000000 hardware bezel black
    private let prussianGlow = Color(nsColor: SperixBrand.prussianDark) // #7EB6E6
    private let iceCyan = Color(.sRGB, red: 0.72, green: 0.87, blue: 1.0, opacity: 1.0)
    private let crimsonBright = Color(.sRGB, red: 0.94, green: 0.34, blue: 0.44, opacity: 1.0)
    private let crimsonDeep = Color(nsColor: SperixBrand.crimson) // #9B1C2E
    private let paperWhite = Color(nsColor: SperixBrand.mineralPaper) // #FAFBFD

    var body: some View {
        let geom = state.geometry
        TimelineView(.animation(paused: !state.isVisible || state.reduceMotion)) { timeline in
            let now = timeline.date
            let elapsed = max(0, now.timeIntervalSince(state.impactDate))
            let phase = now.timeIntervalSinceReferenceDate

            ZStack(alignment: .top) {
                if geom.hasNotch {
                    notchedIsland(geom: geom, phase: phase, elapsed: elapsed)
                } else {
                    floatingIsland(geom: geom, phase: phase, elapsed: elapsed)
                        .padding(.top, 8)
                }
            }
            .frame(width: geom.panelFrame.width, height: geom.panelFrame.height, alignment: .top)
        }
    }

    // MARK: - Notched MacBook Dynamic Island

    @ViewBuilder
    private func notchedIsland(geom: NotchGeometry, phase: TimeInterval, elapsed: TimeInterval) -> some View {
        let collapsedWidth = geom.notchWidth + 24
        let activeWidth = state.isExpanded ? geom.islandWidth : collapsedWidth
        let activeHeight = state.isExpanded ? geom.islandHeight : geom.notchHeight

        ZStack(alignment: .top) {
            // Expanding outer shockwave halo emitted on every impact
            if state.isExpanded && state.shockwaveProgress < 0.99 && !state.reduceMotion {
                let p = state.shockwaveProgress
                NotchOpenRimShape(topEarRadius: 12, bottomCornerRadius: 20)
                    .stroke(
                        primaryGlowColor.opacity(Double(1.0 - p) * 0.75),
                        lineWidth: max(0.8, 3.0 * (1.0 - p))
                    )
                    .frame(
                        width: activeWidth + p * 34,
                        height: activeHeight + p * 16
                    )
                    .blur(radius: p * 3.5)
            }

            // Main pitch-black island body fused seamlessly into the hardware camera bezel
            VStack(spacing: 0) {
                // Top row flanking the physical camera cutout
                HStack(spacing: 0) {
                    leftWing(elapsed: elapsed)
                        .frame(width: max(0, geom.wingWidth - 12), alignment: .trailing)
                        .padding(.trailing, 8)
                        .opacity(state.isExpanded ? 1 : 0)

                    // Hardware camera housing spacer (pure #000000, zero text ever obscured)
                    Color.clear
                        .frame(width: geom.notchWidth, height: geom.notchHeight)

                    rightWing(phase: phase, elapsed: elapsed)
                        .frame(width: max(0, geom.wingWidth - 12), alignment: .leading)
                        .padding(.leading, 8)
                        .opacity(state.isExpanded ? 1 : 0)
                }
                .frame(height: geom.notchHeight)

                // Expanded telemetry tray tucked directly underneath the camera notch
                if state.isExpanded {
                    bottomTelemetryTray(width: activeWidth - 48, elapsed: elapsed)
                        .frame(height: geom.trayHeight)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .frame(width: activeWidth, height: activeHeight, alignment: .top)
            .background(
                // Pure 100% opaque #000000 matches the MacBook camera notch hardware bezel seamlessly
                NotchIslandShape(topEarRadius: 12, bottomCornerRadius: 20)
                    .fill(Color.black)
                    .shadow(
                        color: primaryGlowColor.opacity(state.isExpanded ? 0.34 : 0.0),
                        radius: state.isExpanded ? 14 : 0,
                        x: 0,
                        y: 4
                    )
                    .shadow(
                        color: Color.black.opacity(state.isExpanded ? 0.55 : 0.0),
                        radius: 10,
                        x: 0,
                        y: 6
                    )
            )
            // Soft inner bottom radial ambient wash (kept strictly below the camera notch)
            .overlay(alignment: .bottom) {
                if state.isExpanded {
                    LinearGradient(
                        colors: [primaryGlowColor.opacity(0.16), Color.clear],
                        startPoint: .bottom,
                        endPoint: .top
                    )
                    .frame(height: geom.trayHeight + 6)
                    .clipShape(NotchIslandShape(topEarRadius: 12, bottomCornerRadius: 20))
                    .allowsHitTesting(false)
                }
            }
            // Animated rotating conic energy shimmer along the open perimeter (NO top bezel seam!)
            .overlay(
                NotchOpenRimShape(topEarRadius: 12, bottomCornerRadius: 20)
                    .stroke(
                        conicRimGradient(phase: phase),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )
                    .opacity(state.isExpanded ? 0.92 : 0.0)
            )
            .offset(y: state.recoilOffset)
        }
    }

    // MARK: - Non-Notched Display Dynamic Island Fallback

    @ViewBuilder
    private func floatingIsland(geom: NotchGeometry, phase: TimeInterval, elapsed: TimeInterval) -> some View {
        ZStack {
            if state.isExpanded && state.shockwaveProgress < 0.99 && !state.reduceMotion {
                let p = state.shockwaveProgress
                RoundedRectangle(cornerRadius: 24 + p * 6, style: .continuous)
                    .stroke(primaryGlowColor.opacity(Double(1.0 - p) * 0.75), lineWidth: max(0.8, 3.0 * (1.0 - p)))
                    .frame(width: geom.islandWidth + p * 32, height: geom.islandHeight + p * 16)
                    .blur(radius: p * 3.0)
            }

            VStack(spacing: 4) {
                HStack(spacing: 10) {
                    leftWing(elapsed: elapsed)
                    Spacer(minLength: 8)
                    rightWing(phase: phase, elapsed: elapsed)
                }
                .padding(.horizontal, 16)
                .frame(height: geom.notchHeight)

                bottomTelemetryTray(width: geom.islandWidth - 32, elapsed: elapsed)
                    .frame(height: geom.trayHeight - 4)
            }
            .frame(width: geom.islandWidth, height: geom.islandHeight)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.black)
                    .shadow(color: primaryGlowColor.opacity(state.isExpanded ? 0.36 : 0.0), radius: 14, x: 0, y: 4)
                    .shadow(color: Color.black.opacity(0.55), radius: 10, x: 0, y: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(conicRimGradient(phase: phase), lineWidth: 1.5)
                    .opacity(state.isExpanded ? 0.92 : 0.0)
            )
            .scaleEffect(x: state.isExpanded ? 1.0 : 0.42, y: state.isExpanded ? 1.0 : 0.65, anchor: .top)
            .opacity(state.isExpanded ? 1.0 : 0.0)
            .offset(y: state.recoilOffset)
        }
    }

    // MARK: - Wing & Tray Components

    @ViewBuilder
    private func leftWing(elapsed: TimeInterval) -> some View {
        let pulse = max(0, 1.0 - elapsed * 2.2)
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(primaryGlowColor.opacity(0.65 * pulse), lineWidth: 1.5)
                    .frame(width: 8 + (1.0 - pulse) * 10, height: 8 + (1.0 - pulse) * 10)
                Circle()
                    .fill(primaryGlowColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: primaryGlowColor.opacity(0.9), radius: 4)
            }
            .frame(width: 16, height: 16)

            Text(state.intensity.label.uppercased())
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(primaryGlowColor)
                .lineLimit(1)

            Text(String(format: "%.2fg", state.magnitude))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(paperWhite.opacity(0.76))
                .contentTransition(.numericText())
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func rightWing(phase: TimeInterval, elapsed: TimeInterval) -> some View {
        HStack(spacing: 7) {
            if let gesture = state.gestureLabel {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(iceCyan)
                Text(gesture)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(paperWhite)
                    .lineLimit(1)
            } else if state.combo.count >= 2 {
                Text("\(state.combo.count)x")
                    .font(.system(size: 13, weight: .black, design: .monospaced))
                    .foregroundStyle(crimsonBright)
                    .contentTransition(.numericText())
                    .shadow(color: crimsonBright.opacity(0.6), radius: 5)
                Text(state.combo.tier.rawValue)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(paperWhite)
                    .lineLimit(1)
            } else {
                seismicEqualizerBars(phase: phase, elapsed: elapsed, barCount: 5)
                Text("IMPACT")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(paperWhite.opacity(0.72))
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func seismicEqualizerBars(phase: TimeInterval, elapsed: TimeInterval, barCount: Int) -> some View {
        let decay = max(0.18, exp(-elapsed * 2.2))
        let intensityBoost = min(1.0, max(0.35, state.magnitude / 1.1))
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<barCount, id: \.self) { idx in
                let wave = abs(sin(phase * 11.0 + Double(idx) * 1.15))
                let centerBias = 1.0 - abs(Double(idx) - Double(barCount - 1) / 2.0) * 0.22
                let h = 4.0 + 13.0 * wave * decay * intensityBoost * centerBias
                Capsule()
                    .fill(idx % 2 == 0 ? primaryGlowColor : iceCyan)
                    .frame(width: 2.5, height: max(3.5, h))
            }
        }
        .frame(height: 18)
    }

    @ViewBuilder
    private func bottomTelemetryTray(width: CGFloat, elapsed: TimeInterval) -> some View {
        let segmentCount = 16
        let fillRatio = min(1.0, max(0.08, state.magnitude / 1.25))
        let litSegments = max(1, Int(round(fillRatio * Double(segmentCount))))

        VStack(spacing: 4) {
            if let challengeStatus = state.challengeStatus {
                Text(challengeStatus)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(iceCyan)
                    .lineLimit(1)
            }

            // 16-segment kinetic G-Force LED meter (Prussian -> Ice -> Forensic Crimson)
            HStack(spacing: 3) {
                ForEach(0..<segmentCount, id: \.self) { idx in
                    let isLit = idx < litSegments
                    let segColor = segmentColor(index: idx, total: segmentCount)
                    Capsule()
                        .fill(isLit ? segColor : paperWhite.opacity(0.12))
                        .frame(height: isLit ? 4.5 : 3.0)
                        .shadow(color: isLit ? segColor.opacity(0.70) : .clear, radius: 3)
                }
            }
            .frame(width: min(width, 224))
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: state.pulseToken)

            // Combo streak window countdown bar (shows remaining time to chain next slap)
            ZStack(alignment: .leading) {
                let barW = min(width, 146)
                Capsule()
                    .fill(paperWhite.opacity(0.10))
                    .frame(width: barW, height: 2)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [prussianGlow, primaryGlowColor],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(0, barW * state.comboCountdown), height: 2)
            }
            .opacity(state.combo.count >= 1 ? 0.92 : 0.0)
        }
        .padding(.bottom, 6)
    }

    private func segmentColor(index: Int, total: Int) -> Color {
        let ratio = Double(index) / Double(max(1, total - 1))
        if ratio < 0.45 {
            return prussianGlow
        } else if ratio < 0.72 {
            return iceCyan
        } else {
            return crimsonBright
        }
    }

    private func conicRimGradient(phase: TimeInterval) -> AngularGradient {
        let degrees = (phase * 145.0).truncatingRemainder(dividingBy: 360.0)
        let colors: [Color]
        if state.intensity >= .hard || state.combo.count >= 3 {
            colors = [
                crimsonDeep.opacity(0.25),
                crimsonBright,
                iceCyan,
                prussianGlow,
                crimsonBright,
                crimsonDeep.opacity(0.25)
            ]
        } else {
            colors = [
                prussianGlow.opacity(0.15),
                prussianGlow,
                iceCyan,
                paperWhite.opacity(0.85),
                prussianGlow,
                prussianGlow.opacity(0.15)
            ]
        }
        return AngularGradient(
            gradient: Gradient(colors: colors),
            center: .center,
            angle: .degrees(degrees)
        )
    }

    private var primaryGlowColor: Color {
        switch state.intensity {
        case .light: return prussianGlow
        case .medium: return iceCyan
        case .hard: return crimsonBright
        case .extreme: return Color(.sRGB, red: 1.0, green: 0.25, blue: 0.38, opacity: 1.0)
        }
    }
}
