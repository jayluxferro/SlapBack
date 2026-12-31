import AppKit
import SwiftUI

/// Floating non-activating HUD pill showing slap intensity, g-force, active combo, and gestures.
@MainActor
final class SlapHUD {
    var enabled: Bool = true

    private var panel: NSPanel?
    private let state = HUDState()
    private var dismissWorkItem: DispatchWorkItem?

    func show(intensity: SlapIntensity, magnitude: Double, combo: ComboState) {
        guard enabled else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }

        state.intensity = intensity
        state.magnitude = magnitude
        state.combo = combo
        state.gestureLabel = nil
        present()
    }

    func showGesture(_ gesture: GestureType) {
        guard enabled else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }

        state.gestureLabel = gesture.rawValue
        present()
    }

    func hide() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    private func present() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }

        let width: CGFloat = 250
        let height: CGFloat = 58
        let x = screen.visibleFrame.midX - width / 2
        let y = screen.visibleFrame.maxY - height - 20
        let rect = NSRect(x: x, y: y, width: width, height: height)

        let hudPanel: NSPanel
        if let existing = panel {
            hudPanel = existing
            hudPanel.setFrame(rect, display: true)
        } else {
            let p = NSPanel(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .statusBar
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.contentView = NSHostingView(rootView: SlapHUDView(state: state))
            panel = p
            hudPanel = p
        }

        hudPanel.alphaValue = 1
        hudPanel.orderFrontRegardless()

        dismissWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let activePanel = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                activePanel.animator().alphaValue = 0
            }, completionHandler: {
                Task { @MainActor in
                    guard activePanel.alphaValue <= 0.01 else { return }
                    activePanel.orderOut(nil)
                }
            })
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }
}

@MainActor
private final class HUDState: ObservableObject {
    @Published var intensity: SlapIntensity = .light
    @Published var magnitude: Double = 0
    @Published var combo: ComboState = .none
    @Published var gestureLabel: String?
}

private struct SlapHUDView: View {
    @ObservedObject var state: HUDState

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(accentColor)
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(state.intensity.label.uppercased())
                        .font(.caption.bold())
                        .foregroundStyle(accentColor)
                    Text(String(format: "%.2fg", state.magnitude))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if let gesture = state.gestureLabel {
                    Text(gesture)
                        .font(.caption2.bold())
                        .foregroundStyle(SperixBrand.accent)
                } else if state.combo.tier != .none {
                    Text("\(state.combo.count)x \(state.combo.tier.rawValue)")
                        .font(.caption.bold())
                        .foregroundStyle(SperixBrand.crimsonText)
                }
            }

            Spacer()

            if state.combo.count >= 2 {
                Text("\(state.combo.count)x")
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(SperixBrand.crimsonText)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 244, height: 52)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(accentColor.opacity(0.65), lineWidth: 1.5))
    }

    private var accentColor: Color {
        switch state.intensity {
        case .light: return SperixBrand.accent
        case .medium: return Color(nsColor: NSColor(srgbRed: 0x35 / 255.0, green: 0x6F / 255.0, blue: 0x9E / 255.0, alpha: 1.0))
        case .hard: return SperixBrand.crimsonText
        case .extreme: return SperixBrand.crimsonFill
        }
    }
}
