import AppKit
import QuartzCore

/// Cohesive dark-obsidian pixel-art theme crafted specifically for the pure `#000000`
/// MacBook notch card. Zero anti-aliased corners or smooth SF Symbols — every container,
/// keycap button, LED dot, and progress block aligns strictly to 1pt integer pixel steps.
enum DarkPixelTheme {
    // Pure neutral carbon-black surfaces (zero blue/purple cast — natively carved out of #000000 MacBook notch)
    static let surface         = NSColor(calibratedWhite: 0.075, alpha: 1.0) // #131313
    static let surfaceHover    = NSColor(calibratedWhite: 0.105, alpha: 1.0) // #1B1B1B
    static let surfaceTopHi    = NSColor(calibratedWhite: 0.135, alpha: 1.0) // #222222
    static let surfaceBottomLo = NSColor(calibratedWhite: 0.035, alpha: 1.0) // #090909

    static let border          = NSColor(calibratedWhite: 0.165, alpha: 1.0) // #2A2A2A
    static let borderActive    = NSColor(calibratedWhite: 0.255, alpha: 1.0) // #414141
    static let rivet           = NSColor(calibratedWhite: 0.220, alpha: 1.0) // #383838
    static let rivetActive     = NSColor(calibratedWhite: 0.380, alpha: 1.0) // #616161
    static let frameInk        = NSColor(calibratedWhite: 0.025, alpha: 1.0) // #060606

    // Bright pure white primary keycap (user-approved!)
    static let keyPrimaryFill   = NSColor(calibratedWhite: 0.945, alpha: 1.0) // #F1F1F1
    static let keyPrimaryHover  = NSColor(calibratedWhite: 1.000, alpha: 1.0) // #FFFFFF
    static let keyPrimaryPress  = NSColor(calibratedWhite: 0.840, alpha: 1.0) // #D6D6D6
    static let keyPrimaryHi     = NSColor(calibratedWhite: 1.000, alpha: 1.0)
    static let keyPrimaryLo     = NSColor(calibratedWhite: 0.680, alpha: 1.0) // #ADADAD
    static let keyPrimaryBorder = NSColor(calibratedWhite: 0.800, alpha: 1.0)
    static let keyPrimaryInk    = NSColor(calibratedWhite: 0.065, alpha: 1.0) // #101010

    // Neutral dark charcoal secondary keycap
    static let keyDarkFill      = NSColor(calibratedWhite: 0.115, alpha: 1.0) // #1D1D1D
    static let keyDarkHover     = NSColor(calibratedWhite: 0.165, alpha: 1.0) // #2A2A2A
    static let keyDarkPress     = NSColor(calibratedWhite: 0.080, alpha: 1.0) // #141414
    static let keyDarkHi        = NSColor(calibratedWhite: 0.230, alpha: 1.0) // #3B3B3B
    static let keyDarkLo        = NSColor(calibratedWhite: 0.050, alpha: 1.0) // #0D0D0D
    static let keyDarkBorder    = NSColor(calibratedWhite: 0.215, alpha: 1.0) // #373737
    static let keyDarkText      = NSColor(calibratedWhite: 0.900, alpha: 1.0) // #E6E6E6
    static let keyDisabledFill  = NSColor(calibratedWhite: 0.095, alpha: 1.0)
    static let keyDisabledText  = NSColor(calibratedWhite: 0.400, alpha: 1.0)

    // Emphasized media play/pause neutral charcoal pixel keycap
    static let mediaFill        = NSColor(calibratedWhite: 0.135, alpha: 1.0) // #222222
    static let mediaHover       = NSColor(calibratedWhite: 0.205, alpha: 1.0) // #343434
    static let mediaPress       = NSColor(calibratedWhite: 0.100, alpha: 1.0) // #1A1A1A
    static let mediaHi          = NSColor(calibratedWhite: 0.280, alpha: 1.0) // #474747
    static let mediaLo          = NSColor(calibratedWhite: 0.065, alpha: 1.0) // #101010

    // Neutral monochrome text hierarchy on pure #000000 notch canvas
    static let textPrimary      = NSColor(calibratedWhite: 0.945, alpha: 1.0)
    static let textSecondary    = NSColor(calibratedWhite: 0.700, alpha: 1.0)
    static let textMuted        = NSColor(calibratedWhite: 0.460, alpha: 1.0)

