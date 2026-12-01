import XCTest
@testable import SnailSightCore

/// 12.29 the sheet drag (owner 2026-11-30: "a ton of jitter … difficult to bring it back down out of the way").
final class SheetDragTests: XCTestCase {
    let h = 844.0       // iPhone 14/15/16 portrait container
    var collapsed: Double { SheetDetent.collapsed.height(container: h) }
    var half: Double { SheetDetent.half.height(container: h) }
    var full: Double { SheetDetent.full.height(container: h) }

    /// A real finger: 120 Hz touch samples, an ease-out swipe down of 230 pt in 0.35 s with a 0.6 pt tremor, then a 0.1 s hold.
    func finger() -> [Double] {
        let n = 42
        var f = (0...n).map { i -> Double in
            let u = Double(i) / Double(n)
            return 400 + 230 * (1 - (1 - u) * (1 - u)) + 0.6 * sin(Double(i) * 1.7)
        }
        let last = f[n]
        f += (1...12).map { last + 0.6 * sin(Double($0) * 2.3) }
        return f
    }

    /// The diagnosis, reproduced: 12.0–12.28 measured the drag in the header's LOCAL space, and the header moves with the
    /// drag (it is the top of a sheet that grows from the bottom). Each sample = finger travel − the offset drawn for the
    /// previous sample, so the sheet moves on alternate samples, jumps against the finger on tremor, and ends only about
    /// HALF way: a 230 pt swipe down from half drew 111 pt, the release snapped back UP to half ("difficult to bring it
    /// back down"). The same finger in GLOBAL space follows exactly and closes.
    func testLocalSpaceFeedbackIsTheJitter() {
        let f = finger()
        var legacy = SheetDragMeter(), fixed = SheetDragMeter()
        var lastDrawnOffset = 0.0                                     // header displacement (down = +) drawn last sample
        var legacyH = half, fixedH = half
        for (i, y) in f.enumerated() {
            let t = Double(i) / 120
            let travel = y - f[0]
            let localTranslation = travel - lastDrawnOffset           // local space: the header already moved
            legacyH = max(collapsed - 40, min(full, half - localTranslation))   // the 12.28 clamp
            legacy.sample(t: t, fingerY: y, height: legacyH)
            lastDrawnOffset = half - legacyH
            fixedH = SheetDrag.height(base: half, translation: travel, container: h)
            fixed.sample(t: t, fingerY: y, height: fixedH)
        }
        let travel = f.last! - f[0]
        XCTAssertGreaterThanOrEqual(legacy.against, 10, "local space: the sheet keeps jumping against the finger")
        XCTAssertEqual(fixed.against, 0, "global space: the sheet follows the finger")
        XCTAssertLessThan(half - legacyH, travel * 0.6, "local space: the sheet only went about half as far as the finger")
        XCTAssertEqual(half - fixedH, travel, accuracy: 0.001)
        XCTAssertEqual(SheetDetent.settle(height: legacyH, velocity: 0, container: h), .half, "12.28: snapped back up")
        XCTAssertEqual(SheetDrag.release(from: .half, height: fixedH, translation: travel, velocity: 0, container: h), .collapsed)
    }

    func testHeightFollowsTheFingerAndRubberBandsAtTheEnds() {
        XCTAssertEqual(SheetDrag.height(base: half, translation: 100, container: h), half - 100)
        XCTAssertEqual(SheetDrag.height(base: half, translation: -100, container: h), half + 100)
        // past full: a third of the overshoot
        XCTAssertEqual(SheetDrag.height(base: full, translation: -100, container: h), full + 35, accuracy: 0.001)
        // below collapsed: banded, never more than maxUnder below
        XCTAssertEqual(SheetDrag.height(base: collapsed, translation: 40, container: h), collapsed - 14, accuracy: 0.001)
        XCTAssertEqual(SheetDrag.height(base: collapsed, translation: 900, container: h), collapsed - SheetDrag.maxUnder)
        // monotonic in the finger everywhere (no reversals anywhere in the range)
        var last = Double.infinity
        for dy in stride(from: -400.0, through: 900, by: 5) {
            let y = SheetDrag.height(base: half, translation: dy, container: h)
            XCTAssertLessThanOrEqual(y, last)
            last = y
        }
    }

