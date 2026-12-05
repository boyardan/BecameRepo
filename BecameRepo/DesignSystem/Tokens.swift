import SwiftUI
import UIKit

enum Theme {
    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
        static let section: CGFloat = 32
        static let touchRow: CGFloat = 44
    }

    enum Radius {
        static let keycap: CGFloat = 6
        static let control: CGFloat = 10
        static let card: CGFloat = 14
        static let panel: CGFloat = 18
    }

    enum Colors {
        static let surfaceDeepest = Color.adaptive(dark: 0x0F0F10, light: 0xF1F1F3)
        static let background = Color.adaptive(dark: 0x141415, light: 0xFAFAFA)
        static let surfaceCard = Color.adaptive(dark: 0x19191B, light: 0xFFFFFF)
        static let surfaceRaised = Color.adaptive(dark: 0x232325, light: 0xF4F4F5)

        static let hairline = Color.adaptive(dark: 0xEDEDED, darkAlpha: 0.08, light: 0x171717, lightAlpha: 0.08)
        static let hairlineStrong = Color.adaptive(dark: 0xEDEDED, darkAlpha: 0.14, light: 0x171717, lightAlpha: 0.14)
        static let topHighlight = Color.adaptive(dark: 0xFFFFFF, darkAlpha: 0.10, light: 0xFFFFFF, lightAlpha: 0.60)

        static let textPrimary = Color.adaptive(dark: 0xEDEDED, light: 0x171717)
        static let textSecondary = Color.adaptive(dark: 0xA1A1A6, light: 0x525252)
        static let textMuted = Color.adaptive(dark: 0x85858B, light: 0x737373)

        static let accent = Color.adaptive(dark: 0x3B82F6, light: 0x1D4ED8)
        static let accentInk = Color.adaptive(dark: 0x60A5FA, light: 0x1D4ED8)
        static let accentSoft = Color.adaptive(dark: 0x3B82F6, darkAlpha: 0.15, light: 0x1D4ED8, lightAlpha: 0.10)

        static let primaryButtonFill = Color.adaptive(dark: 0xEDEDED, light: 0x171717)
        static let primaryButtonText = Color.adaptive(dark: 0x0F0F10, light: 0xFAFAFA)

        static let positive = Color.adaptive(dark: 0x4CC38A, light: 0x16A34A)
        static let positiveSoft = Color.adaptive(dark: 0x4CC38A, darkAlpha: 0.14, light: 0x16A34A, lightAlpha: 0.12)
        static let negative = Color.adaptive(dark: 0xE5484D, light: 0xDC2626)
        static let negativeSoft = Color.adaptive(dark: 0xE5484D, darkAlpha: 0.14, light: 0xDC2626, lightAlpha: 0.12)
    }

    enum Syntax {
        static let plain = Color.adaptive(dark: 0xEDEDED, light: 0x171717)
        static let keyword = Color.adaptive(dark: 0x93C5FD, light: 0x1D4ED8)
        static let typeName = Color.adaptive(dark: 0xC4B5FD, light: 0x6D28D9)
        static let string = Color.adaptive(dark: 0x6EE7B7, light: 0x047857)
        static let number = Color.adaptive(dark: 0xFCD34D, light: 0xB45309)
        static let comment = Color.adaptive(dark: 0x6E6E73, light: 0x8A8A8E)
    }

    enum Fonts {
        static let pageTitle = Font.title2.weight(.medium)
        static let sectionTitle = Font.subheadline.weight(.medium)
        static let body = Font.subheadline.weight(.regular)
        static let bodyMedium = Font.subheadline.weight(.medium)
        static let secondary = Font.footnote.weight(.regular)
        static let meta = Font.caption.weight(.regular)
        static let keycap = Font.caption.monospaced().weight(.medium)
        static let code = Font.footnote.monospaced()
        static let lineNumber = Font.caption2.monospacedDigit()
    }

    enum Motion {
        static let fast = Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.15)
        static let medium = Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.22)
        static let panel = Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.32)
    }
}

extension Color {
    static func adaptive(
        dark: UInt32,
        darkAlpha: CGFloat = 1.0,
        light: UInt32,
        lightAlpha: CGFloat = 1.0
    ) -> Color {
        Color(
            UIColor { traits in
                let hex = traits.userInterfaceStyle == .dark ? dark : light
                let alpha = traits.userInterfaceStyle == .dark ? darkAlpha : lightAlpha
                return UIColor(hex: hex, alpha: alpha)
            }
        )
    }
}

private extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }
}
