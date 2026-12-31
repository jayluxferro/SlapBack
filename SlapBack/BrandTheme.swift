import AppKit
import SwiftUI

/// SPERIXLABS LTD Brand Identity v2.0.0 palette tokens and high-contrast button styles.
enum SperixBrand {
    // Raw brand palette tokens
    static let prussianLight = NSColor(srgbRed: 0x16 / 255.0, green: 0x3D / 255.0, blue: 0x5E / 255.0, alpha: 1.0) // #163D5E
    static let prussianHover = NSColor(srgbRed: 0x1E / 255.0, green: 0x50 / 255.0, blue: 0x7A / 255.0, alpha: 1.0) // #1E507A
    static let prussianDark  = NSColor(srgbRed: 0x7E / 255.0, green: 0xB6 / 255.0, blue: 0xE6 / 255.0, alpha: 1.0) // #7EB6E6
    static let prussianDarkHover = NSColor(srgbRed: 0x95 / 255.0, green: 0xC6 / 255.0, blue: 0xEE / 255.0, alpha: 1.0)

    static let obsidianInk   = NSColor(srgbRed: 0x0F / 255.0, green: 0x14 / 255.0, blue: 0x1A / 255.0, alpha: 1.0) // #0F141A
    static let slatePlate    = NSColor(srgbRed: 0x1B / 255.0, green: 0x23 / 255.0, blue: 0x2D / 255.0, alpha: 1.0) // #1B232D
    static let mineralCanvas = NSColor(srgbRed: 0xF4 / 255.0, green: 0xF6 / 255.0, blue: 0xF8 / 255.0, alpha: 1.0) // #F4F6F8
    static let mineralPaper  = NSColor(srgbRed: 0xFA / 255.0, green: 0xFB / 255.0, blue: 0xFD / 255.0, alpha: 1.0) // #FAFBFD
    static let mineralRule   = NSColor(srgbRed: 0xE8 / 255.0, green: 0xED / 255.0, blue: 0xF2 / 255.0, alpha: 1.0) // #E8EDF2

    static let crimson       = NSColor(srgbRed: 0x9B / 255.0, green: 0x1C / 255.0, blue: 0x2E / 255.0, alpha: 1.0) // #9B1C2E
    static let crimsonHover  = NSColor(srgbRed: 0xB3 / 255.0, green: 0x24 / 255.0, blue: 0x39 / 255.0, alpha: 1.0)
    static let crimsonTint   = NSColor(srgbRed: 0xF7 / 255.0, green: 0xE6 / 255.0, blue: 0xE9 / 255.0, alpha: 1.0) // #F7E6E9

    // Adaptive SwiftUI colors
    static let accent = Color(nsColor: adaptive(light: prussianLight, dark: prussianDark))
    static let primaryFill = Color(nsColor: adaptive(light: prussianLight, dark: prussianDark))
    static let primaryFillHover = Color(nsColor: adaptive(light: prussianHover, dark: prussianDarkHover))
    static let primaryForeground = Color(nsColor: adaptive(light: mineralPaper, dark: obsidianInk))

    static let secondaryFill = Color(nsColor: adaptive(light: mineralRule, dark: slatePlate))
    static let secondaryForeground = Color(nsColor: adaptive(light: obsidianInk, dark: mineralPaper))
    static let secondaryBorder = Color(nsColor: adaptive(
        light: prussianLight.withAlphaComponent(0.28),
        dark: prussianDark.withAlphaComponent(0.35)
    ))

    static let crimsonFill = Color(nsColor: crimson)
    static let crimsonFillHover = Color(nsColor: crimsonHover)
    static let crimsonForeground = Color(nsColor: mineralPaper)
    static let crimsonSoftBackground = Color(nsColor: adaptive(
        light: crimsonTint,
        dark: crimson.withAlphaComponent(0.26)
    ))
    static let crimsonText = Color(nsColor: adaptive(
        light: crimson,
        dark: NSColor(srgbRed: 0xF2 / 255.0, green: 0x8B / 255.0, blue: 0x99 / 255.0, alpha: 1.0)
    ))

    static let prussianSoftBackground = Color(nsColor: adaptive(
        light: prussianLight.withAlphaComponent(0.12),
        dark: prussianDark.withAlphaComponent(0.18)
    ))

    private static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }
}

enum SperixButtonRole {
    /// Archival Prussian (#163D5E light / #7EB6E6 dark) with high-contrast label.
    case primary
    /// Forensic Crimson (#9B1C2E) with crisp white label (used for Pause / Stop).
    case crimson
    /// Mineral / Slate surface with Prussian rim.
    case secondary
}

/// High-contrast button style anchored to SPERIXLABS v2.0.0 tokens (unaffected by macOS yellow accent).
struct SperixButtonStyle: ButtonStyle {
    var role: SperixButtonRole = .primary
    var compact: Bool = false

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.vertical, compact ? 5 : 7)
            .background(
                RoundedRectangle(cornerRadius: compact ? 6 : 8, style: .continuous)
                    .fill(backgroundColor(isPressed: configuration.isPressed))
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 6 : 8, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: role == .secondary ? 1 : 0.5)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.88 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { hovering in
                isHovered = hovering
            }
    }

    private var foregroundColor: Color {
        switch role {
        case .primary: return SperixBrand.primaryForeground
        case .crimson: return SperixBrand.crimsonForeground
        case .secondary: return SperixBrand.secondaryForeground
        }
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        switch role {
        case .primary:
            return (isHovered && !isPressed) ? SperixBrand.primaryFillHover : SperixBrand.primaryFill
        case .crimson:
            return (isHovered && !isPressed) ? SperixBrand.crimsonFillHover : SperixBrand.crimsonFill
        case .secondary:
            return SperixBrand.secondaryFill
        }
    }

    private var borderColor: Color {
        switch role {
        case .primary: return SperixBrand.primaryFill.opacity(0.4)
        case .crimson: return SperixBrand.crimsonFill.opacity(0.5)
        case .secondary: return SperixBrand.secondaryBorder
        }
    }
}
