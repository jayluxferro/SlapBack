import AppKit
import SwiftUI

/// Computed display geometry for anchoring SlapHUD seamlessly around the MacBook notch
/// (or as a centered top Dynamic Island capsule on non-notched displays).
struct NotchGeometry: Equatable, Sendable {
    let hasNotch: Bool
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let wingWidth: CGFloat
    let trayHeight: CGFloat
    let panelFrame: NSRect

    var expandedWidth: CGFloat { panelFrame.width }
    var totalHeight: CGFloat { panelFrame.height }

    static func compute(
        screenFrame: NSRect,
        visibleFrame: NSRect,
        safeTopInset: CGFloat,
        auxLeft: NSRect?,
        auxRight: NSRect?
    ) -> NotchGeometry {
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
            let wingWidth: CGFloat = 122
            let trayHeight: CGFloat = 12
            let totalWidth = notchWidth + wingWidth * 2
            let totalHeight = notchHeight + trayHeight

            // Flush with the very top edge of the physical display so it fuses with the hardware notch.
            let x = round(centerX - totalWidth / 2.0)
            let y = round(screenFrame.maxY - totalHeight)

            return NotchGeometry(
                hasNotch: true,
                notchWidth: notchWidth,
                notchHeight: notchHeight,
                wingWidth: wingWidth,
                trayHeight: trayHeight,
                panelFrame: NSRect(x: x, y: y, width: totalWidth, height: totalHeight)
            )
        } else {
            // Non-notched display: sleek Dynamic Island capsule centered at the top of the visible frame.
            let width: CGFloat = 286
            let height: CGFloat = 48
            let x = round(screenFrame.midX - width / 2.0)
            let y = round(visibleFrame.maxY - height - 8)

            return NotchGeometry(
                hasNotch: false,
                notchWidth: 0,
                notchHeight: 36,
                wingWidth: width / 2.0,
                trayHeight: 12,
                panelFrame: NSRect(x: x, y: y, width: width, height: height)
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

/// Non-activating Dynamic Island / Notch-centered HUD showing slap intensity, g-force, combos, and gestures.
@MainActor
final class SlapHUD {
    var enabled: Bool = true

    private var panel: NSPanel?
    private let state = HUDState()
    private var dismissWorkItem: DispatchWorkItem?
    private var hidePanelWorkItem: DispatchWorkItem?

    func show(intensity: SlapIntensity, magnitude: Double, combo: ComboState) {
        guard enabled else { return }

        state.intensity = intensity
        state.magnitude = magnitude
        state.combo = combo
        state.gestureLabel = nil
        state.pulseToken &+= 1
        present()
    }

    func showGesture(_ gesture: GestureType) {
        guard enabled else { return }

        state.gestureLabel = gesture.rawValue
        state.pulseToken &+= 1
        present()
    }

    func hide() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        hidePanelWorkItem?.cancel()
        hidePanelWorkItem = nil
        state.isExpanded = false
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

    private func present() {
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
            // Sit cleanly above the menu bar so the island wraps around the physical notch.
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

        hudPanel.alphaValue = 1
        hudPanel.orderFrontRegardless()

        if reduceMotion {
            state.isExpanded = true
        } else if !state.isExpanded {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                withAnimation(.spring(response: 0.30, dampingFraction: 0.72)) {
                    self.state.isExpanded = true
                }
            }
        }

        let retractWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.state.reduceMotion {
                self.state.isExpanded = false
                self.panel?.orderOut(nil)
                return
            }

            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                self.state.isExpanded = false
            }

            let orderOutWork = DispatchWorkItem { [weak self] in
                guard let self, !self.state.isExpanded else { return }
                self.panel?.orderOut(nil)
            }
            self.hidePanelWorkItem = orderOutWork
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: orderOutWork)
        }
        dismissWorkItem = retractWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.65, execute: retractWork)
    }
}

@MainActor
private final class HUDState: ObservableObject {
    @Published var intensity: SlapIntensity = .light
    @Published var magnitude: Double = 0
    @Published var combo: ComboState = .none
    @Published var gestureLabel: String?
    @Published var isExpanded: Bool = false
    @Published var reduceMotion: Bool = false
    @Published var pulseToken: UInt64 = 0
    @Published var geometry: NotchGeometry = NotchGeometry(
        hasNotch: false,
        notchWidth: 0,
        notchHeight: 36,
        wingWidth: 143,
        trayHeight: 12,
        panelFrame: NSRect(x: 0, y: 0, width: 286, height: 48)
    )
}

/// Dynamic Island silhouette fused flush to the top bezel with smooth concave top ears.
private struct NotchIslandShape: Shape {
    var topEarRadius: CGFloat = 10
    var bottomCornerRadius: CGFloat = 16

    func path(in rect: CGRect) -> Path {
        let ear = min(topEarRadius, rect.height * 0.35)
        let br = min(bottomCornerRadius, rect.height * 0.5, (rect.width - ear * 2) * 0.5)

        var path = Path()
        // Start at top-left outer ear edge (flush with screen top)
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Concave curve inward on top-left into the vertical side
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + ear, y: rect.minY + ear),
            control: CGPoint(x: rect.minX + ear, y: rect.minY)
        )
        // Down left side to bottom-left rounded corner
        path.addLine(to: CGPoint(x: rect.minX + ear, y: rect.maxY - br))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + ear + br, y: rect.maxY),
            control: CGPoint(x: rect.minX + ear, y: rect.maxY)
        )
        // Bottom edge across to bottom-right rounded corner
        path.addLine(to: CGPoint(x: rect.maxX - ear - br, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - ear, y: rect.maxY - br),
            control: CGPoint(x: rect.maxX - ear, y: rect.maxY)
        )
        // Up right side to top-right concave ear
        path.addLine(to: CGPoint(x: rect.maxX - ear, y: rect.minY + ear))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - ear, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

