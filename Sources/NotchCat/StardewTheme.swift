import AppKit
import QuartzCore

/// Cohesive Stardew-Valley-inspired warm wood & parchment pixel-art theme.
/// All shapes, borders, rivets, and icons draw on integer pixel steps with zero anti-aliasing,
/// while the outer NotchCat hardware-notch silhouette stays pure `#000000`.
enum StardewTheme {
    // Core wood & parchment palette
    static let ink          = NSColor(calibratedRed: 0.23, green: 0.12, blue: 0.05, alpha: 1.0) // #3B1F0E
    static let woodDark     = NSColor(calibratedRed: 0.43, green: 0.23, blue: 0.10, alpha: 1.0) // #6E3A19
    static let woodMid      = NSColor(calibratedRed: 0.66, green: 0.37, blue: 0.17, alpha: 1.0) // #A85F2C
    static let woodLight    = NSColor(calibratedRed: 0.84, green: 0.56, blue: 0.29, alpha: 1.0) // #D68E49
    static let woodShadow   = NSColor(calibratedRed: 0.32, green: 0.16, blue: 0.07, alpha: 1.0) // #522911

    static let parchment    = NSColor(calibratedRed: 0.96, green: 0.89, blue: 0.72, alpha: 1.0) // #F6E2B8
    static let parchmentHi  = NSColor(calibratedRed: 1.00, green: 0.95, blue: 0.81, alpha: 1.0) // #FFF1CF
    static let parchmentLo  = NSColor(calibratedRed: 0.89, green: 0.78, blue: 0.56, alpha: 1.0) // #E3C790
    static let parchmentHov = NSColor(calibratedRed: 0.93, green: 0.81, blue: 0.58, alpha: 1.0) // #ECD094
    static let parchmentDim = NSColor(calibratedRed: 0.84, green: 0.73, blue: 0.53, alpha: 1.0)

    static let roseBg       = NSColor(calibratedRed: 0.95, green: 0.82, blue: 0.78, alpha: 1.0) // #F2D2C8
    static let roseBorder   = NSColor(calibratedRed: 0.79, green: 0.41, blue: 0.35, alpha: 1.0) // #C96858
    static let roseInk      = NSColor(calibratedRed: 0.43, green: 0.12, blue: 0.10, alpha: 1.0) // #6E1F1A

    static let goldFill     = NSColor(calibratedRed: 0.94, green: 0.66, blue: 0.25, alpha: 1.0) // #EFA941
    static let goldHi       = NSColor(calibratedRed: 1.00, green: 0.84, blue: 0.50, alpha: 1.0) // #FFD580
    static let goldLo       = NSColor(calibratedRed: 0.70, green: 0.42, blue: 0.10, alpha: 1.0) // #B36A19
    static let goldPress    = NSColor(calibratedRed: 0.84, green: 0.55, blue: 0.18, alpha: 1.0)

    static let rivetHi      = NSColor(calibratedRed: 1.00, green: 0.94, blue: 0.69, alpha: 1.0) // #FFF0B0
    static let rivetMid     = NSColor(calibratedRed: 0.96, green: 0.77, blue: 0.34, alpha: 1.0) // #F5C557
    static let rivetLo      = NSColor(calibratedRed: 0.55, green: 0.33, blue: 0.12, alpha: 1.0) // #8C531E

    static let textPrimary  = ink
    static let textMuted    = NSColor(calibratedRed: 0.48, green: 0.31, blue: 0.18, alpha: 1.0) // #7A4E2D
    static let textDisabled = NSColor(calibratedRed: 0.66, green: 0.51, blue: 0.36, alpha: 1.0) // #A8835B

    // Warm cream labels sitting directly on the pure #000000 expanded notch canvas
    static let cardTextWarm = NSColor(calibratedRed: 0.96, green: 0.89, blue: 0.72, alpha: 1.0) // #F6E2B8
    static let cardTextSub  = NSColor(calibratedRed: 0.77, green: 0.64, blue: 0.47, alpha: 1.0) // #C4A478

