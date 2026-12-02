import SwiftUI
#if canImport(CoreText)
import CoreText
#else
import CFontConfig
#endif

/// Tunki Blocks, the game's chunky all-caps pixel font (Resources/Fonts/TunkiBlocks.ttf, built by
/// Tools/make_font.py), and the colors it is drawn in, taken from the logo.
enum GameFont {
    static let cream = Color(red: 1.0, green: 0.97, blue: 0.88)
    static let orange = Color(red: 0.94, green: 0.44, blue: 0.0)
    static let lime = Color(red: 0.63, green: 0.88, blue: 0.19)
    static let gold = Color(red: 1.0, green: 0.80, blue: 0.10)
    static let outline = Color(red: 0.125, green: 0.19, blue: 0.19)

    private static let registered: Bool = {
        guard let url = Bundle.game.url(forResource: "TunkiBlocks", withExtension: "ttf") else { return false }
        #if canImport(CoreText)
        // Already registered (e.g. a second scene) is fine too.
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return true
        #else
        // Fontconfig finds fonts for Cacao's text, so the game's font is added to its fonts for this process.
        return FcConfigAppFontAddFile(nil, url.path) == FcTrue
        #endif
    }()

    /// The font at `size` points, or a heavy rounded system font if the file is missing.
    static func font(size: CGFloat) -> Font {
        registered ? .custom("TunkiBlocks-Regular", fixedSize: size) : .system(size: size, weight: .black, design: .rounded)
    }
}

extension View {
    /// Draws text in Tunki Blocks with the logo's dark outline and a drop shadow beneath.
    func blockText(size: CGFloat, color: Color = GameFont.cream) -> some View {
        let edge = max(1, (size / 18).rounded())
        return self
            .font(GameFont.font(size: size))
            .foregroundColor(color)
            .shadow(color: GameFont.outline, radius: 0, x: edge, y: 0)
            .shadow(color: GameFont.outline, radius: 0, x: -edge, y: 0)
            .shadow(color: GameFont.outline, radius: 0, x: 0, y: edge)
            .shadow(color: GameFont.outline, radius: 0, x: 0, y: -edge)
            .shadow(color: .black.opacity(0.45), radius: 0, x: 0, y: edge * 2)
    }
}
