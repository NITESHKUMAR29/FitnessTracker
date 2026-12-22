import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }

    /// Resolves a token for the current appearance. watchOS is always dark.
    public init(_ token: ColorToken) {
        #if os(watchOS)
        self.init(hex: token.dark)
        #elseif canImport(UIKit)
        let light = UIColor(Color(hex: token.light))
        let dark = UIColor(Color(hex: token.dark))
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
        #elseif canImport(AppKit)
        let light = NSColor(Color(hex: token.light))
        let dark = NSColor(Color(hex: token.dark))
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
        #else
        self.init(hex: token.light)
        #endif
    }
}

public enum DSColor {
    public static let background = Color(.background)
    public static let surface = Color(.surface)
    public static let primaryText = Color(.primaryText)
    public static let secondaryText = Color(.secondaryText)
    public static let accent = Color(.accent)
    public static let accentSubtle = Color(.accentSubtle)
    public static let onAccent = Color(.onAccent)
    public static let warning = Color(.warning)
    public static let danger = Color(.danger)
    public static let divider = Color(.divider)
}