    // Restrained status tints
    static let errorFill        = NSColor(calibratedRed: 0.190, green: 0.075, blue: 0.080, alpha: 1.0)
    static let errorBorder      = NSColor(calibratedRed: 0.560, green: 0.240, blue: 0.250, alpha: 1.0)
    static let errorHi          = NSColor(calibratedRed: 0.720, green: 0.340, blue: 0.350, alpha: 1.0)

    static let okAccent         = NSColor(calibratedRed: 0.340, green: 0.840, blue: 0.540, alpha: 1.0)
    static let warnAccent       = NSColor(calibratedRed: 0.960, green: 0.770, blue: 0.260, alpha: 1.0)
    static let errorAccent      = NSColor(calibratedRed: 0.960, green: 0.420, blue: 0.440, alpha: 1.0)

    /// Discrete pixel-staircase horizontal corner insets (1pt logical rows = 2×2 physical Retina px)
    /// producing razor-sharp zero-antialiasing pixel rounded corners of radius `r`.
    static func cornerInsets(radius: Int) -> [Int] {
        switch radius {
        case ...0: return []
        case 1:    return [1]
        case 2:    return [2, 1]
        case 3:    return [3, 1, 1]
        case 4:    return [3, 2, 1, 1]
        case 5:    return [4, 2, 1, 1, 1]
        case 6:    return [5, 3, 2, 1, 1]
        case 7:    return [5, 3, 2, 2, 1, 1]
        case 8:    return [6, 4, 3, 2, 1, 1]
        case 9:    return [7, 5, 3, 2, 2, 1, 1]
        default:   return [8, 6, 4, 3, 2, 1, 1, 1] // ~10pt concentric match to outer cardBottomRadius (22 - 12 = 10pt)
        }
    }

    /// Draws a crisp stepped-corner dark pixel container (zero antialiasing, concentric pixel rounding).
    static func drawSteppedBox(
        in rect: NSRect,
        pixelRadius: Int = 1,
        fill: NSColor = surface,
        border: NSColor = border,
        topHighlight: NSColor = surfaceTopHi,
        bottomShade: NSColor = surfaceBottomLo,
        rivetColor: NSColor = rivet,
        showRivets: Bool = false
    ) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none

        let x = floor(rect.minX)
        let y = floor(rect.minY)
        let w = Int(floor(rect.width))
        let h = Int(floor(rect.height))
        guard w >= 8, h >= 8 else {
            ctx.restoreGState()
            return
        }

        let maxR = min(pixelRadius, min(w, h) / 2 - 2)
        let insets = cornerInsets(radius: max(0, maxR))

        func rowInset(_ rowFromEdge: Int) -> Int {
            rowFromEdge < insets.count ? insets[rowFromEdge] : 0
        }

        func px(_ rx: CGFloat, _ ry: CGFloat, _ rw: CGFloat, _ rh: CGFloat, _ c: NSColor) {
            guard rw > 0, rh > 0 else { return }
            ctx.setFillColor(c.cgColor)
            ctx.fill(CGRect(x: rx, y: ry, width: rw, height: rh))
        }

        // Scanline-exact stepped pixel fill + continuous 1pt perimeter border (never double-blends translucent fills!)
        for row in 0..<h {
            let dEdge = min(row, h - 1 - row)
            let cur = rowInset(dEdge)
            let spanW = w - cur * 2
            guard spanW > 0 else { continue }
            let ry = y + CGFloat(row)

            if row == 0 || row == h - 1 {
                px(x + CGFloat(cur), ry, CGFloat(spanW), 1, border)
                continue
            }

            let outerNeighbor = (row < h / 2) ? rowInset(row - 1) : rowInset(h - 1 - (row + 1))
            let bThick = max(1, outerNeighbor - cur)

            // Left & right border pixels
            px(x + CGFloat(cur), ry, CGFloat(bThick), 1, border)
            px(x + CGFloat(w - cur - bThick), ry, CGFloat(bThick), 1, border)

            // Interior fill
            let innerX = cur + bThick
            let innerW = w - innerX * 2
            if innerW > 0 {
                px(x + CGFloat(innerX), ry, CGFloat(innerW), 1, fill)
                if row == h - 2 {
                    px(x + CGFloat(innerX), ry, CGFloat(innerW), 1, topHighlight)
                } else if row == 1 {
                    px(x + CGFloat(innerX), ry, CGFloat(innerW), 1, bottomShade)
                }
            }
        }

