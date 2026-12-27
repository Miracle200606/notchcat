import AppKit

/// Authentic handcrafted pixel-art kitten with multi-breed support, jewel-like layered eyes,
/// smooth continuous blinking, and joyful multi-heart combo petting reactions.
/// Single unified 24×21 rig rendered at canonical integer scale (`px = 4.0`, 96×84) and GPU-scaled
/// via `CALayer.transform`, with continuous `bodyReveal` (0 = head-only notch wing, 1 = full sitting cat).
final class CatView: NSView {
    var breed: CatBreed = CatBreed.saved {
        didSet {
            if breed != oldValue {
                needsDisplay = true
            }
        }
    }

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
    private var blinkStartedAt: TimeInterval = 0
    private var isBlinking = false
    private var blinkProgress: CGFloat = 0 // 0 = open, 1 = closed (smooth eyelid curtain!)
    private static let blinkDuration: TimeInterval = 0.17

    private var hopOffset: CGFloat = 0
    private var hopVelocity: CGFloat = 0

    // Expressive petting reaction state (supports rapid combo petting!)
    private struct FloatingHeart {
        var age: Double
        var duration: Double
        var baseX: Int
        var startY: CGFloat
        var swayAmp: CGFloat
        var swayFreq: Double
        var isSparkle: Bool
    }
    private var petBlushLife: CGFloat = 0
    private var petHappyEyesLife: CGFloat = 0
    private var petComboCount: Int = 0
    private var lastPetAt: TimeInterval = 0
    private var floatingHearts: [FloatingHeart] = []

    override var isFlipped: Bool { true } // Top-down pixel grid coordinates

    /// Mouse-transparent: `CatView` is positioned via `CALayer.transform`, so its unscaled `frame` at
    /// `(0, 0, 96, 84)` must NEVER intercept clicks meant for underlying card buttons or artwork.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func triggerPetReaction() {
        let now = ProcessInfo.processInfo.systemUptime
        if (now - lastPetAt) < 1.35 {
            petComboCount = min(petComboCount + 1, 5)
        } else {
            petComboCount = 1
        }
        lastPetAt = now

        petBlushLife = 1.0
        petHappyEyesLife = 0.95
        hopVelocity = min(1.25, 0.88 + CGFloat(petComboCount - 1) * 0.10)

