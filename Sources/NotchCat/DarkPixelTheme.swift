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

    // MARK: - Dark-Pixel Context Menu Primitives & Stepped Perimeter Shimmer

    static let menuSurface      = NSColor(calibratedWhite: 0.075, alpha: 0.988) // #131313
    static let menuBorder       = NSColor(calibratedWhite: 0.173, alpha: 1.0)   // #2C2C2C
    static let menuTopHi        = NSColor(calibratedWhite: 0.231, alpha: 1.0)   // #3B3B3B
    static let menuBottomLo     = NSColor(calibratedWhite: 0.035, alpha: 1.0)   // #090909
    static let menuOuterInk     = NSColor(calibratedWhite: 0.020, alpha: 1.0)   // #050505
    static let menuRivet        = NSColor(calibratedWhite: 0.275, alpha: 1.0)   // #464646
    static let menuHoverFill    = NSColor(calibratedWhite: 0.130, alpha: 1.0)   // #212121
    static let menuHoverTopHi   = NSColor(calibratedWhite: 0.220, alpha: 1.0)   // #383838
    static let menuHoverBotLo   = NSColor(calibratedWhite: 0.080, alpha: 1.0)   // #141414
    static let menuDividerHi    = NSColor(calibratedWhite: 0.137, alpha: 1.0)   // #232323
    static let menuDividerLo    = NSColor(calibratedWhite: 0.040, alpha: 1.0)   // #0A0A0A

    /// Ordered clockwise `1pt` pixel ring tracing the structural border of `drawMenuPanel`
    /// (inset 1pt inside the outer `#050505` silhouette). Starts at top-center (`x = width / 2`).
    static func perimeterPixels(width: Int, height: Int, pixelRadius: Int) -> [(x: Int, y: Int)] {
        guard width >= 10, height >= 10 else { return [] }
        let iw = width - 2
        let ih = height - 2
        let maxR = min(pixelRadius, min(iw, ih) / 2 - 2)
        let insets = cornerInsets(radius: max(0, maxR))
        func rowInset(_ rowFromEdge: Int) -> Int {
            rowFromEdge < insets.count ? insets[rowFromEdge] : 0
        }

        var ring: [(x: Int, y: Int)] = []
        ring.reserveCapacity((iw + ih) * 2)

        // 1. Top row (r = ih - 1, y = 1 + ih - 1): left -> right
        let topInset = rowInset(0)
        if iw - topInset * 2 > 0 {
            let yTop = ih
            for rx in topInset..<(iw - topInset) {
                ring.append((x: 1 + rx, y: yTop))
            }
        }

        // 2. Right side (r = ih - 2 down to 1): top -> bottom
        if ih >= 3 {
            for r in stride(from: ih - 2, through: 1, by: -1) {
                let dEdge = min(r, ih - 1 - r)
                let cur = rowInset(dEdge)
                let outerNeighbor = (r < ih / 2) ? rowInset(r - 1) : rowInset(ih - 1 - (r + 1))
                let bThick = max(1, outerNeighbor - cur)
                let xStart = 1 + iw - cur - bThick
                let xEnd = 1 + iw - 1 - cur
                guard xStart <= xEnd else { continue }
                let py = 1 + r
                if r >= ih / 2 {
                    for px in xStart...xEnd {
                        ring.append((x: px, y: py))
                    }
                } else {
                    for px in stride(from: xEnd, through: xStart, by: -1) {
                        ring.append((x: px, y: py))
                    }
                }
            }
        }

        // 3. Bottom row (r = 0, y = 1): right -> left
        let botInset = rowInset(0)
        if iw - botInset * 2 > 0 {
            for rx in stride(from: iw - 1 - botInset, through: botInset, by: -1) {
                ring.append((x: 1 + rx, y: 1))
            }
        }

        // 4. Left side (r = 1 up to ih - 2): bottom -> top
        if ih >= 3 {
            for r in 1..<(ih - 1) {
                let dEdge = min(r, ih - 1 - r)
                let cur = rowInset(dEdge)
                let outerNeighbor = (r < ih / 2) ? rowInset(r - 1) : rowInset(ih - 1 - (r + 1))
                let bThick = max(1, outerNeighbor - cur)
                let xStart = 1 + cur
                let xEnd = 1 + cur + bThick - 1
                guard xStart <= xEnd else { continue }
                let py = 1 + r
                if r < ih / 2 {
                    for px in stride(from: xEnd, through: xStart, by: -1) {
                        ring.append((x: px, y: py))
                    }
                } else {
                    for px in xStart...xEnd {
                        ring.append((x: px, y: py))
                    }
                }
            }
        }

        guard ring.count > 4 else { return ring }
        // Rotate clockwise ring so index 0 sits at top-center (x ≈ width / 2, y = height - 2)
        let targetX = width / 2
        let topY = ih
        if let startIdx = ring.enumerated().min(by: { lhs, rhs in
            let lPenalty = (lhs.element.y == topY ? 0 : 10_000) + abs(lhs.element.x - targetX)
            let rPenalty = (rhs.element.y == topY ? 0 : 10_000) + abs(rhs.element.x - targetX)
            return lPenalty < rPenalty
        })?.offset, startIdx > 0 {
            ring = Array(ring[startIdx...]) + Array(ring[..<startIdx])
        }
        return ring
    }

    /// Draws the unified Dark-Pixel context menu box with outer 1pt `#050505` stepped silhouette,
    /// `#2C2C2C` structural border, `#131313` carbon body, optional subtle rivets, and a crisp
    /// dual-comet `1pt` pixel border shimmer sweep (`shimmerProgress` in `0...1`).
    static func drawMenuPanel(
        in rect: NSRect,
        pixelRadius: Int = 6,
        shimmerProgress: CGFloat? = nil,
        showRivets: Bool = true,
        splitFromLeftEdge: Bool = false
    ) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let x = floor(rect.minX)
        let y = floor(rect.minY)
        let w = Int(floor(rect.width))
        let h = Int(floor(rect.height))
        guard w >= 10, h >= 10 else { return }

        // 1. Outer 1pt stepped ink silhouette (#050505) framing the floating panel against any wallpaper
        drawSteppedBox(
            in: NSRect(x: x, y: y, width: CGFloat(w), height: CGFloat(h)),
            pixelRadius: pixelRadius + 1,
            fill: menuOuterInk,
            border: menuOuterInk,
            topHighlight: menuOuterInk,
            bottomShade: menuOuterInk,
            showRivets: false
        )

        // 2. Inner carbon-black stepped menu body (#131313) + #2C2C2C structural border
        drawSteppedBox(
            in: NSRect(x: x + 1, y: y + 1, width: CGFloat(w - 2), height: CGFloat(h - 2)),
            pixelRadius: pixelRadius,
            fill: menuSurface,
            border: menuBorder,
            topHighlight: menuTopHi,
            bottomShade: menuBottomLo,
            rivetColor: menuRivet,
            showRivets: showRivets
        )

        // 3. Optional dual-comet 1pt pixel border shimmer sweep (zero anti-aliasing!)
        guard let rawProg = shimmerProgress, rawProg >= 0.0, rawProg <= 1.0 else { return }
        var ring = perimeterPixels(width: w, height: h, pixelRadius: pixelRadius)
        let n = ring.count
        guard n >= 16 else { return }

        if splitFromLeftEdge {
            // Submenu originates from upper-left anchor next to parent trigger row
            let anchorY = Int(Double(h) * 0.82)
            if let idx = ring.enumerated().min(by: { lhs, rhs in
                (lhs.element.x * 4 + abs(lhs.element.y - anchorY)) < (rhs.element.x * 4 + abs(rhs.element.y - anchorY))
            })?.offset, idx > 0 {
                ring = Array(ring[idx...]) + Array(ring[..<idx])
            }
        }

        let eased = 1.0 - pow(1.0 - Double(rawProg), 2.2)
        // Fade gracefully near convergence at bottom-center (t > 0.76)
        let masterFade: CGFloat = rawProg > 0.76 ? max(0, 1.0 - (rawProg - 0.76) / 0.24) : 1.0
        guard masterFade > 0.01 else { return }

        let half = n / 2
        let headDist = Int((eased * Double(half + 14)).rounded())
        let headLen = 4
        let tailLen = 22
        let coolSilver = NSColor(calibratedRed: 0.78, green: 0.84, blue: 0.90, alpha: 1.0)

        ctx.saveGState()
        ctx.setShouldAntialias(false)

        func paintComet(at ringIndex: Int, lag: Int) {
            let strength: CGFloat
            let tint: NSColor
            if lag < headLen {
                strength = 1.0 * masterFade
                tint = .white
            } else {
                let u = CGFloat(lag - headLen) / CGFloat(tailLen)
                strength = (1.0 - u) * (1.0 - u) * 0.82 * masterFade
                tint = coolSilver
            }
            guard strength > 0.02 else { return }
            let pt = ring[ringIndex]
            let col = menuBorder.blended(withFraction: min(1.0, strength), of: tint) ?? tint
            ctx.setFillColor(col.cgColor)
            ctx.fill(CGRect(x: x + CGFloat(pt.x), y: y + CGFloat(pt.y), width: 1, height: 1))
        }

        let minStep = max(0, headDist - (headLen + tailLen - 1))
        let maxStep = min(half, headDist)
        if minStep <= maxStep {
            for s in minStep...maxStep {
                let lag = headDist - s
                // Clockwise comet: index +s
                paintComet(at: s % n, lag: lag)
                // Counter-clockwise comet: index (n - s) % n
                let ccw = (n - (s % n)) % n
                if ccw != (s % n) {
                    paintComet(at: ccw, lag: lag)
                }
            }
        }

        ctx.restoreGState()
    }

    /// Draws a recessed 2-row dark-pixel groove divider for `PixelContextMenu`.
    static func drawMenuDivider(in rect: NSRect, withOrnament: Bool) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let x0 = floor(rect.minX) + 2
        let w = floor(rect.width) - 4
        guard w >= 12 else { return }
        let midY = floor(rect.midY)

        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.setFillColor(menuDividerLo.cgColor)
        ctx.fill(CGRect(x: x0, y: midY, width: w, height: 1))
        ctx.setFillColor(menuDividerHi.cgColor)
        ctx.fill(CGRect(x: x0, y: midY - 1, width: w, height: 1))

        if withOrnament && w >= 40 {
            let cx = floor(x0 + w / 2.0) - 1
            ctx.setFillColor(menuRivet.cgColor)
            ctx.fill(CGRect(x: cx, y: midY - 1, width: 2, height: 2))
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

    /// Left margin reserved inside the view so the first 10×10 orb's solid body starts at `originOffsetX`
    /// (`hudX + 0` in card coordinates) while outer glow halos on active states never clip.
    var originOffsetX: CGFloat = 3.0 {
        didSet {
            if originOffsetX != oldValue {
                needsDisplay = true
            }
        }
    }

    private var phase: Double = 0

    override var isOpaque: Bool { false }

    static func allowsOuterHalo(for state: CatSessionState) -> Bool {
        state != .idle
    }

    /// Advances traffic-light animation phase (called from panel's existing frame timer ONLY while expanded).
    func step(dt: TimeInterval) {
        phase += dt
        needsDisplay = true
    }

    /// Computes `(red, yellow, green)` lamp intensities in `0...1` for the current state & phase.
    /// Intuitive traffic-light mapping: Red = Stop/Idle (restrained ember standby breath, no harsh halo)
    /// or Error (rapid crimson warning flash), Yellow = Thinking, Green = Working / Done.
    func lampIntensities() -> (red: CGFloat, yellow: CGFloat, green: CGFloat) {
        switch state {
        case .idle:
            // Calm low-saturation dark-ruby standby breath in 0.26...0.42 (never green, never harsh neon red!)
            let breath = 0.34 + 0.08 * sin(phase * 1.4)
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
        let showOuterHalo = Self.allowsOuterHalo(for: state)

        let textCol: NSColor
        switch state {
        case .idle:     textCol = NSColor(calibratedWhite: 0.60, alpha: 1.0) // calm #9A9A9A
        case .thinking: textCol = NSColor(calibratedRed: 0.99, green: 0.86, blue: 0.46, alpha: 1.0)
        case .working:  textCol = NSColor(calibratedWhite: 0.95, alpha: 1.0)
        case .done:     textCol = NSColor(calibratedRed: 0.62, green: 0.96, blue: 0.76, alpha: 1.0)
        case .error:    textCol = NSColor(calibratedRed: 1.00, green: 0.58, blue: 0.60, alpha: 1.0)
        }

        ctx.saveGState()
        ctx.setShouldAntialias(false)

        let ox = floor(originOffsetX)
        let lampY = floor((bounds.height - 10) / 2.0)
        let redLitColor = state == .idle
            ? NSColor(calibratedRed: 0.82, green: 0.26, blue: 0.30, alpha: 1.0)
            : NSColor(calibratedRed: 1.00, green: 0.34, blue: 0.36, alpha: 1.0)
        let lampSpecs: [(x: CGFloat, intensity: CGFloat, deep: NSColor, lit: NSColor, hi: NSColor)] = [
            (
                x: ox + 0,
                intensity: rInt,
                deep: NSColor(calibratedRed: 0.72, green: 0.16, blue: 0.22, alpha: 1.0),
                lit:  redLitColor,
                hi:   NSColor(calibratedRed: 1.00, green: 0.74, blue: 0.74, alpha: 1.0)
            ),
            (
                x: ox + 14,
                intensity: yInt,
                deep: NSColor(calibratedRed: 0.82, green: 0.56, blue: 0.08, alpha: 1.0),
                lit:  NSColor(calibratedRed: 0.99, green: 0.79, blue: 0.22, alpha: 1.0),
                hi:   NSColor(calibratedRed: 1.00, green: 0.95, blue: 0.68, alpha: 1.0)
            ),
            (
                x: ox + 28,
                intensity: gInt,
                deep: NSColor(calibratedRed: 0.10, green: 0.62, blue: 0.34, alpha: 1.0),
                lit:  NSColor(calibratedRed: 0.24, green: 0.88, blue: 0.52, alpha: 1.0),
                hi:   NSColor(calibratedRed: 0.76, green: 1.00, blue: 0.86, alpha: 1.0)
            ),
        ]

        for lamp in lampSpecs {
            drawPixelOrb(
                ctx,
                x: lamp.x,
                y: lampY,
                intensity: lamp.intensity,
                deep: lamp.deep,
                lit: lamp.lit,
                hi: lamp.hi,
                allowOuterHalo: showOuterHalo
            )
        }

        ctx.restoreGState()

        let attr = NSAttributedString(string: state.label, attributes: [
            .font: PixelFont.ofSize(12),
            .foregroundColor: textCol,
        ])
        let sz = attr.size()
        let textX: CGFloat = ox + 44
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
        hi: NSColor,
        allowOuterHalo: Bool
    ) {
        let t = max(0, min(1, intensity))

        // Layered soft stepped pixel bloom directly onto pure #000000 when glowing on active states
        if allowOuterHalo && t > 0.12 {
            ctx.setFillColor(lit.withAlphaComponent(0.14 * t).cgColor)
            ctx.fill(CGRect(x: x + 1, y: y - 2, width: 8, height: 14))
            ctx.fill(CGRect(x: x - 2, y: y + 1, width: 14, height: 8))
            ctx.fill(CGRect(x: x - 1, y: y - 1, width: 12, height: 12))

            ctx.setFillColor(lit.withAlphaComponent(0.28 * t).cgColor)
            ctx.fill(CGRect(x: x + 1, y: y - 1, width: 8, height: 12))
            ctx.fill(CGRect(x: x - 1, y: y + 1, width: 12, height: 8))
            ctx.fill(CGRect(x: x, y: y, width: 10, height: 10))
        }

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

        // Crisp 2x1 glass catchlight sparkle
        let gleamAlpha: CGFloat = 0.20 + 0.74 * t
        ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: gleamAlpha).cgColor)
        ctx.fill(CGRect(x: x + 2, y: y + 7, width: 2, height: 1))
        ctx.fill(CGRect(x: x + 2, y: y + 6, width: 1, height: 1))
    }
}