    func testSmallFlickDownClosesFromHalf() {
        // 30 pt down and a modest flick: closed (12.28 needed > 600 pt/s AND being within 40 pt of half)
        XCTAssertEqual(SheetDrag.release(from: .half, height: half - 30, translation: 30, velocity: 300, container: h), .collapsed)
        // slow drag most of the way down: nearest = collapsed
        XCTAssertEqual(SheetDrag.release(from: .half, height: collapsed + 60, translation: half - collapsed - 60, velocity: 20, container: h), .collapsed)
        // slow drag a little: stays at half
        XCTAssertEqual(SheetDrag.release(from: .half, height: half - 40, translation: 40, velocity: 10, container: h), .half)
    }

    func testFlicksMoveOneDetentInTheirDirectionHardDownCloses() {
        XCTAssertEqual(SheetDrag.release(from: .full, height: full - 20, translation: 20, velocity: 500, container: h), .half)
        XCTAssertEqual(SheetDrag.release(from: .full, height: full - 20, translation: 20, velocity: 1500, container: h), .collapsed)
        XCTAssertEqual(SheetDrag.release(from: .collapsed, height: collapsed + 20, translation: -20, velocity: -400, container: h), .half)
        XCTAssertEqual(SheetDrag.release(from: .half, height: half + 20, translation: -20, velocity: -400, container: h), .full)
        // dragged up past half, then flicked down: the detent below where it is now (half), not two steps
        XCTAssertEqual(SheetDrag.release(from: .half, height: half + 120, translation: -120, velocity: 400, container: h), .half)
        // a flick down at the bottom stays closed; a flick up at the top stays full
        XCTAssertEqual(SheetDrag.release(from: .collapsed, height: collapsed - 10, translation: 10, velocity: 800, container: h), .collapsed)
        XCTAssertEqual(SheetDrag.release(from: .full, height: full + 10, translation: -10, velocity: -800, container: h), .full)
    }

    func testTapIsNotADragAndGrabberToggles() {
        XCTAssertEqual(SheetDrag.release(from: .half, height: half - 2, translation: 2, velocity: 30, container: h), .half)
        XCTAssertEqual(SheetDrag.grabberTap(.collapsed), .half)
        XCTAssertEqual(SheetDrag.grabberTap(.half), .collapsed)
        XCTAssertEqual(SheetDrag.grabberTap(.full), .collapsed)
    }

    /// Every release lands on a detent consistent with the throw on every supported phone height.
    func testReleaseIsDirectionConsistentOnAllPhones() {
        for ch in [667.0, 736, 812, 844, 852, 896, 926, 932, 956] {
            for start in SheetDetent.allCases {
                let b = start.height(container: ch)
                for dy in stride(from: -300.0, through: 300, by: 25) {
                    let y = SheetDrag.height(base: b, translation: dy, container: ch)
                    for v in [-2000.0, -600, -260, 0, 260, 600, 2000] {
                        let to = SheetDrag.release(from: start, height: y, translation: dy, velocity: v, container: ch)
                        if v >= SheetDrag.flick { XCTAssertLessThan(to.height(container: ch), max(y, collapsed + 1), "\(ch) \(start) \(dy) \(v)") }
                        if v <= -SheetDrag.flick { XCTAssertGreaterThan(to.height(container: ch), min(y, SheetDetent.full.height(container: ch) - 1), "\(ch) \(start) \(dy) \(v)") }
                    }
                }
            }
        }
    }

    func testMeterCountsHitchesAndNothingForASmoothDrag() {
        var m = SheetDragMeter()
        for i in 0...20 { m.sample(t: Double(i) / 60 + (i > 10 ? 0.1 : 0), fingerY: 300 + Double(i) * 5, height: 500 - Double(i) * 5) }
        XCTAssertEqual(m.against, 0)
        XCTAssertEqual(m.samples, 21)
        XCTAssertEqual(m.maxGapMs, 116.7, accuracy: 0.5)
    }

    // MARK: Object scan reachable (owner looked for it and saw only Record)

