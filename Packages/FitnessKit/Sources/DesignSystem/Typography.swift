import SwiftUI

/// Type scale built on text styles so Dynamic Type works everywhere.
public enum DSFont {
    /// Rep count, timer, active set number.
    public static let displayValue = Font.system(.largeTitle, design: .rounded, weight: .semibold)
    public static let screenTitle = Font.system(.title, weight: .semibold)
    public static let sectionTitle = Font.system(.headline, weight: .semibold)
    public static let body = Font.system(.body)
    /// Secondary metadata only, never critical controls.
    public static let caption = Font.system(.caption)
    /// Glanceable Watch status and action labels.
    public static let watchPrimary = Font.system(.title3, design: .rounded, weight: .semibold)
}

/// 8-point grid, with a 4-point half step.
public enum DSSpacing {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 16
    public static let l: CGFloat = 24
    public static let xl: CGFloat = 32
}

public enum DSRadius {
    public static let small: CGFloat = 12
    public static let card: CGFloat = 14
    public static let large: CGFloat = 16
}

public enum DSLayout {
    /// Minimum height for primary tap targets.
    #if os(watchOS)
    public static let minTapHeight: CGFloat = 44
    #else
    public static let minTapHeight: CGFloat = 50
    #endif
}