    static let greenLeaf    = NSColor(calibratedRed: 0.35, green: 0.66, blue: 0.27, alpha: 1.0)
    static let greenLeafHi  = NSColor(calibratedRed: 0.55, green: 0.83, blue: 0.39, alpha: 1.0)
    static let heartRed     = NSColor(calibratedRed: 0.88, green: 0.29, blue: 0.32, alpha: 1.0)
    static let heartHi      = NSColor(calibratedRed: 1.00, green: 0.60, blue: 0.62, alpha: 1.0)

    /// Draws a crisp Stardew-style multi-layer stepped pixel dialog box.
    /// - Parameters:
    ///   - rect: Full bounds of the box (integer points recommended).
    ///   - compact: `true` for slim bars/badges (1px wood rim); `false` for popup menus (2px wood rim).
    ///   - fill: Interior fill color (defaults to warm parchment).
    ///   - showRivets: Draws tiny golden pixel rivets in the 4 corners.
    static func drawDialogBox(
        in rect: NSRect,
        compact: Bool,
        fill: NSColor = parchment,
        highlightEdge: NSColor = parchmentHi,
        shadeEdge: NSColor = parchmentLo,
        outerBorder: NSColor = woodMid,
        outerHighlight: NSColor = woodLight,
        outerShadow: NSColor = woodShadow,
        showRivets: Bool = true
    ) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none

        let x = floor(rect.minX)
        let y = floor(rect.minY)
        let w = floor(rect.width)
        let h = floor(rect.height)
        guard w >= 12, h >= 12 else {
            ctx.restoreGState()
            return
        }

        let u: CGFloat = 1.0 // logical point unit (exact 2×2 physical px on Retina)
        let rim: CGFloat = compact ? 2.0 : 3.0

        func fillPx(_ px: CGFloat, _ py: CGFloat, _ pw: CGFloat, _ ph: CGFloat, _ c: NSColor) {
            guard pw > 0, ph > 0 else { return }
            ctx.setFillColor(c.cgColor)
            ctx.fill(CGRect(x: px, y: py, width: pw, height: ph))
        }

        // 1. Stepped espresso outer ink outline (1pt notched corners!)
        fillPx(x + 2 * u, y, w - 4 * u, h, ink)
        fillPx(x + u, y + u, w - 2 * u, h - 2 * u, ink)
        fillPx(x, y + 2 * u, w, h - 4 * u, ink)

        // 2. Outer wood bevel band
        fillPx(x + 2 * u, y + u, w - 4 * u, h - 2 * u, outerBorder)
        fillPx(x + u, y + 2 * u, w - 2 * u, h - 4 * u, outerBorder)

        // Top & left wood highlight
        fillPx(x + 2 * u, y + h - 2 * u, w - 4 * u, u, outerHighlight)
        fillPx(x + u, y + 2 * u, u, h - 4 * u, outerHighlight)

        // Bottom & right wood shadow
        fillPx(x + 2 * u, y + u, w - 4 * u, u, outerShadow)
        fillPx(x + w - 2 * u, y + 2 * u, u, h - 4 * u, outerShadow)

        if !compact {
            // Extra dark walnut mid-frame ring for rich RPG dialog feel
            fillPx(x + 2 * u, y + 2 * u, w - 4 * u, h - 4 * u, woodDark)
            fillPx(x + 2 * u, y + h - 3 * u, w - 4 * u, u, outerBorder)
            fillPx(x + 2 * u, y + 2 * u, u, h - 4 * u, outerBorder)
        }

        // 3. Inner espresso ink frame
        let inX = x + rim
        let inY = y + rim
        let inW = w - rim * 2
        let inH = h - rim * 2
        fillPx(inX, inY, inW, inH, ink)

        // 4. Warm parchment interior with subtle inner pixel highlight/shade
        let fx = inX + u
        let fy = inY + u
        let fw = inW - 2 * u
        let fh = inH - 2 * u
        fillPx(fx, fy, fw, fh, fill)
        // Top & left parchment highlight
        fillPx(fx, fy + fh - u, fw, u, highlightEdge)
        fillPx(fx, fy, u, fh, highlightEdge)
        // Bottom & right parchment shade
        fillPx(fx, fy, fw, u, shadeEdge)
        fillPx(fx + fw - u, fy, u, fh, shadeEdge)