        // Spawn staggered pixel hearts (+ extra forehead heart & gold sparkle on combo pets!)
        floatingHearts.append(FloatingHeart(age: 0.0, duration: 1.05, baseX: 20, startY: 4.0, swayAmp: 0.5, swayFreq: 5.5, isSparkle: false))
        floatingHearts.append(FloatingHeart(age: -0.14, duration: 1.00, baseX: 0, startY: 4.5, swayAmp: -0.5, swayFreq: 5.0, isSparkle: false))
        if petComboCount >= 2 {
            floatingHearts.append(FloatingHeart(age: -0.06, duration: 0.95, baseX: 10, startY: 2.5, swayAmp: 0.35, swayFreq: 6.2, isSparkle: false))
            floatingHearts.append(FloatingHeart(age: -0.22, duration: 0.85, baseX: 18, startY: 2.0, swayAmp: 0.4, swayFreq: 7.0, isSparkle: true))
        }
        if floatingHearts.count > 10 {
            floatingHearts.removeFirst(floatingHearts.count - 10)
        }
        needsDisplay = true
    }

    /// Gentle celebratory hop when switching breeds in the menu.
    func triggerBreedGreeting() {
        petBlushLife = 0.75
        petHappyEyesLife = 0.55
        hopVelocity = 0.90
        floatingHearts.append(FloatingHeart(age: 0.0, duration: 0.95, baseX: 20, startY: 3.5, swayAmp: 0.4, swayFreq: 5.0, isSparkle: true))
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

        // Smooth continuous blink curve (0 -> 1 -> 0 over 0.17s)
        let prevBlink = blinkProgress
        if !isBlinking && now >= nextBlinkAt && state != .done && state != .error && petHappyEyesLife <= 0 {
            isBlinking = true
            blinkStartedAt = now
        }
        if isBlinking {
            let elapsed = now - blinkStartedAt
            if elapsed >= Self.blinkDuration {
                isBlinking = false
                blinkProgress = 0
                nextBlinkAt = now + Double.random(in: 2.8...6.0)
            } else {
                let u = elapsed / Self.blinkDuration
                blinkProgress = CGFloat(sin(u * .pi))
            }
        } else {
            blinkProgress = 0
        }

        if hopVelocity != 0 || hopOffset != 0 {
            hopOffset += hopVelocity * CGFloat(clampedDt) * 1.4
            hopVelocity -= 4.8 * CGFloat(clampedDt)
            if hopOffset <= 0 {
                hopOffset = 0
                hopVelocity = hopVelocity < -0.25 ? -hopVelocity * 0.25 : 0
            }
        }

        if petBlushLife > 0 { petBlushLife = max(0, petBlushLife - CGFloat(clampedDt * 0.52)) }
        if petHappyEyesLife > 0 { petHappyEyesLife = max(0, petHappyEyesLife - CGFloat(clampedDt * 0.95)) }

        var hadHearts = !floatingHearts.isEmpty
        if hadHearts {
            for i in floatingHearts.indices {
                floatingHearts[i].age += clampedDt
            }
            floatingHearts.removeAll { $0.age >= $0.duration }
            if floatingHearts.isEmpty { hadHearts = true }
        }

        let moved = abs(gazeX - prevGX) > 0.001 || abs(gazeY - prevGY) > 0.001
        let blinked = abs(blinkProgress - prevBlink) > 0.001
        let hasLoopAnim = (state == .working || state == .thinking || state == .done)
            || isMusicPlaying
            || (bodyReveal > 0.25 && state != .idle)
        let active = moved || blinked || isBlinking || hopOffset > 0 || hopVelocity != 0
            || petBlushLife > 0 || petHappyEyesLife > 0 || hadHearts || hasLoopAnim
        if active {
            needsDisplay = true
        }
        return active
    }

    private static let propColors: [String: CGColor] = [
        "K": NSColor(calibratedRed: 0.26, green: 0.28, blue: 0.35, alpha: 1).cgColor,  // mini keyboard body
        "L": NSColor(calibratedRed: 0.64, green: 0.67, blue: 0.76, alpha: 1).cgColor,  // mini keyboard keycaps
        "C": NSColor(calibratedRed: 0.96, green: 0.93, blue: 1.00, alpha: 1).cgColor,  // crisp lavender-white highlight
        "T": NSColor(calibratedRed: 0.69, green: 0.54, blue: 1.00, alpha: 1).cgColor,  // vibrant lavender `?`
        "N": NSColor(calibratedWhite: 0.92, alpha: 1).cgColor,                         // monochrome crisp white pixel `♪`
        "Q": NSColor(calibratedWhite: 0.62, alpha: 1).cgColor,                         // monochrome silver note shade
        "E": NSColor(calibratedRed: 1.00, green: 1.00, blue: 1.00, alpha: 1).cgColor,  // pure white sclera / sparkle
    ]

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setAllowsAntialiasing(false)
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none

        let spec = breed.spec
        let grid = spec.grid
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
        let isPettingHappy = petHappyEyesLife > 0.05

        // Tail behind right side (wags rapidly when petted or working!)
        let tailAlpha = max(0, min(1, (reveal - 0.25) / 0.75))
        if tailAlpha > 0.01 {
            ctx.saveGState()
            ctx.setAlpha(tailAlpha)
            let tailSpeed: Double
            if isPettingHappy {
                tailSpeed = 7.5
            } else if state == .working {
                tailSpeed = 5.0
            } else if isMusicPlaying {
                tailSpeed = 3.8
            } else if state == .thinking {
                tailSpeed = 1.4
            } else {
                tailSpeed = 2.0
            }
            let tailFrame = Int(phase * tailSpeed) % 2
            let tailPts: [(Int, Int, Bool)] = tailFrame == 0
                ? [(18, 17, false), (19, 17, false), (20, 16, false), (21, 15, false), (21, 14, true), (20, 13, true)]
                : [(18, 17, false), (19, 16, false), (20, 15, false), (21, 14, false), (22, 13, true), (21, 12, true)]
            for (tx, ty, isTip) in tailPts {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: tx, y: ty, color: isTip ? spec.tailTip : spec.tailMain)
            }
            ctx.restoreGState()
        }

        // Cute ear twitch when thinking or happy ear wiggle when petted!
        let earTwitchRight = (state == .thinking && phase.truncatingRemainder(dividingBy: 2.6) > 2.42)
            || (isPettingHappy && Int(phase * 10.0) % 2 == 0)
        let earTwitchLeft = isPettingHappy && Int(phase * 10.0) % 2 == 1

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
                if earTwitchRight && ry == 1 && cx >= 15 && cx <= 18 { continue }
                if earTwitchLeft && ry == 1 && cx >= 3 && cx <= 6 { continue }

                if ch == "B" {
                    let blush = (petBlushLife > 0 || state == .done) ? spec.rosyBlush : spec.everydayBlush
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: cx, y: ry, color: blush)
                    continue
                }
                if let col = spec.furPalette[ch] {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: cx, y: ry, color: col)
                }
            }
            ctx.restoreGState()
        }

        // Extra wide rosy blush glow while being petted or celebrating `.done`!
        if petBlushLife > 0.1 || state == .done {
            let blushAlpha = state == .done ? 0.95 : min(1.0, petBlushLife * 1.15)
            ctx.saveGState()
            ctx.setAlpha(blushAlpha)
            for bx in [4, 5, 16, 17] {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: bx, y: 12, color: spec.rosyBlush)
            }
            ctx.restoreGState()
        }

        // Delicate 1-pixel cheek whisker tufts (cleanly clear of tail)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: 1, y: 11, color: spec.whisker)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: 1, y: 13, color: spec.whisker)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: 20, y: 11, color: spec.whisker)

        // Upgraded jewel-like 4×4 kawaii eyes (cols 5..8 & 13..16, rows 8..11)
        drawJewelEyes(ctx, ox: ox, oy: oy, px: px, spec: spec, reveal: reveal, isPettingHappy: isPettingHappy)

        // Cozy centered cat mouth directly under nose (cols 10..11)
        drawPixelMouth(ctx, ox: ox, oy: oy, px: px, spec: spec, noseLeftX: 10, y: 13, isPettingHappy: isPettingHappy)

        // Thinking raised chin-paw with breed-matched fur & toe-bean (expanded only)
        if state == .thinking && reveal > 0.30 && !isPettingHappy {
            let pawAlpha = max(0, min(1, (reveal - 0.30) / 0.55))
            ctx.saveGState()
            ctx.setAlpha(pawAlpha)
            let tap = Int(phase * 1.8) % 2 == 1 ? -1 : 0
            let pawPts: [(Int, Int, CGColor)] = [
                (7, 15 + tap, spec.pawMain), (8, 15 + tap, spec.pawMain),
                (6, 16 + tap, spec.pawMain), (7, 16 + tap, spec.toeBean), (8, 16 + tap, spec.pawMain), (9, 16 + tap, spec.pawMain),
                (6, 17 + tap, spec.pawShade), (7, 17 + tap, spec.pawShade), (8, 17 + tap, spec.pawShade),
            ]
            for (pxp, pyp, col) in pawPts {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: pxp, y: pyp, color: col)
            }
            ctx.restoreGState()
        }

        // Working pixel keyboard + breed-matched tapping paws (unfurls with body)
        let kbAlpha = max(0, min(1, (reveal - 0.35) / 0.65))
        if kbAlpha > 0.01 && state == .working {
            ctx.saveGState()
            ctx.setAlpha(kbAlpha)
            let kbY = 19
            for kx in 3...17 {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: kx, y: kbY, color: Self.propColors["K"]!)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: kx, y: kbY + 1, color: Self.propColors["K"]!)
            }
            for kx in stride(from: 4, through: 16, by: 2) {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: kx, y: kbY, color: Self.propColors["L"]!)
            }
            let alt = Int(phase * 6.0) % 2 == 0
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 6, y: alt ? 18 : 19, color: spec.pawMain)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 7, y: alt ? 18 : 19, color: spec.pawMain)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 13, y: alt ? 19 : 18, color: spec.pawMain)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 14, y: alt ? 19 : 18, color: spec.pawMain)
            ctx.restoreGState()
        }

        // Crisp pixel state props (hidden briefly while petting hearts occupy top-right to keep silhouette clean)
        if !isPettingHappy {
            if state == .thinking {
                let bobY = sin(phase * 3.0) > 0.15 ? 0 : 1
                let qColor = Self.propColors["T"]!
                let qHi = Self.propColors["C"]!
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
                let noteBob = sin(phase * 5.8) > 0.0 ? 0 : 1
                let noteCol = Self.propColors["N"]!
                let noteHi = Self.propColors["Q"]!
                let notePts: [(Int, Int)] = [
                    (21, 0 + noteBob), (22, 0 + noteBob), (23, 1 + noteBob),
                    (21, 1 + noteBob), (21, 2 + noteBob), (21, 3 + noteBob),
                    (20, 3 + noteBob), (20, 4 + noteBob), (21, 4 + noteBob),
                ]
                for (idx, pt) in notePts.enumerated() {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: pt.0, y: pt.1, color: idx == 0 ? noteHi : noteCol)
                }
            }
        }

        // Floating multi-heart & sparkle particles from petting / breed greeting!
        for h in floatingHearts where h.age >= 0 {
            let u = CGFloat(h.age / h.duration)
            let alpha = u < 0.15 ? (u / 0.15) : max(0, 1.0 - (u - 0.15) / 0.85)
            let rise = u * 4.2
            let sway = sin(h.age * h.swayFreq) * Double(h.swayAmp)
            let hx = max(0, min(21, Int((CGFloat(h.baseX) + CGFloat(sway)).rounded())))
            let hy = max(0, Int((h.startY - rise).rounded()))

            if h.isSparkle {
                let gold = NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.42, alpha: alpha).cgColor
                let pts = [(1, 0), (0, 1), (1, 1), (2, 1), (1, 2)]
                for (dx, dy) in pts {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: hx + dx, y: hy + dy, color: gold)
                }
            } else {
                let pink = NSColor(calibratedRed: 1.0, green: 0.45, blue: 0.64, alpha: alpha).cgColor
                let hi = NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.86, alpha: alpha).cgColor
                let shape = [(0, 0), (2, 0), (0, 1), (1, 1), (2, 1), (1, 2)]
                for (idx, pt) in shape.enumerated() {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: hx + pt.0, y: hy + pt.1, color: idx == 0 ? hi : pink)
                }
            }
        }

        ctx.restoreGState()
    }

    private func drawPixelMouth(
        _ ctx: CGContext,
        ox: CGFloat,
        oy: CGFloat,
        px: CGFloat,
        spec: CatBreed.VisualSpec,
        noseLeftX nl: Int,
        y: Int,
        isPettingHappy: Bool
    ) {
        let mouth = spec.mouth
        let pink = spec.tongue

        if state == .done || isPettingHappy {
            // Joyful open pink meow smile!
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 2, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 3, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 1, y: y + 1, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y + 1, color: pink)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y + 1, color: pink)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 2, y: y + 1, color: mouth)
            return
        }

        if state == .error {
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 2, y: y + 1, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 1, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y + 1, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 2, y: y + 1, color: mouth)
            return
        }

        // Classic cozy Neko-Atsume `ω` cat smile
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 2, y: y, color: mouth)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y, color: mouth)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y, color: mouth)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 3, y: y, color: mouth)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 1, y: y + 1, color: mouth)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 2, y: y + 1, color: mouth)
    }

    private func drawJewelEyes(
        _ ctx: CGContext,
        ox: CGFloat,
        oy: CGFloat,
        px: CGFloat,
        spec: CatBreed.VisualSpec,
        reveal: CGFloat,
        isPettingHappy: Bool
    ) {
        let eyes = [(x: 5, y: 8), (x: 13, y: 8)]
        let eyeWhite = Self.propColors["E"]!

        // Joyful `^ ^` smiling eyes on `.done` OR when being petted!
        if state == .done || isPettingHappy {
            for o in eyes {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x, y: o.y + 2, color: spec.eyeLine)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y + 1, color: spec.eyeLine)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y + 1, color: spec.eyeLine)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 3, y: o.y + 2, color: spec.eyeLine)
            }
            return
        }

        // Crisp `> <` startled eyes on `.error`
        if state == .error {
            for (idx, o) in eyes.enumerated() {
                if idx == 0 {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y + 1, color: spec.eyeLine)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y + 2, color: spec.eyeLine)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y + 3, color: spec.eyeLine)
                } else {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y + 1, color: spec.eyeLine)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y + 2, color: spec.eyeLine)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y + 3, color: spec.eyeLine)
                }
            }
            return
        }

        // Upgraded layered jewel eyes (breed-specific iris + warm crescent glow + glossy cat pupil + dual sparkles!)
        // Enable silky anti-aliasing ONLY for the rounded eye gems when expanded (`reveal > 0.25`) so the
        // fur stays crisp pixel art while the expanded eyes look rich, expressive, and alive!
        let smoothGems = reveal > 0.25
        let effectiveGazeX = gazeX
        let effectiveGazeY: CGFloat = state == .thinking ? min(1.0, gazeY + 0.30) : gazeY
        let excitedDilate: CGFloat = (state == .working || isMusicPlaying) ? 0.18 : 0.0

        ctx.saveGState()
        ctx.setAllowsAntialiasing(smoothGems)
        ctx.setShouldAntialias(smoothGems)

        for (idx, o) in eyes.enumerated() {
            let sx = ox + CGFloat(o.x) * px
            let sy = oy + CGFloat(o.y) * px
            let sw = 4.0 * px
            let sh = 4.0 * px

            // 1. Soft rounded white sclera
            let scleraRect = CGRect(x: sx, y: sy, width: sw, height: sh)
            let scleraRadius = smoothGems ? (px * 0.95) : (px * 0.5)
            ctx.setFillColor(eyeWhite)
            ctx.addPath(CGPath(roundedRect: scleraRect, cornerWidth: scleraRadius, cornerHeight: scleraRadius, transform: nil))
            ctx.fillPath()

            // 2. Breed-colored jewel iris gliding smoothly inside sclera (snapped to 0.5pt Retina pixel!)
            let iw = (3.1 * px).rounded()
            let ih = (3.3 * px).rounded()
            let maxOffX = (sw - iw) * 0.5
            let maxOffY = (sh - ih) * 0.5
            let ix = ((sx + maxOffX + effectiveGazeX * maxOffX) * 2.0).rounded() / 2.0
            let iy = ((sy + maxOffY - effectiveGazeY * maxOffY) * 2.0).rounded() / 2.0

            let irisRect = CGRect(x: ix, y: iy, width: iw, height: ih)
            let irisRadius = smoothGems ? (px * 1.15) : (px * 0.65)
            ctx.setFillColor(spec.iris)
            ctx.addPath(CGPath(roundedRect: irisRect, cornerWidth: irisRadius, cornerHeight: irisRadius, transform: nil))
            ctx.fillPath()

            // 3. Soft lower crescent glow inside iris
            let glowRect = CGRect(x: ix + px * 0.45, y: iy + ih - px * 0.80, width: iw - px * 0.90, height: px * 0.55)
            ctx.setFillColor(spec.irisLight)
            ctx.addPath(CGPath(roundedRect: glowRect, cornerWidth: px * 0.25, cornerHeight: px * 0.25, transform: nil))
            ctx.fillPath()

            // 4. Glossy dark feline oval pupil (slightly dilates when excited/working/vibing!)
            let pw = ((1.80 + excitedDilate) * px).rounded()
            let ph = ((2.25 + excitedDilate * 0.6) * px).rounded()
            let pxX = ((ix + (iw - pw) * 0.5 + effectiveGazeX * px * 0.22) * 2.0).rounded() / 2.0
            let pxY = ((iy + (ih - ph) * 0.5 - px * 0.08 - effectiveGazeY * px * 0.14) * 2.0).rounded() / 2.0
            let pupilRect = CGRect(x: pxX, y: pxY, width: pw, height: ph)
            let pupilRadius = smoothGems ? (pw * 0.46) : (px * 0.4)
            ctx.setFillColor(spec.pupil)
            ctx.addPath(CGPath(roundedRect: pupilRect, cornerWidth: pupilRadius, cornerHeight: pupilRadius, transform: nil))
            ctx.fillPath()

            // 5. Crisp dual catchlights locked rigidly to iris
            let hi1 = ((1.05 * px) * 2.0).rounded() / 2.0
            let hi2 = ((0.50 * px) * 2.0).rounded() / 2.0
            ctx.setFillColor(eyeWhite)
            let hi1Rect = CGRect(x: ix + px * 0.30, y: iy + px * 0.30, width: hi1, height: hi1)
            ctx.addPath(CGPath(roundedRect: hi1Rect, cornerWidth: hi1 * 0.35, cornerHeight: hi1 * 0.35, transform: nil))
            ctx.fillPath()
            ctx.fill(CGRect(x: ix + iw - hi2 - px * 0.45, y: iy + ih - hi2 - px * 0.65, width: hi2, height: hi2))

            // 6. Subtle cute outer eyelash flick in expanded card
            if smoothGems {
                let lashX = idx == 0 ? (sx - px * 0.45) : (sx + sw)
                ctx.setFillColor(spec.eyeLine)
                ctx.fill(CGRect(x: lashX, y: sy + px * 0.25, width: px * 0.45, height: px * 0.45))
            }

            // 7. Smooth continuous eyelid curtain when blinking!
            if blinkProgress > 0.02 {
                let lidH = ((sh * blinkProgress) * 2.0).rounded() / 2.0
                ctx.setFillColor(spec.lidColor)
                ctx.fill(CGRect(x: sx, y: sy, width: sw, height: lidH))
                let lashLineH = max(1.0, (px * 0.5).rounded())
                ctx.setFillColor(spec.eyeLine)
                ctx.fill(CGRect(x: sx, y: sy + lidH - lashLineH, width: sw, height: lashLineH))
            }
        }

        ctx.restoreGState()
    }

    private func drawPixel(_ ctx: CGContext, ox: CGFloat, oy: CGFloat, px: CGFloat, x: Int, y: Int, color: CGColor) {
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: ox + CGFloat(x) * px, y: oy + CGFloat(y) * px, width: px, height: px))
    }
}