        // Optional crisp 1pt metallic corner pixel dots tucked cleanly inside the stepped corners
        if showRivets && w >= 20 && h >= 16 {
            let rInset = max(2, rowInset(2) + 2)
            px(x + CGFloat(rInset), y + CGFloat(h - 4), 1, 1, rivetColor)
            px(x + CGFloat(w - rInset - 1), y + CGFloat(h - 4), 1, 1, rivetColor)
            px(x + CGFloat(rInset), y + 3, 1, 1, rivetColor)
            px(x + CGFloat(w - rInset - 1), y + 3, 1, 1, rivetColor)
        }

        ctx.restoreGState()
    }

    enum KeycapStyle {
        case primary
        case secondary
        case mediaEmphasized
        case ghost
    }

    /// Draws a tactile 3D pixel keycap button with configurable stepped pixel corner radius
    /// whose bottom lip physically depresses when pressed.
    static func drawPixelKeycap(
        in rect: NSRect,
        pixelRadius: Int = 1,
        style: KeycapStyle,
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
        let w = Int(floor(rect.width))
        let h = Int(floor(rect.height))
        guard w >= 8, h >= 8 else {
            ctx.restoreGState()
            return
        }

        // Ghost buttons stay invisible at rest and materialize as a crisp dark keycap on hover/press.
        if style == .ghost && !hovered && !pressed {
            ctx.restoreGState()
            return
        }

        let fill: NSColor
        let hi: NSColor
        let lo: NSColor
        let borderCol: NSColor
        let hasDeepLip: Bool

        if !enabled {
            fill = keyDisabledFill
            hi = border
            lo = surfaceBottomLo
            borderCol = border
            hasDeepLip = false
        } else {
            switch style {
            case .primary:
                fill = pressed ? keyPrimaryPress : (hovered ? keyPrimaryHover : keyPrimaryFill)
                hi = pressed ? keyPrimaryLo : keyPrimaryHi
                lo = pressed ? keyPrimaryPress : keyPrimaryLo
                borderCol = hovered ? keyPrimaryHi : keyPrimaryBorder
                hasDeepLip = true
            case .secondary:
                fill = pressed ? keyDarkPress : (hovered ? keyDarkHover : keyDarkFill)
                hi = pressed ? keyDarkLo : (hovered ? borderActive : keyDarkHi)
                lo = pressed ? keyDarkPress : keyDarkLo
                borderCol = hovered ? borderActive : keyDarkBorder
                hasDeepLip = true
            case .mediaEmphasized:
                fill = pressed ? mediaPress : (hovered ? mediaHover : mediaFill)
                hi = pressed ? mediaLo : (hovered ? rivetActive : mediaHi)
                lo = pressed ? mediaPress : mediaLo
                borderCol = hovered ? rivetActive : borderActive
                hasDeepLip = true
            case .ghost:
                fill = pressed ? keyDarkPress : keyDarkHover
                hi = pressed ? keyDarkLo : keyDarkHi
                lo = keyDarkLo
                borderCol = pressed ? border : borderActive
                hasDeepLip = false
            }
        }

        let maxR = min(pixelRadius, min(w, h) / 2 - 2)
        let insets = cornerInsets(radius: max(0, maxR))
        func rowInset(_ rowFromEdge: Int) -> Int {
            rowFromEdge < insets.count ? insets[rowFromEdge] : 0
        }

        func px(_ rx: CGFloat, _ ry: CGFloat, _ rw: CGFloat, _ rh: CGFloat, _ c: NSColor) {
            guard rw > 0, rh > 0 else { return }
            ctx.setFillColor(c.cgColor)
            ctx.fill(CGRect(x: rx, y: ry, width: rw, height: rh))
        }

        let lipRows = pressed ? 1 : (hasDeepLip ? 2 : 1)
        let flipped = NSGraphicsContext.current?.isFlipped ?? false

        for row in 0..<h {
            let dEdge = min(row, h - 1 - row)
            let cur = rowInset(dEdge)
            let spanW = w - cur * 2
            guard spanW > 0 else { continue }
            let ry = y + CGFloat(row)

            if row == 0 || row == h - 1 {
                px(x + CGFloat(cur), ry, CGFloat(spanW), 1, borderCol)
                continue
            }

            let outerNeighbor = (row < h / 2) ? rowInset(row - 1) : rowInset(h - 1 - (row + 1))
            let bThick = max(1, outerNeighbor - cur)

            px(x + CGFloat(cur), ry, CGFloat(bThick), 1, borderCol)
            px(x + CGFloat(w - cur - bThick), ry, CGFloat(bThick), 1, borderCol)

            let innerX = cur + bThick
            let innerW = w - innerX * 2
            guard innerW > 0 else { continue }

            // Logical bottom-up row index (0 = visual bottom, h-1 = visual top) regardless of NSButton.isFlipped!
            let visualFromBottom = flipped ? (h - 1 - row) : row

            // Interior body fill + top highlight + bottom 3D keycap lip
            if visualFromBottom == h - 2 {
                px(x + CGFloat(innerX), ry, CGFloat(innerW), 1, pressed ? lo : hi)
            } else if visualFromBottom <= lipRows {
                px(x + CGFloat(innerX), ry, CGFloat(innerW), 1, pressed ? hi.withAlphaComponent(0.35) : lo)
            } else {
                px(x + CGFloat(innerX), ry, CGFloat(innerW), 1, fill)
                if !pressed && innerW >= 4 && cur == 0 {
                    px(x + CGFloat(innerX), ry, 1, 1, hi.withAlphaComponent(0.40))
                }
            }
        }

        ctx.restoreGState()
    }
}

