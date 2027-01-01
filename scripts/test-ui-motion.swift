import AppKit
import Foundation

private var totalTests = 0
private var failedTests = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #file, line: Int = #line) {
    totalTests += 1
    if !condition() {
        failedTests += 1
        fputs("FAIL [\(file):\(line)]: \(message)\n", stderr)
    }
}

private func runTest(_ name: String, _ body: () throws -> Void) {
    let before = failedTests
    do {
        try body()
    } catch {
        failedTests += 1
        fputs("ERROR [\(name)]: \(error)\n", stderr)
    }
    if failedTests == before {
        print("PASS: \(name)")
    } else {
        print("FAIL: \(name)")
    }
}

@main
struct UIMotionTestRunner {
    static func main() {
        PixelFont.registerIfNeeded()

        runTest("Task1.Standard10BlockTrackNeverShiftsOnRefreshOrPercentWidth") {
            let font = PixelFont.ofSize(11)
            let samples = ["9%", "79%", "100%", "--%", "刷新中"]
            var layouts: [PixelQuotaBarView.TrackLayout] = []
            for text in samples {
                let isRef = (text == "刷新中")
                let baseW = ceil(("79%" as NSString).size(withAttributes: [.font: font]).width)
                let liveW = ceil((text as NSString).size(withAttributes: [.font: font]).width)
                let slotW = PixelQuotaBarView.effectiveRightSlotWidth(
                    blockCount: 10,
                    baseValueWidth: isRef ? baseW : liveW,
                    lockedRefreshRightSlotWidth: isRef ? 40 : nil,
                    isRefreshing: isRef
                )
                guard let layout = PixelQuotaBarView.computeTrackLayout(
                    totalWidth: 172,
                    blockCount: 10,
                    rightSlotWidth: slotW
                ) else {
                    expect(false, "Expected valid TrackLayout for \(text)")
                    return
                }
                layouts.append(layout)
            }
            let ref = layouts[0]
            expect(ref.barLeft == 24, "Expected barLeft == 24, got \(ref.barLeft)")
            expect(ref.barRight == 132, "Expected barRight == 132, got \(ref.barRight)")
            expect(ref.blockW == 9, "Expected blockW == 9, got \(ref.blockW)")
            expect(ref.gap == 2, "Expected gap == 2, got \(ref.gap)")
            expect(ref.startX == 24, "Expected startX == 24, got \(ref.startX)")
            expect(ref.totalBarW == 108, "Expected totalBarW == 108, got \(ref.totalBarW)")
            for (idx, l) in layouts.enumerated() {
                expect(l == ref, "Track shifted for sample \(samples[idx]): \(l) vs \(ref)")
            }
        }

        runTest("Task1.DailyFallbackLongValueLocksSlotAcrossRefresh") {
            let shortSlot = PixelQuotaBarView.effectiveRightSlotWidth(
                blockCount: 8,
                baseValueWidth: 22,
                lockedRefreshRightSlotWidth: nil,
                isRefreshing: false
            )
            let mediumSlot = PixelQuotaBarView.effectiveRightSlotWidth(
                blockCount: 8,
                baseValueWidth: 44,
                lockedRefreshRightSlotWidth: nil,
                isRefreshing: false
            )
            let refreshFromShort = PixelQuotaBarView.effectiveRightSlotWidth(
                blockCount: 8,
                baseValueWidth: 22,
                lockedRefreshRightSlotWidth: shortSlot,
                isRefreshing: true
            )
            expect(shortSlot == 54 && mediumSlot == 54 && refreshFromShort == 54, "Default 8-block rightSlotW stays locked at 54")

            guard let l0 = PixelQuotaBarView.computeTrackLayout(totalWidth: 172, blockCount: 8, rightSlotWidth: shortSlot),
                  let l1 = PixelQuotaBarView.computeTrackLayout(totalWidth: 172, blockCount: 8, rightSlotWidth: refreshFromShort) else {
                expect(false, "Expected valid 8-block layout")
                return
            }
            expect(l0.barLeft == 28 && l0 == l1, "8-block track must not shift on refresh")

            // Review Focus #1: unusually wide daily turn string ("128轮 59m", 58pt) locks rightSlotW across refresh
            let widePreRefresh = PixelQuotaBarView.effectiveRightSlotWidth(
                blockCount: 8,
                baseValueWidth: 58,
                lockedRefreshRightSlotWidth: nil,
                isRefreshing: false
            )
            let wideDuringRefresh = PixelQuotaBarView.effectiveRightSlotWidth(
                blockCount: 8,
                baseValueWidth: 58,
                lockedRefreshRightSlotWidth: widePreRefresh,
                isRefreshing: true
            )
            expect(widePreRefresh == 64 && wideDuringRefresh == 64, "Wide daily fallback rightSlotW must remain 64 during refresh")
        }

        runTest("Task1.QuotaPercentageRollAndNonNumericSnap") {
            let bar = PixelQuotaBarView(frame: NSRect(x: 0, y: 0, width: 172, height: 16))
            let dUnknown = AgentQuotaDisplay(badgeText: "CTX", valueText: "--%", fillRatio: 0, blockCount: 10, tone: .muted, tooltip: "")
            let d79 = AgentQuotaDisplay(badgeText: "5h", valueText: "79%", fillRatio: 0.79, blockCount: 10, tone: .ok, tooltip: "")
            let d95 = AgentQuotaDisplay(badgeText: "5h", valueText: "95%", fillRatio: 0.95, blockCount: 10, tone: .ok, tooltip: "")
            let dDaily = AgentQuotaDisplay(badgeText: "今日", valueText: "2轮 14m", fillRatio: 0.2, blockCount: 8, tone: .accent, tooltip: "")

            // Review Focus #2: "--%" -> "79%" must snap immediately, never roll from "0%"
            bar.applyDisplay(dUnknown, animated: false, reduceMotion: false)
            bar.applyDisplay(d79, animated: true, reduceMotion: false)
            expect(bar.renderedRightText == "79%", "Non-numeric '--%' -> '79%' must snap immediately, got \(bar.renderedRightText)")

            // Numeric "79%" -> "95%" rolls smoothly over 0.28s
            bar.applyDisplay(d95, animated: true, reduceMotion: false)
            expect(bar.isAnimating, "Expected percentage roll animation active")
            bar.stepAnim(dt: 0.10)
            let midPct = PixelQuotaBarView.parsePercentage(bar.renderedRightText) ?? -1
            expect(midPct > 79 && midPct < 95, "Expected intermediate rolled percentage in (79, 95), got \(bar.renderedRightText)")
            expect(bar.renderedFillRatio > 0.79 && bar.renderedFillRatio < 0.95, "Expected intermediate fill ratio")

            // Step past 0.28s roll + 0.20s frontier flash
            bar.stepAnim(dt: 0.50)
            expect(bar.renderedRightText == "95%", "Expected settled '95%', got \(bar.renderedRightText)")
            expect(abs(bar.renderedFillRatio - 0.95) < 0.001, "Expected settled fill ratio 0.95")
            expect(!bar.isAnimating, "Expected animation complete after settling")

            // "95%" -> "2轮 14m" snaps cleanly without formatting as "%"
            bar.applyDisplay(dDaily, animated: true, reduceMotion: false)
            expect(bar.renderedRightText == "2轮 14m", "Numeric -> daily fallback must snap cleanly, got \(bar.renderedRightText)")
        }

        runTest("Task2.MenuPerimeterHandlesDegenerateAndStandardSizes") {
            expect(DarkPixelTheme.perimeterPixels(width: 4, height: 4, pixelRadius: 6).isEmpty, "Degenerate 4x4 rect must return empty perimeter")
            let ring = DarkPixelTheme.perimeterPixels(width: 236, height: 320, pixelRadius: 6)
            expect(ring.count > 900, "Expected full perimeter pixel count > 900, got \(ring.count)")
            let unique = Set(ring.map { "\($0.x),\($0.y)" })
            expect(unique.count == ring.count, "Perimeter ring must have zero duplicate pixels (\(unique.count) vs \(ring.count))")
            var allConnected = true
            for i in 0..<ring.count {
                let a = ring[i]
                let b = ring[(i + 1) % ring.count]
                if max(abs(a.x - b.x), abs(a.y - b.y)) > 2 {
                    allConnected = false
                    break
                }
            }
            expect(allConnected, "Every consecutive perimeter pixel pair (including wrap) must have Chebyshev distance <= 2")

            // Offscreen bitmap verification across out-of-range, active, nil shimmerProgress, and tiny rect
            if let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 240, pixelsHigh: 220,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
            ), let gctx = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = gctx
                for prog in [nil, CGFloat(-0.2), CGFloat(0.0), CGFloat(0.5), CGFloat(1.4)] {
                    DarkPixelTheme.drawMenuPanel(
                        in: NSRect(x: 0, y: 0, width: 236, height: 210),
                        pixelRadius: 6,
                        shimmerProgress: prog,
                        showRivets: true,
                        splitFromLeftEdge: false
                    )
                }
                DarkPixelTheme.drawMenuPanel(
                    in: NSRect(x: 0, y: 0, width: 4, height: 4),
                    pixelRadius: 6,
                    shimmerProgress: 0.5,
                    showRivets: true,
                    splitFromLeftEdge: true
                )
                DarkPixelTheme.drawMenuDivider(in: NSRect(x: 6, y: 50, width: 224, height: 9), withOrnament: true)
                NSGraphicsContext.restoreGraphicsState()
            }
        }

        runTest("Task2.IdleTrafficLightTonedDownWithoutGreenOrHalo") {
            let tl = PixelTrafficLightView(frame: NSRect(x: 0, y: 0, width: 122, height: 20))
            expect(tl.originOffsetX == 3.0, "Expected default originOffsetX == 3.0")
            tl.state = .idle
            for _ in 0..<20 {
                let (r, y, g) = tl.lampIntensities()
                expect(y == 0 && g == 0, "Idle lamp must never light yellow or green")
                expect(r >= 0.25 && r <= 0.43, "Idle red breath must stay restrained in 0.25...0.43, got \(r)")
                tl.step(dt: 0.25)
            }
            expect(!PixelTrafficLightView.allowsOuterHalo(for: .idle), "Idle state must suppress outer 14x14 neon halo")
            expect(PixelTrafficLightView.allowsOuterHalo(for: .thinking), "Thinking state keeps outer halo")
            expect(PixelTrafficLightView.allowsOuterHalo(for: .working), "Working state keeps outer halo")
            expect(PixelTrafficLightView.allowsOuterHalo(for: .error), "Error state keeps outer halo")

            tl.state = .error
            var maxErr: CGFloat = 0
            for _ in 0..<12 {
                maxErr = max(maxErr, tl.lampIntensities().red)
                tl.step(dt: 0.1)
            }
            expect(maxErr >= 0.99, "Error red flash must still reach full warning intensity")
        }

        runTest("Task2.PixelActivityRowViewTransitionAndSnap") {
            let row = PixelActivityRowView(frame: NSRect(x: 0, y: 0, width: 172, height: 18))
            row.setContent(text: "Antigravity · 待命", chevronColor: .gray, textColor: .lightGray, animated: false, reduceMotion: false)
            expect(row.currentText == "Antigravity · 待命" && !row.isAnimating, "Initial snap must not animate")

            row.setContent(text: "正在 阅读文件", chevronColor: .cyan, textColor: .white, animated: true, reduceMotion: false)
            expect(row.currentText == "正在 阅读文件" && row.isAnimating, "Animated text change must start transition")
            row.step(dt: 0.20)
            expect(!row.isAnimating, "Activity row transition must finish within 0.20s")

            row.setContent(text: "完成 编辑代码", chevronColor: .green, textColor: .white, animated: true, reduceMotion: true)
            expect(row.currentText == "完成 编辑代码" && !row.isAnimating, "Reduce motion must skip transition")
        }

        print("Total assertions: \(totalTests), Failed: \(failedTests)")
        exit(failedTests == 0 ? 0 : 1)
    }
}
