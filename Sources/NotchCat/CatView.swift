import AppKit

/// Authentic handcrafted pixel-art calico kitten (no anti-aliasing, no gradients, no AI-smooth blobs).
/// Single unified 24×21 rig rendered at canonical integer scale (`px = 4.0`, 96×84) and GPU-scaled
/// via `CALayer.transform`, with continuous `bodyReveal` (0 = head-only notch wing, 1 = full sitting cat).
final class CatView: NSView {
    var state: CatSessionState = .idle {
        didSet {
            if state != oldValue {
                if state == .done { hopVelocity = 1.0 }
                needsDisplay = true
            }
        }
    }

    /// 0.0 = compact head-only framing in the resting notch wing;
    /// 1.0 = full sitting body, paws, wagging tail, and state props.
    var bodyReveal: CGFloat = 0 {
        didSet {
            let clamped = max(0, min(1, bodyReveal))
            if clamped != bodyReveal { bodyReveal = clamped }
            if abs(bodyReveal - oldValue) > 0.001 {
                needsDisplay = true
            }
        }
    }

    var isMusicPlaying: Bool = false {
        didSet {
            if isMusicPlaying != oldValue {
                needsDisplay = true
            }
        }
    }

    // Continuous smoothed eye gaze in [-1, 1] (x right, y up)
    private(set) var gazeX: CGFloat = 0
    private(set) var gazeY: CGFloat = 0
    var targetGazeX: CGFloat = 0
    var targetGazeY: CGFloat = 0

    private var phase: Double = 0
    private var nextBlinkAt: TimeInterval = ProcessInfo.processInfo.systemUptime + Double.random(in: 2.5...5.5)
    private var blinkEndAt: TimeInterval = 0
    private var isBlinking = false
    private var hopOffset: CGFloat = 0
    private var hopVelocity: CGFloat = 0
    private var petBlushLife: CGFloat = 0
    private var heartLife: CGFloat = 0

    override var isFlipped: Bool { true } // Top-down pixel grid coordinates