/// Reusable dark-obsidian stepped pixel box view for expanded notch card modules.
final class DarkPixelBoxView: NSView {
    var pixelRadius: Int = 1 { didSet { needsDisplay = true } }
    var fillColor: NSColor = DarkPixelTheme.surface { didSet { needsDisplay = true } }
    var borderColor: NSColor = DarkPixelTheme.border { didSet { needsDisplay = true } }
    var topHighlightColor: NSColor = DarkPixelTheme.surfaceTopHi { didSet { needsDisplay = true } }
    var bottomShadeColor: NSColor = DarkPixelTheme.surfaceBottomLo { didSet { needsDisplay = true } }
    var rivetColor: NSColor = DarkPixelTheme.rivet { didSet { needsDisplay = true } }
    var showRivets: Bool = false { didSet { needsDisplay = true } }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        DarkPixelTheme.drawSteppedBox(
            in: bounds,
            pixelRadius: pixelRadius,
            fill: fillColor,
            border: borderColor,
            topHighlight: topHighlightColor,
            bottomShade: bottomShadeColor,
            rivetColor: rivetColor,
            showRivets: showRivets
        )
    }
}

/// Crisp pixel LED gem dot (1pt specular highlight, zero anti-aliased circle blur).
final class PixelLedDotView: NSView {
    var ledColor: NSColor = NSColor(calibratedRed: 0.52, green: 0.60, blue: 0.72, alpha: 1) {
        didSet {
            if ledColor != oldValue { needsDisplay = true }
        }
    }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(false)

        let w = floor(bounds.width)
        let h = floor(bounds.height)
        guard w >= 4, h >= 4 else {
            ctx.restoreGState()
            return
        }

        // Subtle dark pixel outline/shadow + bright core + 1pt top-left specular gleam
        ctx.setFillColor(ledColor.withAlphaComponent(0.35).cgColor)
        ctx.fill(CGRect(x: 1, y: 0, width: w - 2, height: h))
        ctx.fill(CGRect(x: 0, y: 1, width: w, height: h - 2))

        ctx.setFillColor(ledColor.cgColor)
        ctx.fill(CGRect(x: 1, y: 1, width: w - 2, height: h - 2))

        ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.65).cgColor)
        ctx.fill(CGRect(x: 1, y: h - 2, width: 1, height: 1))

        ctx.restoreGState()
    }
}

/// Crisp zero-antialiasing view rendering a single `StardewTheme.PixelIcon`.
final class PixelIconView: NSView {
    var icon: StardewTheme.PixelIcon? { didSet { needsDisplay = true } }
    var pixelSize: CGFloat = 1.5 { didSet { needsDisplay = true } }
    var primaryColor: NSColor = .white { didSet { needsDisplay = true } }
    var accentColor: NSColor = StardewTheme.rivetMid { didSet { needsDisplay = true } }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let icon else { return }
        icon.drawCentered(in: bounds, pixelSize: pixelSize, primary: primaryColor, accent: accentColor)
    }
}

/// Frameless, OLED-black pixel traffic-light status indicator (`红 · 黄 · 绿`) paired with crisp Fusion Pixel
/// text directly on `#000000` (zero box-on-box clutter, rich layered pixel glow & per-state motion).
final class PixelTrafficLightView: NSView {
    var state: CatSessionState = .idle {
        didSet {
            if state != oldValue {
                phase = 0
                needsDisplay = true
            }
        }
    }

    private var phase: Double = 0

