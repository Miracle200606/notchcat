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

        print("Total assertions: \(totalTests), Failed: \(failedTests)")
        exit(failedTests == 0 ? 0 : 1)
    }
}
