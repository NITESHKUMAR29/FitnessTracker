import Foundation

/// Design color tokens as raw 0xRRGGBB values (light, dark).
public enum ColorToken: String, CaseIterable, Sendable {
    case background
    case surface
    case primaryText
    case secondaryText
    case accent
    case accentSubtle
    /// Text / icon color placed on an `accent` fill.
    case onAccent
    case warning
    case danger
    case divider

    public var light: UInt32 {
        switch self {
        case .background: 0xF7F8FA
        case .surface: 0xFFFFFF
        case .primaryText: 0x151A21
        case .secondaryText: 0x66717E
        case .accent: 0x247A70
        case .accentSubtle: 0xE5F3F0
        case .onAccent: 0xFFFFFF
        case .warning: 0xA65F0A
        case .danger: 0xB43B42
        case .divider: 0xE4E8ED
        }
    }

    public var dark: UInt32 {
        switch self {
        case .background: 0x0E1116
        case .surface: 0x171C23
        case .primaryText: 0xF4F6F8
        case .secondaryText: 0xA5AFBA
        case .accent: 0x54B8A8
        case .accentSubtle: 0x173B37
        case .onAccent: 0x0E1116
        case .warning: 0xE2A34A
        case .danger: 0xF0787E
        case .divider: 0x2B323C
        }
    }
}

/// WCAG 2.x relative luminance and contrast ratio.
public enum Contrast {
    public static func relativeLuminance(_ hex: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let c = Double(value) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = channel((hex >> 16) & 0xFF)
        let g = channel((hex >> 8) & 0xFF)
        let b = channel(hex & 0xFF)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    public static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let la = relativeLuminance(a)
        let lb = relativeLuminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