    override var isOpaque: Bool { false }

    /// Advances traffic-light animation phase (called from panel's existing frame timer ONLY while expanded).
    func step(dt: TimeInterval) {
        phase += dt
        needsDisplay = true
    }

    /// Computes `(red, yellow, green)` lamp intensities in `0...1` for the current state & phase.
    /// Intuitive traffic-light mapping: Red = Stop/Idle (calm dim breath) or Error (rapid alert flash),
    /// Yellow = Thinking (warm amber pulse), Green = Working / Done (vibrant emerald go!).
    func lampIntensities() -> (red: CGFloat, yellow: CGFloat, green: CGFloat) {
        switch state {
        case .idle:
            // Red light = stop / resting: calm, soft slow breathing on the left red orb; yellow & green unlit
            let breath = 0.48 + 0.24 * (0.5 + 0.5 * sin(phase * 1.6))
            return (CGFloat(breath), 0.0, 0.0)

        case .thinking:
            // Warm golden-yellow center orb breathing rhythmically with soft pixel bloom
            let pulse = 0.52 + 0.48 * (0.5 + 0.5 * sin(phase * 4.4))
            return (0.0, CGFloat(pulse), 0.0)

        case .working:
            // Radiant emerald-green orb with lively heartbeat pulse + subtle warm-amber ignition echo
            let gPulse = 0.80 + 0.20 * (0.5 + 0.5 * sin(phase * 6.8))
            let yEcho = max(0.0, sin(phase * 3.4 - 0.8)) * 0.24
            return (0.0, CGFloat(yEcho), CGFloat(gPulse))

        case .done:
            // Smooth celebratory R -> Y -> G wave on arrival, then joyful bright green double-gleam
            if phase < 0.60 {
                let p = phase / 0.60
                let r = max(0.0, 1.0 - abs(p - 0.16) * 4.5)
                let y = max(0.0, 1.0 - abs(p - 0.48) * 4.5)
                let g = min(1.0, max(0.0, (p - 0.52) * 3.0))
                return (CGFloat(r), CGFloat(y), CGFloat(g))
            }
            let beat = 0.76 + 0.24 * abs(sin(phase * 4.8))
            return (0.0, 0.0, CGFloat(beat))

        case .error:
            // Sharp crimson-red warning beacon flash
            let flash = sin(phase * 10.5) > -0.1 ? 1.0 : 0.22
            return (CGFloat(flash), 0.0, 0.0)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        PixelFont.registerIfNeeded()

        let (rInt, yInt, gInt) = lampIntensities()

        let textCol: NSColor
        switch state {
        case .idle:     textCol = NSColor(calibratedWhite: 0.72, alpha: 1.0)
        case .thinking: textCol = NSColor(calibratedRed: 0.99, green: 0.86, blue: 0.46, alpha: 1.0)
        case .working:  textCol = NSColor(calibratedWhite: 0.95, alpha: 1.0)
        case .done:     textCol = NSColor(calibratedRed: 0.62, green: 0.96, blue: 0.76, alpha: 1.0)
        case .error:    textCol = NSColor(calibratedRed: 1.00, green: 0.58, blue: 0.60, alpha: 1.0)
        }

        ctx.saveGState()
        ctx.setShouldAntialias(false)

        // Frameless 3-orb pixel traffic light directly on #000000 (10x10 pixel jewels, 5pt spacing -> clean, airy!)
        let lampY = floor((bounds.height - 10) / 2.0)
        let lampSpecs: [(x: CGFloat, intensity: CGFloat, deep: NSColor, lit: NSColor, hi: NSColor)] = [
            (
                x: 2,
                intensity: rInt,
                deep: NSColor(calibratedRed: 0.78, green: 0.16, blue: 0.22, alpha: 1.0),
                lit:  NSColor(calibratedRed: 1.00, green: 0.34, blue: 0.36, alpha: 1.0),
                hi:   NSColor(calibratedRed: 1.00, green: 0.76, blue: 0.76, alpha: 1.0)
            ),
            (
                x: 17,
                intensity: yInt,
                deep: NSColor(calibratedRed: 0.82, green: 0.56, blue: 0.08, alpha: 1.0),
                lit:  NSColor(calibratedRed: 0.99, green: 0.79, blue: 0.22, alpha: 1.0),
                hi:   NSColor(calibratedRed: 1.00, green: 0.95, blue: 0.68, alpha: 1.0)
            ),
            (
                x: 32,
                intensity: gInt,
                deep: NSColor(calibratedRed: 0.10, green: 0.62, blue: 0.34, alpha: 1.0),
                lit:  NSColor(calibratedRed: 0.24, green: 0.88, blue: 0.52, alpha: 1.0),
                hi:   NSColor(calibratedRed: 0.76, green: 1.00, blue: 0.86, alpha: 1.0)
            ),
        ]

        for lamp in lampSpecs {
            drawPixelOrb(ctx, x: lamp.x, y: lampY, intensity: lamp.intensity, deep: lamp.deep, lit: lamp.lit, hi: lamp.hi)
        }

        ctx.restoreGState()

        // Crisp status label right beside the 3 orbs (no box around it — pure frameless HUD harmony!)
        let attr = NSAttributedString(string: state.label, attributes: [
            .font: PixelFont.ofSize(12),
            .foregroundColor: textCol,
        ])
        let sz = attr.size()
        let textX: CGFloat = 50
        let textY = floor((bounds.height - sz.height) / 2.0) - 0.5
        attr.draw(at: NSPoint(x: textX, y: textY))
    }

    private func drawPixelOrb(
        _ ctx: CGContext,
        x: CGFloat,
        y: CGFloat,
        intensity: CGFloat,
        deep: NSColor,
        lit: NSColor,
        hi: NSColor
    ) {
        let t = max(0, min(1, intensity))

        // Layered soft stepped pixel bloom directly onto pure #000000 when glowing
        if t > 0.12 {
            // Outer 14x14 soft pixel halo
            ctx.setFillColor(lit.withAlphaComponent(0.14 * t).cgColor)
            ctx.fill(CGRect(x: x + 1, y: y - 2, width: 8, height: 14))
            ctx.fill(CGRect(x: x - 2, y: y + 1, width: 14, height: 8))
            ctx.fill(CGRect(x: x - 1, y: y - 1, width: 12, height: 12))

            // Inner 12x12 richer bloom
            ctx.setFillColor(lit.withAlphaComponent(0.28 * t).cgColor)
            ctx.fill(CGRect(x: x + 1, y: y - 1, width: 8, height: 12))
            ctx.fill(CGRect(x: x - 1, y: y + 1, width: 12, height: 8))
            ctx.fill(CGRect(x: x, y: y, width: 10, height: 10))
        }

        // Sleek dark obsidian-glass unlit palette (neutral charcoal, never muddy olive/brown)
        let unlitRim  = NSColor(calibratedWhite: 0.18, alpha: 1.0)
        let unlitFill = NSColor(calibratedWhite: 0.11, alpha: 1.0)

        let rimCol  = unlitRim.blended(withFraction: t, of: deep) ?? deep
        let bodyCol = unlitFill.blended(withFraction: t, of: lit) ?? lit

        // 10x10 stepped pixel orb rim (clean octagonal pixel circle)
        ctx.setFillColor(rimCol.cgColor)
        ctx.fill(CGRect(x: x + 3, y: y,     width: 4, height: 10))
        ctx.fill(CGRect(x: x + 1, y: y + 1, width: 8, height: 8))
        ctx.fill(CGRect(x: x,     y: y + 3, width: 10, height: 4))

        // 8x8 vivid luminous inner jewel body
        ctx.setFillColor(bodyCol.cgColor)
        ctx.fill(CGRect(x: x + 3, y: y + 1, width: 4, height: 8))
        ctx.fill(CGRect(x: x + 2, y: y + 2, width: 6, height: 6))
        ctx.fill(CGRect(x: x + 1, y: y + 3, width: 8, height: 4))

        // Upper-center luminous hot-spot crescent when lit
        if t > 0.25 {
            let coreAlpha = min(1.0, (t - 0.25) / 0.75)
            ctx.setFillColor(hi.withAlphaComponent(0.75 * coreAlpha).cgColor)
            ctx.fill(CGRect(x: x + 3, y: y + 5, width: 4, height: 3))
            ctx.fill(CGRect(x: x + 2, y: y + 4, width: 2, height: 3))
        }

        // Crisp 2x1 glass catchlight sparkle (non-flipped Y: upper-left is y + 7 / y + 6)
        let gleamAlpha: CGFloat = 0.22 + 0.72 * t
        ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: gleamAlpha).cgColor)
        ctx.fill(CGRect(x: x + 2, y: y + 7, width: 2, height: 1))
        ctx.fill(CGRect(x: x + 2, y: y + 6, width: 1, height: 1))
    }
}