/// Zero-padding custom pixel HUD Row 2 view whose crisp `4×7` pixel chevron (`▸`) starts flush at `x = 0`
/// (exact 1pt alignment with Row 1's first traffic-light orb and Row 3's quota window label), with a
/// smooth `0.16s` vertical pixel slide-crossfade when activity copy changes.
final class PixelActivityRowView: NSView {
    private static let transitionDuration: TimeInterval = 0.16

    private(set) var currentText: String = ""
    private var chevronColor: NSColor = DarkPixelTheme.textMuted
    private var textColor: NSColor = DarkPixelTheme.textSecondary

    private var outgoingText: String?
    private var outgoingChevronColor: NSColor = DarkPixelTheme.textMuted
    private var outgoingTextColor: NSColor = DarkPixelTheme.textSecondary
    private var transitionElapsed: TimeInterval = 0
    private var transitionActive = false
    private var hasContent = false

    var isAnimating: Bool {
        transitionActive
    }

    override var isOpaque: Bool { false }

    func setContent(
        text: String,
        chevronColor: NSColor,
        textColor: NSColor,
        animated: Bool,
        reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    ) {
        if hasContent && text == currentText && chevronColor == self.chevronColor && textColor == self.textColor {
            return
        }
        let textChanged = hasContent && (text != currentText)
        if textChanged && animated && !reduceMotion {
            outgoingText = currentText
            outgoingChevronColor = self.chevronColor
            outgoingTextColor = self.textColor
            transitionElapsed = 0
            transitionActive = true
        } else {
            outgoingText = nil
            transitionElapsed = 0
            transitionActive = false
        }
        currentText = text
        self.chevronColor = chevronColor
        self.textColor = textColor
        hasContent = true
        needsDisplay = true
    }

