import SwiftUI

/// The single primary action on a screen.
public struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DSFont.sectionTitle)
            .foregroundStyle(DSColor.onAccent)
            .frame(maxWidth: .infinity, minHeight: DSLayout.minTapHeight)
            .background(DSColor.accent, in: RoundedRectangle(cornerRadius: DSRadius.small))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    public static var dsPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

/// Surface card with the standard radius and padding.
public struct CardModifier: ViewModifier {
    public func body(content: Content) -> some View {
        content
            .padding(DSSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card))
    }
}

extension View {
    public func dsCard() -> some View { modifier(CardModifier()) }
}

/// Status label that pairs color with an icon and text, never color alone.
public struct StatusPill: View {
    public enum Kind: Sendable {
        case neutral, accent, warning, danger

        var color: Color {
            switch self {
            case .neutral: DSColor.secondaryText
            case .accent: DSColor.accent
            case .warning: DSColor.warning
            case .danger: DSColor.danger
            }
        }
    }

    let text: String
    let systemImage: String
    let kind: Kind

    public init(_ text: String, systemImage: String, kind: Kind = .neutral) {
        self.text = text
        self.systemImage = systemImage
        self.kind = kind
    }

    public var body: some View {
        Label(text, systemImage: systemImage)
            .font(DSFont.caption.weight(.medium))
            .foregroundStyle(kind.color)
            .padding(.horizontal, DSSpacing.s)
            .padding(.vertical, DSSpacing.xs)
            .background(kind.color.opacity(0.12), in: Capsule())
    }
}

/// Empty state: icon, title, message and an optional action.
public struct EmptyStateView<Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String
    let actions: Actions

    public init(
        systemImage: String,
        title: String,
        message: String,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: DSSpacing.m) {
            Image(systemName: systemImage)
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(DSColor.secondaryText)
                .accessibilityHidden(true)
            Text(title)
                .font(DSFont.sectionTitle)
                .foregroundStyle(DSColor.primaryText)
            Text(message)
                .font(DSFont.body)
                .foregroundStyle(DSColor.secondaryText)
                .multilineTextAlignment(.center)
            actions
        }
        .padding(DSSpacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