    func testSearchFindsObjectScan() {
        XCTAssertEqual(SheetCommand.matching("object").first, .objectScan)
        XCTAssertEqual(SheetCommand.matching("Object scan").first, .objectScan)
        XCTAssertEqual(SheetCommand.matching("obj").first, .objectScan)
        XCTAssertTrue(SheetCommand.matching("scan").contains(.objectScan))
        XCTAssertTrue(SheetCommand.matching("scan").contains(.rescanArea))
        XCTAssertTrue(SheetCommand.matching("robot").contains(.objectScan))
        XCTAssertTrue(SheetCommand.matching("3d").contains(.objectScan))
        XCTAssertEqual(SheetCommand.matching("rescan").first, .rescanArea)
        XCTAssertEqual(SheetCommand.matching("log").first, .sendLog)
        XCTAssertTrue(SheetCommand.matching("").isEmpty)
        XCTAssertTrue(SheetCommand.matching("kitchen").isEmpty, "a room name shows no tools")
        XCTAssertTrue(SheetCommand.matching("dog").isEmpty)
    }

    func testRecordMenuHasObjectScanAndKeepsRecordFirst() {
        XCTAssertEqual(SheetCommand.recordMenu.first, .recordRoom)
        XCTAssertTrue(SheetCommand.recordMenu.contains(.objectScan))
        XCTAssertEqual(QuickAction.allCases.map(\.title), ["Walk", "Record", "Spawn", "Settings"], "one-tap row unchanged")
        for c in SheetCommand.allCases { XCTAssertFalse(c.subtitle.isEmpty); XCTAssertFalse(c.symbol.isEmpty) }
        XCTAssertTrue(ObjectScanTips.text.contains("0.3-1.5 m"))
    }

    // MARK: the empty walk (owner 11-30: "Walk done: 0 s · never locked · 0 keyframes" after a 0.93 s mis-tap)

    func testMisTapWalkIsAccidentalNoCard() {
        var s = WalkSession(now: 1000, cause: "quick_action")
        var i = WalkInputs(now: 1000.5)
        i.arRunning = true
        i.tracking = "limited:relocalizing"
        i.server = true
        _ = s.update(i)
        s.stopping()
        let sum = WalkSummary(s, now: 1000.93, queue: 0)
        XCTAssertTrue(sum.accidental)
        XCTAssertTrue(sum.empty)
        XCTAssertEqual(sum.problem, "Tracking is starting: hold the phone steady")
        XCTAssertEqual(WalkSummary.accidentalToast(stopCause: "owner_tap"), "Walk cancelled: nothing was captured")
        XCTAssertTrue(WalkSummary.accidentalToast(stopCause: "live_off:thermal").contains("Live map went off (thermal)"))
    }

    func testLongWalkThatSentNothingSaysWhy() {
        var s = WalkSession(now: 1000, cause: "quick_action")
        var i = WalkInputs(now: 1040)
        i.arRunning = true
        i.tracking = "limited:insufficientFeatures"
        i.server = true
        _ = s.update(i)
        s.stopping()
        let sum = WalkSummary(s, now: 1040, queue: 0)
        XCTAssertFalse(sum.accidental)
        XCTAssertEqual(sum.title, "Walk ended: nothing captured")
        XCTAssertTrue(sum.lines.contains { $0.hasPrefix("Nothing was sent to the server: Too dark") }, "\(sum.lines)")
        XCTAssertTrue(sum.next.hasPrefix("The map did not change."))
    }

    func testRealWalkKeepsTheOldCard() {
        var s = WalkSession(now: 1000, cause: "quick_action")
        var i = WalkInputs(now: 1060)
        i.arRunning = true
        i.tracking = "normal"
        i.server = true
        i.locked = true
        i.sent = 40
        i.acked = 38
        i.liveOnline = true
        _ = s.update(i)
        s.stopping()
        let sum = WalkSummary(s, now: 1060, queue: 0)
        XCTAssertFalse(sum.accidental)
        XCTAssertFalse(sum.empty)
        XCTAssertEqual(sum.title, "Walk done")
        XCTAssertTrue(sum.lines[1].hasPrefix("Keyframes: 40 sent"))
    }
}