    func step(dt: TimeInterval) {
        guard transitionActive else { return }
        transitionElapsed += dt
        if transitionElapsed >= Self.transitionDuration {
            transitionActive = false
            transitionElapsed = 0
            outgoingText = nil
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        PixelFont.registerIfNeeded()

        if transitionActive, let outText = outgoingText {
            let t = CGFloat(min(1.0, max(0.0, transitionElapsed / Self.transitionDuration)))
            let eased = 1.0 - pow(1.0 - t, 3.0)
            let outShiftY = ((eased * 3.0) * 2.0).rounded() / 2.0
            let inShiftY = ((-3.0 * (1.0 - eased)) * 2.0).rounded() / 2.0
            drawRowContent(ctx, text: outText, chevCol: outgoingChevronColor, txtCol: outgoingTextColor, alpha: 1.0 - eased, shiftY: outShiftY)
            drawRowContent(ctx, text: currentText, chevCol: chevronColor, txtCol: textColor, alpha: eased, shiftY: inShiftY)
        } else {
            drawRowContent(ctx, text: currentText, chevCol: chevronColor, txtCol: textColor, alpha: 1.0, shiftY: 0)
        }
    }

    private func drawRowContent(
        _ ctx: CGContext,
        text: String,
        chevCol: NSColor,
        txtCol: NSColor,
        alpha: CGFloat,
        shiftY: CGFloat
    ) {
        guard alpha > 0.01 else { return }
        let h = floor(bounds.height)
        let w = floor(bounds.width)
        guard w >= 20, h >= 12 else { return }

        // 1. Crisp 4×7 integer pixel chevron `▸` flush at x = 0
        let chevY = floor((h - 7.0) / 2.0) + shiftY
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.setFillColor(chevCol.withAlphaComponent(chevCol.alphaComponent * alpha).cgColor)
        ctx.fill(CGRect(x: 0, y: chevY,     width: 1, height: 7))
        ctx.fill(CGRect(x: 1, y: chevY + 1, width: 1, height: 5))
        ctx.fill(CGRect(x: 2, y: chevY + 2, width: 1, height: 3))
        ctx.fill(CGRect(x: 3, y: chevY + 3, width: 1, height: 1))
        ctx.restoreGState()

        // 2. Single-line tail-truncated Fusion Pixel 12px caption at x = 9
        let pStyle = NSMutableParagraphStyle()
        pStyle.lineBreakMode = .byTruncatingTail
        let font = PixelFont.ofSize(12)
        let attr = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: txtCol.withAlphaComponent(txtCol.alphaComponent * alpha),
            .paragraphStyle: pStyle,
        ])
        let sz = attr.size()
        let textX: CGFloat = 9
        let textY = floor((h - sz.height) / 2.0) - 0.5 + shiftY
        attr.draw(in: NSRect(x: textX, y: textY, width: max(0, w - textX), height: ceil(sz.height) + 1))
    }
}
