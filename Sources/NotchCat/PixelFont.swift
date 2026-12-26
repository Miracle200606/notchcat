import AppKit
import CoreText

/// Registers and serves the bundled open-source Fusion Pixel 12px Proportional (zh_hans) font.
/// Always use integer multiples of 12 pt (e.g. 12 pt) so glyphs align strictly to the pixel grid.
enum PixelFont {
    private static let postScriptName = "Fusion-Pixel-12px-Prop-zh-Hans-Regular"
    private static let fileName = "fusion-pixel-12px-proportional-zh_hans"
    private static var registered = false

    static func registerIfNeeded() {
        guard !registered else { return }
        registered = true
        if let url = Bundle.main.url(forResource: fileName, withExtension: "ttf", subdirectory: "fonts") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static func ofSize(_ size: CGFloat = 12.0) -> NSFont {
        registerIfNeeded()
        if let font = NSFont(name: postScriptName, size: size) {
            return font
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
}
