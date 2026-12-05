import SwiftUI

struct KeycapBadge: View {
    enum Tone {
        case neutral
        case accent
        case positive
        case negative
    }

    let text: String
    var systemImage: String? = nil
    var tone: Tone = .neutral

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2)
                    .foregroundStyle(iconColor)
            }
            Text(text)
                .font(Theme.Fonts.keycap)
                .foregroundStyle(textColor)
                .lineLimit(1)
        }
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, Theme.Space.xs)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: Theme.Radius.keycap, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.keycap, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private var backgroundColor: Color {
        switch tone {
        case .neutral: return Theme.Colors.surfaceRaised
        case .accent: return Theme.Colors.accentSoft
        case .positive: return Theme.Colors.positiveSoft
        case .negative: return Theme.Colors.negativeSoft
        }
    }

    private var borderColor: Color {
        switch tone {
        case .neutral: return Theme.Colors.hairlineStrong
        case .accent: return Theme.Colors.accent.opacity(0.35)
        case .positive: return Theme.Colors.positive.opacity(0.30)
        case .negative: return Theme.Colors.negative.opacity(0.30)
        }
    }

    private var textColor: Color {
        switch tone {
        case .neutral: return Theme.Colors.textSecondary
        case .accent: return Theme.Colors.accentInk
        case .positive: return Theme.Colors.positive
        case .negative: return Theme.Colors.negative
        }
    }

    private var iconColor: Color {
        switch tone {
        case .neutral: return Theme.Colors.textMuted
        case .accent: return Theme.Colors.accentInk
        case .positive: return Theme.Colors.positive
        case .negative: return Theme.Colors.negative
        }
    }
}

struct SurfaceCard<Content: View>: View {
    var padding: CGFloat = Theme.Space.lg
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Colors.surfaceCard, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .strokeBorder(Theme.Colors.hairline, lineWidth: 1)
            )
    }
}

struct QuietPrimaryButtonStyle: ButtonStyle {
    var isAccent: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.bodyMedium)
            .foregroundStyle(isAccent ? Color.white : Theme.Colors.primaryButtonText)
            .frame(maxWidth: .infinity)
            .frame(minHeight: Theme.Space.touchRow)
            .padding(.horizontal, Theme.Space.lg)
            .background(
                (isAccent ? Theme.Colors.accent : Theme.Colors.primaryButtonFill)
                    .opacity(configuration.isPressed ? 0.88 : 1.0),
                in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(Theme.Motion.fast, value: configuration.isPressed)
    }
}

struct QuietSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.bodyMedium)
            .foregroundStyle(Theme.Colors.textPrimary)
            .frame(minHeight: Theme.Space.touchRow)
            .padding(.horizontal, Theme.Space.lg)
            .background(
                Theme.Colors.surfaceRaised.opacity(configuration.isPressed ? 0.80 : 1.0),
                in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .strokeBorder(Theme.Colors.hairlineStrong, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(Theme.Motion.fast, value: configuration.isPressed)
    }
}

struct StatusDot: View {
    let color: Color
    var size: CGFloat = 7

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(Theme.Fonts.sectionTitle)
                .foregroundStyle(Theme.Colors.textSecondary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(Theme.Fonts.meta.monospacedDigit())
                    .foregroundStyle(Theme.Colors.textMuted)
            }
        }
        .padding(.top, Theme.Space.md)
        .padding(.bottom, Theme.Space.xs)
    }
}

struct StateFeedbackView: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: Theme.Space.md) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(Theme.Colors.textMuted)

            VStack(spacing: Theme.Space.xs) {
                Text(title)
                    .font(Theme.Fonts.bodyMedium)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(Theme.Fonts.secondary)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .multilineTextAlignment(.center)
            }

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(QuietSecondaryButtonStyle())
                    .padding(.top, Theme.Space.xs)
            }
        }
        .padding(Theme.Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Colors.background)
    }
}