    /// Mouse-transparent: `CatView` is positioned via `CALayer.transform`, so its unscaled `frame` at
    /// `(0, 0, 96, 84)` must NEVER intercept clicks meant for underlying card buttons or artwork.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func triggerPetReaction() {
        petBlushLife = 1.0
        heartLife = 1.0
        hopVelocity = 0.85
        needsDisplay = true
    }

    @discardableResult
    func step(dt: Double, now: TimeInterval) -> Bool {
        let clampedDt = min(max(dt, 0.001), 0.1)
        phase += clampedDt

        let speed = state == .working ? 16.0 : 12.0
        let k = CGFloat(1.0 - exp(-speed * clampedDt))
        let prevGX = gazeX
        let prevGY = gazeY
        gazeX += (targetGazeX - gazeX) * k
        gazeY += (targetGazeY - gazeY) * k
        if abs(targetGazeX - gazeX) < 0.003 { gazeX = targetGazeX }
        if abs(targetGazeY - gazeY) < 0.003 { gazeY = targetGazeY }

        if !isBlinking && now >= nextBlinkAt && state != .done && state != .error {
            isBlinking = true
            blinkEndAt = now + 0.14
        } else if isBlinking && now >= blinkEndAt {
            isBlinking = false
            nextBlinkAt = now + Double.random(in: 3.0...6.5)
        }

        if hopVelocity != 0 || hopOffset != 0 {
            hopOffset += hopVelocity * CGFloat(clampedDt) * 1.4
            hopVelocity -= 4.5 * CGFloat(clampedDt)
            if hopOffset <= 0 {
                hopOffset = 0
                hopVelocity = hopVelocity < -0.25 ? -hopVelocity * 0.25 : 0
            }
        }

        if petBlushLife > 0 { petBlushLife = max(0, petBlushLife - CGFloat(clampedDt * 0.55)) }
        if heartLife > 0 { heartLife = max(0, heartLife - CGFloat(clampedDt * 0.72)) }

        let moved = abs(gazeX - prevGX) > 0.001 || abs(gazeY - prevGY) > 0.001
        let hasLoopAnim = (state == .working || state == .thinking || state == .done)
            || isMusicPlaying
            || (bodyReveal > 0.25 && state != .idle)
        let active = moved || isBlinking || hopOffset > 0 || hopVelocity != 0
            || petBlushLife > 0 || heartLife > 0 || hasLoopAnim
        if active {
            needsDisplay = true
        }
        return active
    }

    private static let palette: [Character: CGColor] = [
        "O": NSColor(calibratedRed: 0.14, green: 0.11, blue: 0.165, alpha: 1).cgColor, // rich glossy espresso-plum eye
        "U": NSColor(calibratedRed: 0.28, green: 0.22, blue: 0.33, alpha: 1).cgColor,  // soft lower-eye plum sheen
        "M": NSColor(calibratedRed: 0.46, green: 0.31, blue: 0.275, alpha: 1).cgColor, // warm soft cocoa mouth
        "R": NSColor(calibratedRed: 0.93, green: 0.53, blue: 0.62, alpha: 1).cgColor,  // happy pink tongue
        "W": NSColor(calibratedRed: 0.976, green: 0.949, blue: 0.902, alpha: 1).cgColor, // warm creamy white fur
        "S": NSColor(calibratedRed: 0.87, green: 0.80, blue: 0.72, alpha: 1).cgColor,  // soft warm cream shadow
        "G": NSColor(calibratedRed: 0.94, green: 0.60, blue: 0.33, alpha: 1).cgColor,  // warm ginger-orange patch
        "D": NSColor(calibratedRed: 0.81, green: 0.45, blue: 0.20, alpha: 1).cgColor,  // deep caramel ginger accent
        "P": NSColor(calibratedRed: 0.965, green: 0.60, blue: 0.68, alpha: 1).cgColor, // sakura-pink nose / inner ear / toe-bean
        "E": NSColor(calibratedRed: 1.00, green: 1.00, blue: 1.00, alpha: 1).cgColor,  // crisp eye white / sparkle
        "B": NSColor(calibratedRed: 0.97, green: 0.65, blue: 0.70, alpha: 1).cgColor,  // rosy blush
        "H": NSColor(calibratedRed: 0.98, green: 0.79, blue: 0.80, alpha: 1).cgColor,  // soft everyday cheek blush
        "K": NSColor(calibratedRed: 0.26, green: 0.28, blue: 0.35, alpha: 1).cgColor,  // mini keyboard body
        "L": NSColor(calibratedRed: 0.64, green: 0.67, blue: 0.76, alpha: 1).cgColor,  // mini keyboard keycaps
        "C": NSColor(calibratedRed: 0.96, green: 0.93, blue: 1.00, alpha: 1).cgColor,  // crisp lavender-white highlight
        "T": NSColor(calibratedRed: 0.69, green: 0.54, blue: 1.00, alpha: 1).cgColor,  // vibrant lavender `?`
        "N": NSColor(calibratedWhite: 0.92, alpha: 1).cgColor,                         // monochrome crisp white pixel `♪`
        "Q": NSColor(calibratedWhite: 0.62, alpha: 1).cgColor,                         // monochrome silver note shade
    ]

    // Refined 24×21 plump kawaii calico-cream kitten:
    // - Closer, cuter eye spacing (cols 5..8 and 13..16, framing pink nose cols 10..11!)
    // - Sweeping ginger left ear + caramel right-ear tip + soft plump cheeks + clean 2-paw sitting loaf
    private static let catBody: [String] = [
        "........................", // 0  prop room
        "....GG..........WW......", // 1  ear tips
        "...GDDG........WPPW.....", // 2  outer/inner ears
        "...GPPGG......WPPGW.....", // 3  inner ear + ginger right accent
        "...GGGGGGWWWWWWWGWW.....", // 4  rounded crown
        "..GGGGGGGGWWWWWWWWWW....", // 5  calico bang sweep
        "..GGGWWWWGGWWWWWWWWW....", // 6  forehead tabby stripe
        "..GGWWWWWWWWWWWWWWWW....", // 7  upper face
        "..WWWWWWWWWWWWWWWWWW....", // 8  brow
        "..WWWWWWWWWWWWWWWWWW....", // 9  eyes top (drawn dynamically)
        "..WWWWWWWWWWWWWWWWWW....", // 10 eyes mid
        "..WWWWWWWWWWWWWWWWWW....", // 11 eyes bot
        "..WWWBWWWWPPWWWWBWWW....", // 12 nose & cozy cheeks
        "..SWWWWWWWWWWWWWWWWS....", // 13 plump cheeks + mouth
        "...SWWWWWWWWWWWWWWS.....", // 14 lower cheeks
        "....SSWWWWWWWWWWSS......", // 15 rounded chin
        ".....WWWWWWWWWWWW.......", // 16 chest
        "....SWWWWWWWWWWWWS......", // 17 cozy torso
        "....WWSSWWWWWWSSWW......", // 18 tucked paws crease
        "....WWWW......WWWW......", // 19 two clean rounded paws
        "........................", // 20 keyboard / margin
    ]

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setAllowsAntialiasing(false)
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none

        let grid = Self.catBody
        let cols = grid[0].count
        let rows = grid.count

        // Fixed canonical integer pixel scale (bounds = 96×84 => px = 4.0 exact, 8×8 Retina pixels per art pixel).
        let px = floor(min(bounds.width / CGFloat(cols), bounds.height / CGFloat(rows)))
        let drawW = CGFloat(cols) * px
        let drawH = CGFloat(rows) * px
        let ox = floor((bounds.width - drawW) / 2.0)
        let hopPixels = (hopOffset * 3.0).rounded()
        let oy = floor((bounds.height - drawH) / 2.0) - hopPixels * px

        let reveal = max(0, min(1, bodyReveal))

        // Tail behind right side (kept cleanly below row 12 so it never collides with right cheek whisker!)
        let tailAlpha = max(0, min(1, (reveal - 0.25) / 0.75))
        if tailAlpha > 0.01 {
            ctx.saveGState()
            ctx.setAlpha(tailAlpha)
            let tailSpeed = state == .working ? 5.0 : (isMusicPlaying ? 3.8 : (state == .thinking ? 1.4 : 2.0))
            let tailFrame = Int(phase * tailSpeed) % 2
            let tailPts: [(Int, Int, Character)] = tailFrame == 0
                ? [(18, 17, "G"), (19, 17, "G"), (20, 16, "G"), (21, 15, "G"), (21, 14, "D"), (20, 13, "D")]
                : [(18, 17, "G"), (19, 16, "G"), (20, 15, "G"), (21, 14, "G"), (22, 13, "D"), (21, 12, "D")]
            for (tx, ty, ch) in tailPts {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: tx, y: ty, color: Self.palette[ch]!)
            }
            ctx.restoreGState()
        }

        // Cute occasional right-ear twitch while thinking!
        let earTwitch = (state == .thinking) && (phase.truncatingRemainder(dividingBy: 2.6) > 2.42)

        // Draw unified pixel cat: head (rows 0..15) ALWAYS 100% opaque;
        // torso/paws (rows 16..19) unfurl smoothly row-by-row underneath the chin.
        let maxVisibleRow = 15.0 + 5.0 * reveal
        for (ry, row) in grid.enumerated() {
            let rowAlpha: CGFloat = ry <= 15 ? 1.0 : max(0, min(1, maxVisibleRow - CGFloat(ry) + 1.0))
            if rowAlpha <= 0.01 { continue }

            ctx.saveGState()
            if rowAlpha < 0.999 { ctx.setAlpha(rowAlpha) }
            for (cx, ch) in row.enumerated() {
                if ch == "." { continue }
                // Apply subtle 1-pixel right-ear twitch (cols 15..18, rows 1..2) when thinking
                if earTwitch && ry <= 2 && cx >= 15 && cx <= 18 {
                    if ry == 1 { continue }
                }
                if ch == "B" && petBlushLife <= 0 && state != .done {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: cx, y: ry, color: Self.palette["H"]!)
                    continue
                }
                if let col = Self.palette[ch] {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: cx, y: ry, color: col)
                }
            }
            ctx.restoreGState()
        }

        // Delicate 1-pixel cheek whisker tufts (cleanly clear of tail)
        let shadow = Self.palette["S"]!
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: 1, y: 11, color: shadow)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: 1, y: 13, color: shadow)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: 20, y: 11, color: shadow)

        // Glossy kawaii eyes (closer framing: cols 5..8 and 13..16, symmetric around nose cols 10..11!)
        drawPixelEyes(ctx, ox: ox, oy: oy, px: px, left: (x: 5, y: 9), right: (x: 13, y: 9))

        // Cozy centered cat mouth directly under pink nose (cols 10..11)
        drawPixelMouth(ctx, ox: ox, oy: oy, px: px, noseLeftX: 10, y: 13)

        // Thinking raised chin-paw with tiny pink toe-bean (gently taps while thinking, expanded only)
        if state == .thinking && reveal > 0.30 {
            let pawAlpha = max(0, min(1, (reveal - 0.30) / 0.55))
            ctx.saveGState()
            ctx.setAlpha(pawAlpha)
            let tap = Int(phase * 1.8) % 2 == 1 ? -1 : 0
            let pawPts: [(Int, Int, Character)] = [
                (7, 15 + tap, "W"), (8, 15 + tap, "W"),
                (6, 16 + tap, "W"), (7, 16 + tap, "P"), (8, 16 + tap, "W"), (9, 16 + tap, "W"),
                (6, 17 + tap, "S"), (7, 17 + tap, "S"), (8, 17 + tap, "S"),
            ]
            for (pxp, pyp, ch) in pawPts {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: pxp, y: pyp, color: Self.palette[ch]!)
            }
            ctx.restoreGState()
        }

        // Working pixel keyboard + tapping paws (unfurls with body)
        let kbAlpha = max(0, min(1, (reveal - 0.35) / 0.65))
        if kbAlpha > 0.01 && state == .working {
            ctx.saveGState()
            ctx.setAlpha(kbAlpha)
            let kbY = 19
            for kx in 3...17 {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: kx, y: kbY, color: Self.palette["K"]!)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: kx, y: kbY + 1, color: Self.palette["K"]!)
            }
            for kx in stride(from: 4, through: 16, by: 2) {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: kx, y: kbY, color: Self.palette["L"]!)
            }
            let alt = Int(phase * 6.0) % 2 == 0
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 6, y: alt ? 18 : 19, color: Self.palette["W"]!)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 7, y: alt ? 18 : 19, color: Self.palette["W"]!)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 13, y: alt ? 19 : 18, color: Self.palette["W"]!)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 14, y: alt ? 19 : 18, color: Self.palette["W"]!)
            ctx.restoreGState()
        }

        // Crisp pixel state props (clean gap from right ear, crisp at both 1.5x and 4x!)
        if state == .thinking {
            // Iconic floating lavender `?` gently bobbing up/down with a travelling white shimmer pixel!
            let bobY = sin(phase * 3.0) > 0.15 ? 0 : 1
            let qColor = Self.palette["T"]!
            let qHi = Self.palette["C"]!
            let qPts: [(Int, Int)] = [
                (20, 0 + bobY), (21, 0 + bobY), (22, 0 + bobY),
                (22, 1 + bobY),
                (21, 2 + bobY),
                (21, 4 + bobY),
            ]
            let shimmerIdx = Int(phase * 5.0) % qPts.count
            for (idx, pt) in qPts.enumerated() {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: pt.0, y: pt.1, color: idx == shimmerIdx ? qHi : qColor)
            }
        } else if state == .done {
            let gold = NSColor(calibratedRed: 1.0, green: 0.85, blue: 0.35, alpha: 1).cgColor
            if Int(phase * 4.0) % 2 == 0 {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 1, color: gold)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: 20, y: 2, color: gold)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 2, color: gold)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: 22, y: 2, color: gold)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 3, color: gold)
            } else {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 2, color: gold)
            }
        } else if state == .error {
            let red = NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.45, alpha: 1).cgColor
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 1, color: red)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 2, color: red)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 4, color: red)
        } else if isMusicPlaying {
            // Floating Apple-Music coral pixel note `♪` bobbing to the beat when music is playing!
            let noteBob = sin(phase * 5.8) > 0.0 ? 0 : 1
            let noteCol = Self.palette["N"]!
            let noteHi = Self.palette["Q"]!
            let notePts: [(Int, Int)] = [
                (21, 0 + noteBob), (22, 0 + noteBob), (23, 1 + noteBob),
                (21, 1 + noteBob), (21, 2 + noteBob), (21, 3 + noteBob),
                (20, 3 + noteBob), (20, 4 + noteBob), (21, 4 + noteBob),
            ]
            for (idx, pt) in notePts.enumerated() {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: pt.0, y: pt.1, color: idx == 0 ? noteHi : noteCol)
            }
        }

        // Petting pixel heart
        if heartLife > 0 {
            let rise = Int((1.0 - heartLife) * 4.0)
            let pink = NSColor(calibratedRed: 1.0, green: 0.48, blue: 0.64, alpha: heartLife).cgColor
            let hy = 3 - rise
            let shape = [(0,0),(2,0),(0,1),(1,1),(2,1),(1,2)]
            for (dx, dy) in shape {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: 20 + dx, y: hy + dy, color: pink)
            }
        }

        ctx.restoreGState()
    }

    private func drawPixelMouth(_ ctx: CGContext, ox: CGFloat, oy: CGFloat, px: CGFloat, noseLeftX nl: Int, y: Int) {
        let mouth = Self.palette["M"]!
        let pink = Self.palette["R"]!

        switch state {
        case .done:
            // Happy open pink meow
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 2, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 3, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 1, y: y + 1, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y + 1, color: pink)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y + 1, color: pink)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 2, y: y + 1, color: mouth)
        case .error:
            // Little wavy startled mouth
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 2, y: y + 1, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 1, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y + 1, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 2, y: y + 1, color: mouth)
        case .idle, .working, .thinking:
            // Cozy Neko-Atsume `ω` cat smile in warm cocoa (cute and friendly in thinking too — never sad or smudgy!)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 2, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 3, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 1, y: y + 1, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 2, y: y + 1, color: mouth)
        }
    }

    private func drawPixelEyes(_ ctx: CGContext, ox: CGFloat, oy: CGFloat, px: CGFloat, left: (x: Int, y: Int), right: (x: Int, y: Int)) {
        let dark = Self.palette["O"]!
        let sheen = Self.palette["U"]!
        let fur = Self.palette["W"]!
        let lidShadow = Self.palette["S"]!
        let eyeWhite = Self.palette["E"]!

        if state == .done {
            for o in [left, right] {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x, y: o.y + 1, color: dark)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y, color: dark)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y, color: dark)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 3, y: o.y + 1, color: dark)
            }
            return
        }

        if state == .error {
            for (idx, o) in [left, right].enumerated() {
                if idx == 0 {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y, color: dark)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y + 1, color: dark)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y + 2, color: dark)
                } else {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y, color: dark)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y + 1, color: dark)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y + 2, color: dark)
                }
            }
            return
        }

        if isBlinking {
            for o in [left, right] {
                for dx in 0..<4 {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + dx, y: o.y + 1, color: dark)
                }
            }
            return
        }

        if state == .thinking {
            // Adorable half-lidded thoughtful eyes that STILL smoothly track the mouse cursor!
            for o in [left, right] {
                // Soft warm upper eyelid crease
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y, color: lidShadow)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y, color: lidShadow)

                // Crisp 4×2 white eye window below lid
                let sx = ox + CGFloat(o.x) * px
                let sy = oy + CGFloat(o.y + 1) * px
                let sw = 4.0 * px
                let sh = 2.0 * px
                ctx.setFillColor(eyeWhite)
                ctx.fill(CGRect(x: sx, y: sy, width: sw, height: sh))

                // Glossy 2.75×2.0 pupil tracking cursor horizontally (with subtle vertical peek, snapped to 0.5pt!)
                let pw = (2.75 * px).rounded()
                let ph = (1.85 * px).rounded()
                let maxOffX = (sw - pw) * 0.5
                let maxOffY = max(0, (sh - ph) * 0.5)
                let pxX = ((sx + maxOffX + gazeX * maxOffX) * 2.0).rounded() / 2.0
                let pxY = ((sy + maxOffY - gazeY * maxOffY) * 2.0).rounded() / 2.0

                ctx.setFillColor(dark)
                ctx.fill(CGRect(x: pxX, y: pxY, width: pw, height: ph))

                // Locked sparkle pixel in top-left of pupil
                ctx.setFillColor(eyeWhite)
                ctx.fill(CGRect(x: pxX + 0.5, y: pxY + 0.5, width: px, height: px))
            }
            return
        }

        // Idle & Working: large glossy kawaii dark-plum eyes with rounded outer-top corner + smooth cursor gaze!
        for (idx, o) in [left, right].enumerated() {
            let sx = ox + CGFloat(o.x) * px
            let sy = oy + CGFloat(o.y) * px
            let sw = 4.0 * px
            let sh = 3.0 * px

            ctx.setFillColor(eyeWhite)
            ctx.fill(CGRect(x: sx, y: sy, width: sw, height: sh))

            // Glossy 2.75×2.75 dark iris gliding smoothly inside the 4×3 eye box (snapped to 0.5pt)
            let pw = (2.75 * px).rounded()
            let ph = (2.75 * px).rounded()
            let maxOffX = (sw - pw) * 0.5
            let maxOffY = (sh - ph) * 0.5
            let pxX = ((sx + maxOffX + gazeX * maxOffX) * 2.0).rounded() / 2.0
            let pxY = ((sy + maxOffY - gazeY * maxOffY) * 2.0).rounded() / 2.0

            ctx.setFillColor(dark)
            ctx.fill(CGRect(x: pxX, y: pxY, width: pw, height: ph))

            // Soft warm lower-right reflection inside iris
            let sheenSize = (0.75 * px).rounded()
            ctx.setFillColor(sheen)
            ctx.fill(CGRect(x: pxX + pw - sheenSize, y: pxY + ph - sheenSize, width: sheenSize, height: sheenSize))

            // Crisp bright top-left eye sparkle locked rigidly to pupil
            ctx.setFillColor(eyeWhite)
            ctx.fill(CGRect(x: pxX + 0.5, y: pxY + 0.5, width: px, height: px))

            // Softly round outer-top corner with cream fur so eyes look warm & oval, never boxy!
            if idx == 0 {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x, y: o.y, color: fur)
            } else {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 3, y: o.y, color: fur)
            }
        }
    }

    private func drawPixel(_ ctx: CGContext, ox: CGFloat, oy: CGFloat, px: CGFloat, x: Int, y: Int, color: CGColor) {
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: ox + CGFloat(x) * px, y: oy + CGFloat(y) * px, width: px, height: px))
    }
}
