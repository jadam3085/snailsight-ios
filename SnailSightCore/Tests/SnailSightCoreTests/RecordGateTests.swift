import XCTest
@testable import SnailSightCore

/// 12.29 the recorder tracking gate (owner 11-30: Quick LiDAR "REC 0:00 · 0 fr" for 54 s while ARKit relocalized).
final class RecordGateTests: XCTestCase {
    /// The owner's object recording, replayed: 10 fps, relocalizing the whole 54 s. The HUD says NOT RECORDING with the
    /// Start fresh fix after 2 s; the Recorder kept 0 frames.
    func testOwnerObjectScanReplay() {
        var g = RecordTrackingGate()
        var shown: RecordGateStatus?
        for i in 0..<540 {
            let t = 1000 + Double(i) / 10
            XCTAssertFalse(g.frame(trackingCode: "limited:relocalizing", now: t))
            if i == 15 { XCTAssertNil(g.status(now: t), "not before 2 s") }
            shown = g.status(now: t)
        }
        XCTAssertEqual(shown?.reason, .relocalizing)
        XCTAssertEqual(shown?.frames, 0)
        XCTAssertEqual(shown?.seconds, 53)
        XCTAssertTrue(shown?.reason.startFresh == true)
        XCTAssertTrue(shown!.title.hasPrefix("NOT RECORDING · 0 fr"))
        XCTAssertEqual(g.kept, 0)
        XCTAssertEqual(g.dropped, 540)
        XCTAssertEqual(g.longestReason, .relocalizing)
        XCTAssertEqual(g.longestDropS, 53.9, accuracy: 0.01)
    }

    func testNormalFramesClearTheWarningAndCount() {
        var g = RecordTrackingGate()
        for i in 0..<30 { g.frame(trackingCode: "limited:excessiveMotion", now: Double(i) / 10) }
        XCTAssertEqual(g.status(now: 2.9)?.reason, .excessiveMotion)
        XCTAssertFalse(g.status(now: 2.9)!.reason.startFresh, "bad tracking is told, not reset")
        XCTAssertTrue(g.frame(trackingCode: "normal", now: 3.0))
        XCTAssertNil(g.status(now: 3.0))
        XCTAssertEqual(g.kept, 1)
        // a short blip (< 2 s) is never shown
        for i in 0..<15 { g.frame(trackingCode: "limited:initializing", now: 3.1 + Double(i) / 10) }
        XCTAssertNil(g.status(now: 4.5))
    }

    func testReasonsMapAndAreWorded() {
        XCTAssertNil(RecordDropReason(trackingCode: "normal"))
        XCTAssertEqual(RecordDropReason(trackingCode: "limited:relocalizing"), .relocalizing)
        XCTAssertEqual(RecordDropReason(trackingCode: "limited:insufficientFeatures"), .insufficientFeatures)
        XCTAssertEqual(RecordDropReason(trackingCode: "notAvailable"), .notAvailable)
        XCTAssertEqual(RecordDropReason(trackingCode: "limited:somethingNew"), .other)
        for r in [RecordDropReason.relocalizing, .initializing, .excessiveMotion, .insufficientFeatures, .notAvailable, .other] {
            XCTAssertFalse(r.text.isEmpty)
            XCTAssertEqual(r.startFresh, r == .relocalizing)
        }
    }

    func testWalkSaysRelocalizingIsNotStartingUp() {
        var s = WalkSession(now: 0, cause: "t")
        var i = WalkInputs(now: 5)
        i.arRunning = true; i.server = true; i.tracking = "limited:relocalizing"
        XCTAssertEqual(s.update(i).status.problem, WalkSession.relocalizingProblem)
        i.tracking = "limited:initializing"
        XCTAssertEqual(s.update(i).status.problem, "Tracking is starting: hold the phone steady")
    }

    func testPhotoScanLowLightHintPointsToQuickLidar() {
        XCTAssertTrue(PhotoScanHint.text(feedback: "environmentLowLight")!.contains("Quick LiDAR"))
        XCTAssertTrue(PhotoScanHint.text(feedback: "environmentTooDark")!.contains("Quick LiDAR"))
        XCTAssertNil(PhotoScanHint.text(feedback: "overCapturing"))
        XCTAssertTrue(PhotoScanHint.failure("Environment low light").contains("Quick LiDAR"))
        XCTAssertEqual(PhotoScanHint.failure("boom"), "Object Capture failed: boom")
    }
}
