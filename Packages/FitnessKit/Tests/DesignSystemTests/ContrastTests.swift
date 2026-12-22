import Testing
@testable import DesignSystem

@Suite("Color token contrast (WCAG AA, 4.5:1 for text)")
struct ContrastTests {
    static let textTokens: [ColorToken] = [.primaryText, .secondaryText, .accent, .warning, .danger]
    static let backgrounds: [ColorToken] = [.background, .surface]

    @Test(arguments: textTokens, backgrounds)
    func lightTextOnBackground(text: ColorToken, background: ColorToken) {
        let ratio = Contrast.ratio(text.light, background.light)
        #expect(ratio >= 4.5, "light \(text) on \(background): \(ratio)")
    }

    @Test(arguments: textTokens, backgrounds)
    func darkTextOnBackground(text: ColorToken, background: ColorToken) {
        let ratio = Contrast.ratio(text.dark, background.dark)
        #expect(ratio >= 4.5, "dark \(text) on \(background): \(ratio)")
    }

    @Test func onAccentReadable() {
        #expect(Contrast.ratio(ColorToken.onAccent.light, ColorToken.accent.light) >= 4.5)
        #expect(Contrast.ratio(ColorToken.onAccent.dark, ColorToken.accent.dark) >= 4.5)
    }

    @Test func knownRatios() {
        #expect(abs(Contrast.ratio(0x000000, 0xFFFFFF) - 21) < 0.001)
        #expect(Contrast.ratio(0x777777, 0x777777) == 1)
    }
}