private struct DynamicIslandHUDView: View {
    @ObservedObject var state: HUDState

    private let islandBlack = Color(nsColor: NSColor(srgbRed: 0.03, green: 0.04, blue: 0.06, alpha: 0.98))
    private let prussianGlow = Color(nsColor: SperixBrand.prussianDark)
    private let crimsonGlow = Color(nsColor: NSColor(srgbRed: 0xE2 / 255.0, green: 0x52 / 255.0, blue: 0x67 / 255.0, alpha: 1.0))
    private let lightText = Color(nsColor: SperixBrand.mineralPaper)

    var body: some View {
        let geom = state.geometry
        ZStack(alignment: .top) {
            if geom.hasNotch {
                notchedIsland(geom: geom)
            } else {
                floatingIsland(geom: geom)
            }
        }
        .frame(width: geom.expandedWidth, height: geom.totalHeight, alignment: .top)
    }

    @ViewBuilder
    private func notchedIsland(geom: NotchGeometry) -> some View {
        let collapsedWidth = geom.notchWidth + 16
        let activeWidth = state.isExpanded ? geom.expandedWidth : collapsedWidth
        let activeHeight = state.isExpanded ? geom.totalHeight : geom.notchHeight

        VStack(spacing: 0) {
            // Top wing row aligned horizontally with the physical camera notch
            HStack(spacing: 0) {
                // Left Wing: Intensity + g-force
                HStack(spacing: 6) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 7, height: 7)
                    Text(state.intensity.label.uppercased())
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(accentColor)
                    Text(String(format: "%.2fg", state.magnitude))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(lightText.opacity(0.72))
                }
                .frame(width: max(0, geom.wingWidth - 10), alignment: .trailing)
                .padding(.trailing, 8)
                .opacity(state.isExpanded ? 1 : 0)

                // Hardware camera cutout spacer (pure black, zero text obstructed)
                Color.clear
                    .frame(width: geom.notchWidth, height: geom.notchHeight)

                // Right Wing: Combo / Gesture / Hit badge
                HStack(spacing: 5) {
                    if let gesture = state.gestureLabel {
                        Image(systemName: "hand.tap.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(prussianGlow)
                        Text(gesture)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(lightText)
                            .lineLimit(1)
                    } else if state.combo.count >= 2 {
                        Text("\(state.combo.count)x")
                            .font(.system(size: 12, weight: .heavy, design: .monospaced))
                            .foregroundStyle(crimsonGlow)
                        Text(state.combo.tier.rawValue)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(lightText)
                            .lineLimit(1)
                    } else {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(prussianGlow)
                        Text("SLAPBACK")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(lightText.opacity(0.85))
                    }
                }
                .frame(width: max(0, geom.wingWidth - 10), alignment: .leading)
                .padding(.leading, 8)
                .opacity(state.isExpanded ? 1 : 0)
            }
            .frame(height: geom.notchHeight)

            // Subtle bottom impact intensity bar directly below the notch
            if state.isExpanded {
                impactMeterBar(maxWidth: min(160, geom.notchWidth * 0.8))
                    .frame(height: geom.trayHeight)
                    .transition(.opacity)
            }
        }
        .frame(width: activeWidth, height: activeHeight, alignment: .top)
        .background(
            NotchIslandShape(topEarRadius: 10, bottomCornerRadius: 16)
                .fill(islandBlack)
        )
        .overlay(
            NotchIslandShape(topEarRadius: 10, bottomCornerRadius: 16)
                .stroke(accentColor.opacity(state.isExpanded ? 0.55 : 0.0), lineWidth: 1)
        )
        .clipped()
    }

    @ViewBuilder
    private func floatingIsland(geom: NotchGeometry) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Circle()
                    .fill(accentColor)
                    .frame(width: 8, height: 8)
                Text(state.intensity.label.uppercased())
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(accentColor)
                Text(String(format: "%.2fg", state.magnitude))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(lightText.opacity(0.75))

                Spacer()

                if let gesture = state.gestureLabel {
                    Text(gesture)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(prussianGlow)
                } else if state.combo.count >= 2 {
                    Text("\(state.combo.count)x \(state.combo.tier.rawValue)")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(crimsonGlow)
                }
            }
            .padding(.horizontal, 14)

            impactMeterBar(maxWidth: geom.expandedWidth - 36)
        }
        .frame(width: geom.expandedWidth, height: geom.totalHeight)
        .background(islandBlack, in: Capsule())
        .overlay(Capsule().strokeBorder(accentColor.opacity(0.55), lineWidth: 1))
        .scaleEffect(x: state.isExpanded ? 1.0 : 0.45, y: state.isExpanded ? 1.0 : 0.7, anchor: .top)
        .opacity(state.isExpanded ? 1.0 : 0.0)
    }

    private func impactMeterBar(maxWidth: CGFloat) -> some View {
        let ratio = min(1.0, max(0.12, state.magnitude / 1.2))
        return ZStack(alignment: .leading) {
            Capsule()
                .fill(lightText.opacity(0.14))
                .frame(width: maxWidth, height: 3)
            Capsule()
                .fill(accentColor)
                .frame(width: maxWidth * ratio, height: 3)
                .animation(.easeOut(duration: 0.16), value: state.pulseToken)
        }
    }

    private var accentColor: Color {
        switch state.intensity {
        case .light: return prussianGlow
        case .medium: return Color(nsColor: NSColor(srgbRed: 0x4E / 255.0, green: 0x98 / 255.0, blue: 0xD4 / 255.0, alpha: 1.0))
        case .hard: return crimsonGlow
        case .extreme: return SperixBrand.crimsonFill
        }
    }
}