        // 5. Golden pixel rivets in the 4 corners (Stardew wooden frame signature!)
        if showRivets {
            let inset: CGFloat = compact ? 1.0 : 1.0
            let rSize: CGFloat = compact ? 2.0 : 2.0
            let corners = [
                CGPoint(x: x + inset, y: y + h - inset - rSize),
                CGPoint(x: x + w - inset - rSize, y: y + h - inset - rSize),
                CGPoint(x: x + inset, y: y + inset),
                CGPoint(x: x + w - inset - rSize, y: y + inset)
            ]
            for c in corners {
                fillPx(c.x, c.y, rSize, rSize, rivetMid)
                fillPx(c.x, c.y + u, u, u, rivetHi)
                fillPx(c.x + u, c.y, u, u, rivetLo)
            }
        }

        ctx.restoreGState()
    }

    /// Draws a stepped Stardew pixel button surface (amber gold or warm cream oak).
    static func drawPixelButton(
        in rect: NSRect,
        primary: Bool,
        hovered: Bool,
        pressed: Bool,
        enabled: Bool
    ) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none

        let x = floor(rect.minX)
        let y = floor(rect.minY)
        let w = floor(rect.width)
        let h = floor(rect.height)
        guard w >= 8, h >= 8 else {
            ctx.restoreGState()
            return
        }

        let fill: NSColor
        let hi: NSColor
        let lo: NSColor
        if !enabled {
            fill = parchmentDim
            hi = parchment
            lo = NSColor(calibratedRed: 0.68, green: 0.56, blue: 0.40, alpha: 1.0)
        } else if primary {
            fill = pressed ? goldPress : (hovered ? goldHi : goldFill)
            hi = pressed ? goldLo : (hovered ? rivetHi : goldHi)
            lo = pressed ? goldHi : goldLo
        } else {
            fill = pressed ? parchmentLo : (hovered ? parchmentHi : parchment)
            hi = pressed ? NSColor(calibratedRed: 0.72, green: 0.56, blue: 0.35, alpha: 1.0) : parchmentHi
            lo = pressed ? parchmentHi : NSColor(calibratedRed: 0.72, green: 0.56, blue: 0.35, alpha: 1.0)
        }

        func fillPx(_ px: CGFloat, _ py: CGFloat, _ pw: CGFloat, _ ph: CGFloat, _ c: NSColor) {
            ctx.setFillColor(c.cgColor)
            ctx.fill(CGRect(x: px, y: py, width: pw, height: ph))
        }

        // Crisp 1pt stepped ink outline
        fillPx(x + 1, y, w - 2, h, ink)
        fillPx(x, y + 1, w, h - 2, ink)

        // Inner fill
        fillPx(x + 1, y + 1, w - 2, h - 2, fill)
        // Bevel highlights & shadows
        fillPx(x + 1, y + h - 2, w - 2, 1, hi)
        fillPx(x + 1, y + 1, 1, h - 2, hi)
        fillPx(x + 1, y + 1, w - 2, 1, lo)
        fillPx(x + w - 2, y + 1, 1, h - 2, lo)

        // Subtle inner corner pixels
        fillPx(x + 1, y + h - 2, 1, 1, hi)
        fillPx(x + w - 2, y + h - 2, 1, 1, fill)
        fillPx(x + 1, y + 1, 1, 1, fill)
        fillPx(x + w - 2, y + 1, 1, 1, lo)

        ctx.restoreGState()
    }

    /// Draws a horizontal wooden pixel divider with optional tiny center diamond ornament.
    static func drawPixelDivider(in rect: NSRect, withOrnament: Bool = true) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        let y = floor(rect.midY)
        let x = floor(rect.minX)
        let w = floor(rect.width)

        ctx.setFillColor(woodMid.cgColor)
        ctx.fill(CGRect(x: x, y: y, width: w, height: 1))
        ctx.setFillColor(parchmentHi.cgColor)
        ctx.fill(CGRect(x: x, y: y - 1, width: w, height: 1))

        if withOrnament && w >= 40 {
            let cx = floor(x + w / 2)
            ctx.setFillColor(parchment.cgColor)
            ctx.fill(CGRect(x: cx - 5, y: y - 2, width: 10, height: 5))
            ctx.setFillColor(woodDark.cgColor)
            ctx.fill(CGRect(x: cx - 2, y: y, width: 4, height: 1))
            ctx.fill(CGRect(x: cx - 1, y: y - 1, width: 2, height: 3))
            ctx.setFillColor(rivetMid.cgColor)
            ctx.fill(CGRect(x: cx - 1, y: y, width: 2, height: 1))
        }
        ctx.restoreGState()
    }

    /// Hand-crafted zero-antialiasing pixel-art mini icons (Stardew RPG style).
    enum PixelIcon {
        case arrowRight
        case antigravity
        case chatgpt
        case reset
        case cat
        case note
        case play
        case pause
        case prev
        case next
        case speaker
        case mute
        case checkOn
        case checkOff
        case download
        case skip
        case globe
        case check
        case warning
        case error
        case exit
        case star
        case heart
        case leaf
        case close

        var bitmap: [String] {
            switch self {
            case .arrowRight:
                return [
                    "10000",
                    "11000",
                    "11100",
                    "11110",
                    "11100",
                    "11000",
                    "10000"
                ]
            case .antigravity:
                // Authentic Google Gemini 4-point concave sparkle (11×11 true quarter-circle silhouette, solid ink)
                return [
                    ".....1.....",
                    ".....1.....",
                    "....111....",
                    "....111....",
                    "..1111111..",
                    "11111111111",
                    "..1111111..",
                    "....111....",
                    "....111....",
                    ".....1.....",
                    ".....1....."
                ]
            case .chatgpt:
                // Authentic OpenAI / ChatGPT 6-petal hexagonal blossom (9×9 crisp symmetrical pixel craft)
                return [
                    "..11.11..",
                    ".1..1..1.",
                    "1..111..1",
                    "1.1...1.1",
                    ".11...11.",
                    "1.1...1.1",
                    "1..111..1",
                    ".1..1..1.",
                    "..11.11.."
                ]
            case .reset:
                return [
                    "..1111.",
                    ".1....1",
                    "1.1...1",
                    "111....",
                    "1.....1",
                    ".1...1.",
                    "..111.."
                ]
            case .cat:
                return [
                    "1.....1",
                    "11...11",
                    "1111111",
                    "1.1.1.1",
                    "1112111",
                    ".11111.",
                    "......."
                ]
            case .note:
                // Classic Apple Music beamed double eighth-note (♫) — crisp 9×9 balanced silhouette
                return [
                    ".....1111",
                    "..1111111",
                    "..1111..1",
                    "..1.....1",
                    "..1.....1",
                    "..1....11",
                    ".11...111",
                    "111....11",
                    ".11......"
                ]
            case .play:
                return [
                    "11000",
                    "11100",
                    "11110",
                    "11111",
                    "11110",
                    "11100",
                    "11000"
                ]
            case .pause:
                return [
                    "110011",
                    "110011",
                    "110011",
                    "110011",
                    "110011",
                    "110011",
                    "110011"
                ]
            case .prev:
                return [
                    "100001",
                    "100011",
                    "100111",
                    "101111",
                    "100111",
                    "100011",
                    "100001"
                ]
            case .next:
                return [
                    "100001",
                    "110001",
                    "111001",
                    "111101",
                    "111001",
                    "110001",
                    "100001"
                ]
            case .speaker:
                return [
                    "..1..1.",
                    ".11...1",
                    "111.1.1",
                    "111.1.1",
                    "111.1.1",
                    ".11...1",
                    "..1..1."
                ]
            case .mute:
                return [
                    "..1....",
                    ".11.1.1",
                    "111..1.",
                    "111.1.1",
                    "111....",
                    ".11....",
                    "..1...."
                ]
            case .checkOn:
                return [
                    "1111111",
                    "1222211",
                    "1222111",
                    "1121121",
                    "1111221",
                    "1212221",
                    "1111111"
                ]
            case .checkOff:
                return [
                    "1111111",
                    "1222221",
                    "1222221",
                    "1222221",
                    "1222221",
                    "1222221",
                    "1111111"
                ]
            case .download:
                return [
                    "...1...",
                    "...1...",
                    "...1...",
                    ".1.1.1.",
                    "..111..",
                    "...1...",
                    "1111111"
                ]
            case .skip:
                return [
                    "100001",
                    "110001",
                    "111001",
                    "111101",
                    "111001",
                    "110001",
                    "100001"
                ]
            case .globe:
                return [
                    "..111..",
                    ".1.1.1.",
                    "1111111",
                    "1.1.1.1",
                    "1111111",
                    ".1.1.1.",
                    "..111.."
                ]
            case .check:
                return [
                    "......1",
                    ".....11",
                    "1...11.",
                    "11.11..",
                    ".111...",
                    "..1....",
                    "......."
                ]
            case .warning:
                return [
                    "...1...",
                    "..121..",
                    "..121..",
                    ".11211.",
                    ".11111.",
                    "1112111",
                    "1111111"
                ]
            case .error:
                return [
                    "11...11",
                    "111.111",
                    ".11111.",
                    "..111..",
                    ".11111.",
                    "111.111",
                    "11...11"
                ]
            case .exit:
                return [
                    "11111..",
                    "1...1..",
                    "1.1111.",
                    "1.11111",
                    "1.1111.",
                    "1...1..",
                    "11111.."
                ]
            case .star:
                return [
                    "...1...",
                    "...1...",
                    "..121..",
                    "1122211",
                    "..121..",
                    "...1...",
                    "...1..."
                ]
            case .heart:
                return [
                    ".11.11.",
                    "1211111",
                    "1111111",
                    ".11111.",
                    "..111..",
                    "...1...",
                    "......."
                ]
            case .leaf:
                return [
                    "....111",
                    "..11221",
                    ".12221.",
                    ".1211..",
                    "111....",
                    "1......",
                    "......."
                ]
            case .close:
                return [
                    "1...1",
                    ".1.1.",
                    "..1..",
                    ".1.1.",
                    "1...1"
                ]
            }
        }

        /// Tight bounding box of inked pixels (`1` or `2`), ignoring empty leading/trailing columns or rows.
        var inkedBounds: (minCol: Int, maxCol: Int, minRow: Int, maxRow: Int) {
            let rows = bitmap
            var minC = Int.max, maxC = -1, minR = Int.max, maxR = -1
            for (rIdx, row) in rows.enumerated() {
                for (cIdx, ch) in row.enumerated() where ch == "1" || ch == "2" {
                    if cIdx < minC { minC = cIdx }
                    if cIdx > maxC { maxC = cIdx }
                    if rIdx < minR { minR = rIdx }
                    if rIdx > maxR { maxR = rIdx }
                }
            }
            if maxC < minC { return (0, 0, 0, 0) }
            return (minC, maxC, minR, maxR)
        }

        func draw(at origin: CGPoint, pixelSize: CGFloat = 1.0, primary: NSColor, accent: NSColor = rivetMid) {
            guard let gctx = NSGraphicsContext.current else { return }
            let ctx = gctx.cgContext
            let flipped = gctx.isFlipped
            ctx.saveGState()
            ctx.setShouldAntialias(false)
            let rows = bitmap
            let h = rows.count
            for (rIdx, row) in rows.enumerated() {
                let rowY = flipped ? rIdx : (h - 1 - rIdx)
                let py = floor(origin.y) + CGFloat(rowY) * pixelSize
                for (cIdx, ch) in row.enumerated() {
                    if ch == "1" {
                        ctx.setFillColor(primary.cgColor)
                        ctx.fill(CGRect(x: floor(origin.x) + CGFloat(cIdx) * pixelSize, y: py, width: pixelSize, height: pixelSize))
                    } else if ch == "2" {
                        ctx.setFillColor(accent.cgColor)
                        ctx.fill(CGRect(x: floor(origin.x) + CGFloat(cIdx) * pixelSize, y: py, width: pixelSize, height: pixelSize))
                    }
                }
            }
            ctx.restoreGState()
        }

        /// Draws the icon centered inside `rect` using its exact inked pixel bounding box (zero trailing-blank bias).
        func drawCentered(
            in rect: NSRect,
            pixelSize: CGFloat = 1.0,
            primary: NSColor,
            accent: NSColor = rivetMid,
            opticalOffsetX: CGFloat = 0,
            opticalOffsetY: CGFloat = 0
        ) {
            guard let gctx = NSGraphicsContext.current else { return }
            let ctx = gctx.cgContext
            let flipped = gctx.isFlipped
            let b = inkedBounds
            let rows = bitmap
            let inkedW = CGFloat(b.maxCol - b.minCol + 1) * pixelSize
            let inkedH = CGFloat(b.maxRow - b.minRow + 1) * pixelSize
            // Snap to 0.5pt (= exact 1px on 2x Retina) instead of floor() so optical offsets are never truncated away.
            let ox = ((rect.minX + (rect.width - inkedW) / 2.0 + opticalOffsetX) * 2.0).rounded() / 2.0
            let oy = ((rect.minY + (rect.height - inkedH) / 2.0 + opticalOffsetY) * 2.0).rounded() / 2.0

            ctx.saveGState()
            ctx.setShouldAntialias(false)
            for rIdx in b.minRow...b.maxRow {
                let row = Array(rows[rIdx])
                let rowY = flipped ? (rIdx - b.minRow) : (b.maxRow - rIdx)
                let py = oy + CGFloat(rowY) * pixelSize
                for cIdx in b.minCol...b.maxCol where cIdx < row.count {
                    let ch = row[cIdx]
                    if ch == "1" {
                        ctx.setFillColor(primary.cgColor)
                        ctx.fill(CGRect(x: ox + CGFloat(cIdx - b.minCol) * pixelSize, y: py, width: pixelSize, height: pixelSize))
                    } else if ch == "2" {
                        ctx.setFillColor(accent.cgColor)
                        ctx.fill(CGRect(x: ox + CGFloat(cIdx - b.minCol) * pixelSize, y: py, width: pixelSize, height: pixelSize))
                    }
                }
            }
            ctx.restoreGState()
        }

        func image(pixelSize: CGFloat = 1.0, primary: NSColor, accent: NSColor = rivetMid) -> NSImage {
            let rows = bitmap
            let cols = rows.first?.count ?? 0
            let w = CGFloat(cols) * pixelSize
            let h = CGFloat(rows.count) * pixelSize
            let img = NSImage(size: NSSize(width: w, height: h))
            img.lockFocus()
            draw(at: .zero, pixelSize: pixelSize, primary: primary, accent: accent)
            img.unlockFocus()
            return img
        }
    }
}

/// Reusable warm-wood & parchment pixel dialog background view (no anti-aliased corner rounding).
final class StardewBoxView: NSView {
    var compact: Bool = true { didSet { needsDisplay = true } }
    var showRivets: Bool = true { didSet { needsDisplay = true } }
    var fillColor: NSColor = StardewTheme.parchment { didSet { needsDisplay = true } }
    var highlightColor: NSColor = StardewTheme.parchmentHi { didSet { needsDisplay = true } }
    var shadeColor: NSColor = StardewTheme.parchmentLo { didSet { needsDisplay = true } }
    var borderColor: NSColor = StardewTheme.woodMid { didSet { needsDisplay = true } }
    var borderHighlight: NSColor = StardewTheme.woodLight { didSet { needsDisplay = true } }
    var borderShadow: NSColor = StardewTheme.woodShadow { didSet { needsDisplay = true } }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        StardewTheme.drawDialogBox(
            in: bounds,
            compact: compact,
            fill: fillColor,
            highlightEdge: highlightColor,
            shadeEdge: shadeColor,
            outerBorder: borderColor,
            outerHighlight: borderHighlight,
            outerShadow: borderShadow,
            showRivets: showRivets
        )
    }
}
