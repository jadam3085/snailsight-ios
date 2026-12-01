import Foundation

// 12.29 recorder tracking gate (owner 2026-11-30: Quick LiDAR on the robot base showed "REC 0:00 · 0 fr · 0 MB · 10 fps"
// for 54 s and uploaded nothing usable). The Recorder keeps ONLY frames with ARKit tracking .normal (quality rule, kept).
// What was wrong is that the HUD still said REC while every frame was dropped, and nothing said why or how to fix it.
// This gate watches the same per-frame tracking code and tells the HUD, after `showAfterS` of continuous dropping:
//  - relocalizing = ARKit trying to return to its old world after a pause (Scans, Object Capture, background) or a
//    saved place's map: it may never finish where the phone is now, so the fix is one tap, Start fresh (a clean session);
//  - initializing / excessiveMotion / insufficientFeatures / notAvailable = genuinely bad tracking: say what to do.
// Pure, Linux-tested (RecordGateTests).

public enum RecordDropReason: String, Equatable {
    case relocalizing, initializing, excessiveMotion, insufficientFeatures, notAvailable, other

    /// From TrackingStatus.code ("normal" = nil: the frame is kept).
    public init?(trackingCode c: String) {
        switch c {
        case "normal": return nil
        case "notAvailable": self = .notAvailable
        case "limited:relocalizing": self = .relocalizing
        case "limited:initializing": self = .initializing
        case "limited:excessiveMotion": self = .excessiveMotion
        case "limited:insufficientFeatures": self = .insufficientFeatures
        default: self = .other
        }
    }

    /// Plain words for the HUD (what is wrong + what to do).
    public var text: String {
        switch self {
        case .relocalizing: return "tracking is trying to return to where it was before the pause"
        case .initializing: return "tracking is starting: hold the phone steady"
        case .excessiveMotion: return "moving too fast: slow down"
        case .insufficientFeatures: return "too dark or too plain: add light or aim at something with detail"
        case .notAvailable: return "no tracking: point the camera at the room"
        case .other: return "tracking is limited"
        }
    }

    /// Only relocalizing has a one-tap fix: a fresh tracking session (it never needs the old frame for an object scan;
    /// a walk that is not placed becomes a new area on the server).
    public var startFresh: Bool { self == .relocalizing }
}

public struct RecordGateStatus: Equatable {
    public var reason: RecordDropReason
    public var seconds: Int
    public var frames: Int                 // frames kept so far in this recording
    public var title: String { "NOT RECORDING · \(frames) fr · \(seconds) s" }
    public var detail: String { reason.text.prefix(1).uppercased() + reason.text.dropFirst() }
}

public struct RecordTrackingGate: Equatable {
    /// Dropping shorter than this is normal (the first second of a session, a quick shake) and is not shown.
    public static let showAfterS = 2.0
    public private(set) var droppingSince: Double?
    public private(set) var reason: RecordDropReason?
    public private(set) var kept = 0
    public private(set) var dropped = 0
    /// The longest continuous drop in this recording (s) and its reason, for the record_stop log.
    public private(set) var longestDropS = 0.0
    public private(set) var longestReason: RecordDropReason?

    public init() {}

    /// One AR frame while recording: true = the Recorder keeps it (the same rule as Recorder.process).
    @discardableResult
    public mutating func frame(trackingCode: String, now: Double) -> Bool {
        guard let r = RecordDropReason(trackingCode: trackingCode) else {
            kept += 1
            droppingSince = nil
            reason = nil
            return true
        }
        dropped += 1
        if droppingSince == nil { droppingSince = now }
        reason = r
        let d = now - (droppingSince ?? now)
        if d > longestDropS { longestDropS = d; longestReason = r }
        return false
    }

    /// What the HUD shows instead of REC (nil = recording normally).
    public func status(now: Double) -> RecordGateStatus? {
        guard let s = droppingSince, let r = reason, now - s >= Self.showAfterS else { return nil }
        return RecordGateStatus(reason: r, seconds: Int(now - s), frames: kept)
    }
}

/// 12.29 Apple Object Capture's feedback names in plain words with the fix (owner 11-30: Photo-quality refused in the dim
/// basement with "Environment low light"; Quick LiDAR does not need light to measure depth).
public enum PhotoScanHint {
    public static func text(feedback raw: String) -> String? {
        switch raw {
        case "environmentLowLight":
            return "Low light: turn on more lights, or use Quick LiDAR (it measures depth and works in dim light)"
        case "environmentTooDark":
            return "Too dark for Photo-quality: add light, or close and use Quick LiDAR instead"
        case "objectTooClose": return "Too close: step back"
        case "objectTooFar": return "Too far: move closer"
        case "movingTooFast": return "Moving too fast: slow down"
        case "outOfFieldOfView": return "Keep the object in the middle of the screen"
        default: return nil
        }
    }

    /// An Object Capture failure message: a light problem gets the same advice.
    public static func failure(_ message: String) -> String {
        let m = message.lowercased()
        if m.contains("light") || m.contains("dark") {
            return "Object Capture needs more light here. Add light, or use Quick LiDAR (works in dim light). (\(message))"
        }
        return "Object Capture failed: \(message)"
    }
}
