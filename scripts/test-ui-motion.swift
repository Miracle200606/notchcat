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

        runTest("Task3.MenuRowWaterfallAndShimmerTimeline") {
            let r0 = PixelMenuContentView.rowRevealState(index: 0, elapsed: 0.02, reduceMotion: false)
            let r10 = PixelMenuContentView.rowRevealState(index: 10, elapsed: 0.02, reduceMotion: false)
            expect(r0.alpha > r10.alpha, "Row 0 must reveal ahead of row 10 at t=0.02s (\(r0.alpha) vs \(r10.alpha))")
            expect(r0.offsetY < r10.offsetY, "Row 0 must have settled further down than row 10 (\(r0.offsetY) vs \(r10.offsetY))")

            for i in 0..<20 {
                let mid = PixelMenuContentView.rowRevealState(index: i, elapsed: 0.08, reduceMotion: false)
                let rem = (mid.offsetY * 2.0).truncatingRemainder(dividingBy: 1.0)
                expect(abs(rem) < 0.0001 && mid.offsetY >= 0.0 && mid.offsetY <= 4.0, "offsetY must be 0.5pt-quantized in 0...4, got \(mid.offsetY)")
                let settled = PixelMenuContentView.rowRevealState(index: i, elapsed: 0.28, reduceMotion: false)
                expect(abs(settled.alpha - 1.0) < 0.001 && settled.offsetY == 0.0, "All rows must settle by 0.28s")
            }

            let rm = PixelMenuContentView.rowRevealState(index: 12, elapsed: 0.0, reduceMotion: true)
            expect(rm.alpha == 1.0 && rm.offsetY == 0.0, "Reduce motion must immediately reveal rows at full opacity and 0 offset")

            let entries: [PixelMenuEntry] = [
                .header(text: "NotchCat v1.3.5"),
                .divider,
                .action(id: "open", title: "打开 Antigravity", icon: .antigravity),
                .action(id: "q5", title: "5 小时额度 · 79%", icon: .star, checked: true),
                .volumeBar(percent: 70, isMuted: false, onToggleMute: {}, onChange: { _ in }),
            ]
            let mainContent = PixelMenuContentView(entries: entries, width: 236, isSubmenu: false)
            expect(mainContent.shimmerProgress == 0.0, "Main menu shimmer starts at 0.0")
            mainContent.advanceTimelineForTesting(dt: 0.21)
            expect((mainContent.shimmerProgress ?? -1) > 0.45 && (mainContent.shimmerProgress ?? 2) < 0.55, "Main menu shimmer ~0.5 at 0.21s")
            mainContent.advanceTimelineForTesting(dt: 0.25)
            expect(mainContent.shimmerProgress == nil, "Main menu shimmer finishes after 0.42s")

            let subContent = PixelMenuContentView(
                entries: [.breedOption(breed: .tuxedo, selected: true, handler: {})],
                width: 156,
                isSubmenu: true
            )
            subContent.advanceTimelineForTesting(dt: 0.34)
            expect(subContent.shimmerProgress == nil, "Submenu shimmer finishes after 0.32s")
        }

        runTest("Task3.OpenMenuUpdateEntriesDoesNotReplayEntranceCascade") {
            let entries1: [PixelMenuEntry] = [
                .header(text: "NotchCat v1.3.5"),
                .action(id: "q5", title: "5 小时额度 · 79%", icon: .star, checked: true),
                .action(id: "q7", title: "7 天额度 · 91%", icon: .star, checked: false),
                .volumeBar(percent: 70, isMuted: false, onToggleMute: {}, onChange: { _ in }),
            ]
            let view = PixelMenuContentView(entries: entries1, width: 236, isSubmenu: false)
            view.advanceTimelineForTesting(dt: 0.50)
            expect(view.shimmerProgress == nil, "Shimmer completed before live update")

            // Review Focus #4: live update while menu is open must NOT replay shimmer or cascade
            let entries2: [PixelMenuEntry] = [
                .header(text: "NotchCat v1.3.5"),
                .action(id: "q5", title: "5 小时额度 · 79%", icon: .star, checked: false),
                .action(id: "q7", title: "7 天额度 · 91%", icon: .star, checked: true),
                .volumeBar(percent: 80, isMuted: false, onToggleMute: {}, onChange: { _ in }),
            ]
            view.updateEntries(entries2)
            expect(view.shimmerProgress == nil, "updateEntries must not restart border shimmer")
        }

        runTest("Task3.MenuImmediateHitTestingDuringCascadeAndHeaderSplit") {
            // Review Focus #5: header splitting + frame-0 click hit-testing
            let s1 = PixelMenuContentView.splitHeaderText("NotchCat v1.3.5")
            expect(s1.title == "NotchCat" && s1.version == "v1.3.5", "Expected ('NotchCat', 'v1.3.5'), got \(s1)")
            let s2 = PixelMenuContentView.splitHeaderText("NotchCat")
            expect(s2.title == "NotchCat" && s2.version == nil, "Expected ('NotchCat', nil), got \(s2)")

            let entries: [PixelMenuEntry] = [
                .header(text: "NotchCat v1.3.5"),
                .divider,
                .action(id: "a1", title: "打开 Antigravity", icon: .antigravity),
                .action(id: "a2", title: "重置为空闲", icon: .reset),
            ]
            let view = PixelMenuContentView(entries: entries, width: 236, isSubmenu: false)
            // At t = 0.01s (cascade still shifting visual rows by +4pt), hit-testing must match final row indices!
            view.advanceTimelineForTesting(dt: 0.01)
            let h = view.preferredSize.height
            // Top pad = 8, header = 24, divider = 9 -> action a1 spans [h - 8 - 24 - 9 - 24, h - 8 - 24 - 9]
            let a1MidY = h - 8 - 24 - 9 - 12
            let a2MidY = a1MidY - 24
            expect(view.rowIndexAtPointForTesting(NSPoint(x: 80, y: a1MidY)) == 2, "Frame-0 hit test must resolve action row 2")
            expect(view.rowIndexAtPointForTesting(NSPoint(x: 80, y: a2MidY)) == 3, "Frame-0 hit test must resolve action row 3")
        }

        runTest("Task4.IdleElapsedSuppressionAndFormatting") {
            expect(NotchCatPanelController.idleElapsedText(for: .idle, interval: nil) == "", "Idle state must hide '--:--' completely")
            expect(NotchCatPanelController.idleElapsedText(for: .idle, interval: 42) == "", "Idle state must hide elapsed timer even if stale interval passed")
            expect(NotchCatPanelController.idleElapsedText(for: .thinking, interval: nil) == "--:--", "Active thinking without timestamp shows '--:--'")
            expect(NotchCatPanelController.idleElapsedText(for: .working, interval: 65) == "01:05", "Expected 01:05, got \(NotchCatPanelController.idleElapsedText(for: .working, interval: 65))")
            expect(NotchCatPanelController.idleElapsedText(for: .done, interval: 3661) == "1:01:01", "Expected 1:01:01")
        }

        runTest("Task4.ActivityRowCopyEliminatesIdleRedundancy") {
            let agyIdle = SessionSnapshot(activeSource: .antigravity, state: .idle, lastTool: nil, turnStartedAt: nil, lastTurnDuration: nil)
            let c1 = NotchCatPanelController.activityRowCopy(for: agyIdle)
            expect(c1.text == "Antigravity · 待命", "Expected 'Antigravity · 待命', got \(c1.text)")

            let codexIdle = SessionSnapshot(activeSource: .codex, state: .idle, lastTool: nil, turnStartedAt: nil, lastTurnDuration: nil)
            let c2 = NotchCatPanelController.activityRowCopy(for: codexIdle)
            expect(c2.text == "ChatGPT / Codex · 待命", "Expected 'ChatGPT / Codex · 待命', got \(c2.text)")

            let working = SessionSnapshot(activeSource: .antigravity, state: .working, lastTool: "default_api:edit_file", turnStartedAt: Date(), lastTurnDuration: nil)
            let c3 = NotchCatPanelController.activityRowCopy(for: working)
            expect(c3.text == "正在 编辑代码", "Expected '正在 编辑代码', got \(c3.text)")
        }

        // Helper to render an NSView at 1x into an RGBA NSBitmapImageRep and inspect pixel luminance
        func renderBitmap1x(_ view: NSView) -> NSBitmapImageRep? {
            let w = Int(ceil(view.bounds.width))
            let h = Int(ceil(view.bounds.height))
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
            ), let gctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = gctx
            view.draw(view.bounds)
            NSGraphicsContext.restoreGraphicsState()
            return rep
        }

        func pixelLuminance(_ rep: NSBitmapImageRep, viewX: Int, viewY: Int) -> Double {
            // NSBitmapImageRep colorAt(x:y:) uses top-down y (0 = top), whereas non-flipped NSView uses bottom-up y
            let bmpY = rep.pixelsHigh - 1 - viewY
            guard viewX >= 0, viewX < rep.pixelsWide, bmpY >= 0, bmpY < rep.pixelsHigh,
                  let c = rep.colorAt(x: viewX, y: bmpY)?.usingColorSpace(.sRGB) else { return 0 }
            return 0.2126 * Double(c.redComponent) + 0.7152 * Double(c.greenComponent) + 0.0722 * Double(c.blueComponent)
        }

        runTest("ReviewFix.UnhoveredOrFastClickDrawsWhiteFlashBand") {
            let entries: [PixelMenuEntry] = [
                .header(text: "NotchCat v1.3.5"),
                .divider,
                .action(id: "open", title: "打开 Antigravity", icon: .antigravity),
            ]
            let view = PixelMenuContentView(entries: entries, width: 236, isSubmenu: false)
            // Fast click at t = 0.04s WITHOUT prior mouseMoved hover!
            view.advanceTimelineForTesting(dt: 0.04)
            let h = view.preferredSize.height
            let rowMidY = h - 8 - 24 - 9 - 12
            if let ev = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: NSPoint(x: 90, y: rowMidY),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1.0
            ) {
                view.mouseDown(with: ev)
            }
            // Fast-forward to full opacity (or measure bright background relative to reveal alpha)
            view.advanceTimelineForTesting(dt: 0.25)
            guard let rep = renderBitmap1x(view) else {
                expect(false, "Failed to render bitmap")
                return
            }
            // Sample right-side blank background inside the clicked action row (x = 200, y = Int(rowMidY)):
            // must show the bright #F1F1F1 white flash keycap (luminance > 0.80), NOT #131313 carbon black!
            let bgLum = pixelLuminance(rep, viewX: 200, viewY: Int(rowMidY))
            expect(bgLum > 0.80, "Expected white click-flash keycap (>0.80) on unhovered/fast click, got \(bgLum)")
        }

        runTest("ReviewFix.CheckedIconHasCrispCheckmarkContrast") {
            let entries: [PixelMenuEntry] = [
                .action(id: "chk", title: "自动切换", icon: .star, checked: true),
            ]
            let view = PixelMenuContentView(entries: entries, width: 236, isSubmenu: false)
            view.advanceTimelineForTesting(dt: 0.50)
            guard let rep = renderBitmap1x(view) else {
                expect(false, "Failed to render bitmap")
                return
            }
            // Row 0 spans y = [8, 32], midY = 20; 7x7 .checkOn sits at x = 6 + 15 = 21..27, y = 16..22
            // Top border pixel (c=0, r=0 -> viewX=21, viewY=22) is '1' (checkmark/frame);
            // Upper-left interior (c=1, r=1 -> viewX=22, viewY=21) is '2' (interior fill).
            let strokeLum = pixelLuminance(rep, viewX: 21, viewY: 22)
            let interiorLum = pixelLuminance(rep, viewX: 22, viewY: 21)
            expect(strokeLum - interiorLum >= 0.35, "Expected crisp checkmark contrast (stroke - interior >= 0.35), got stroke=\(strokeLum), interior=\(interiorLum)")
        }

        runTest("ReviewFix.LargeActionIconCenteredWithCleanTextGap") {
            let entries: [PixelMenuEntry] = [
                .action(id: "open", title: "打开 Antigravity", icon: .antigravity),
            ]
            let view = PixelMenuContentView(entries: entries, width: 236, isSubmenu: false)
            view.advanceTimelineForTesting(dt: 0.50)
            guard let rep = renderBitmap1x(view) else {
                expect(false, "Failed to render bitmap")
                return
            }
            // Between the 11x11 .antigravity icon (ending at viewX <= 30) and action text (starting at viewX >= 35),
            // columns 31, 32, 33 must be clean dark background (< 0.15 luminance) across the entire row height!
            var maxGapLum = 0.0
            for gx in 31...33 {
                for gy in 10...30 {
                    maxGapLum = max(maxGapLum, pixelLuminance(rep, viewX: gx, viewY: gy))
                }
            }
            expect(maxGapLum < 0.15, "Expected >= 3px clean dark gap between 11x11 icon and text, got maxGapLum=\(maxGapLum)")
        }

        runTest("ReviewFix.ReduceMotionInitialRenderNotBlank") {
            let entries: [PixelMenuEntry] = [
                .header(text: "NotchCat v1.3.5"),
                .divider,
                .action(id: "open", title: "打开 Antigravity", icon: .antigravity),
                .volumeBar(percent: 70, isMuted: false, onToggleMute: {}, onChange: { _ in }),
            ]
            // Simulate frame-0 panel.displayIfNeeded() under Reduce Motion BEFORE any timer tick or hover!
            let view = PixelMenuContentView(entries: entries, width: 236, isSubmenu: false, reduceMotion: true)
            expect(view.shimmerProgress == nil, "Reduce motion must suppress border shimmer immediately from init")
            guard let rep = renderBitmap1x(view) else {
                expect(false, "Failed to render Reduce Motion menu bitmap")
                return
            }
            var maxInteriorLum = 0.0
            for y in 12..<Int(view.preferredSize.height - 12) {
                for x in 16..<220 {
                    maxInteriorLum = max(maxInteriorLum, pixelLuminance(rep, viewX: x, viewY: y))
                }
            }
            expect(maxInteriorLum > 0.85, "Reduce motion frame-0 render must draw bright menu text/icons immediately, got \(maxInteriorLum)")
        }

        print("Total assertions: \(totalTests), Failed: \(failedTests)")
        exit(failedTests == 0 ? 0 : 1)
    }
}
