import Foundation

// 12.29 sheet drag (owner 2026-11-30: "trying to bring the menu back and swipe down introduces a ton of jitter and it's
// difficult to bring it back down out of the way").
//
// Cause in 12.0-12.28 (Sources/UI/MainSheet.swift): the sheet's DragGesture sat on the sheet's header and was measured
// in the header's LOCAL coordinate space (SwiftUI's default), while the header itself moves with the drag (the sheet
// grows from the bottom edge, the header is its top). Every sample therefore read "finger travel minus where the
// header was drawn last frame", so the drawn height flipped between about the full travel and about zero, frame after
// frame (SheetDragTests.testLocalSpaceFeedbackIsTheJitter reproduces it; SheetDragMeter counts it on the phone).
// The release velocity came from the same corrupted samples, so a flick down often snapped back up.
//
// 12.29: the gesture is measured in GLOBAL space, the drag only moves the sheet (a transform, no relayout of the list),
// the release projects the height with the finger's velocity (UIScrollView-style) and a small flick always moves one
// detent in its direction; a hard flick down closes it. The grabber tap toggles, a tap on the AR view closes it.
// Pure, Linux-tested (SheetDragTests).

public enum SheetDrag {
    /// Rubber band past the ends (the fraction of the finger's overshoot that is drawn).
    public static let rubber = 0.35
    /// At most this far below the collapsed height while pulling down (the bar never leaves the screen).
    public static let maxUnder = 56.0
    /// Release projection: where the sheet would coast to in this many seconds at the release velocity.
    public static let projectionS = 0.2
    /// A flick (pt/s): always moves at least one detent in its direction.
    public static let flick = 250.0
    /// A hard downward flick (pt/s) closes the sheet from anywhere.
    public static let hardFlick = 1400.0
    /// Below this travel (pt) a release is not a drag: the sheet stays where it was.
    public static let slop = 4.0

    /// The drawn height while the finger is down (`dy` > 0 = finger moved down), finger-locked between the collapsed
    /// and full heights, rubber-banded outside them.
    public static func height(base: Double, translation dy: Double, container h: Double) -> Double {
        let lo = SheetDetent.collapsed.height(container: h), hi = SheetDetent.full.height(container: h)
        let raw = base - dy
        if raw > hi { return hi + (raw - hi) * rubber }
        if raw < lo { return lo - min(maxUnder, (lo - raw) * rubber) }
        return raw
    }

    /// Where the sheet settles when the finger lifts at drawn height `height` with velocity `v` (pt/s, > 0 = down).
    public static func release(from start: SheetDetent, height: Double, translation dy: Double, velocity v: Double,
                               container h: Double) -> SheetDetent {
        if abs(dy) < slop && abs(v) < flick { return start }
        if v >= hardFlick { return .collapsed }
        let projected = height - v * projectionS
        let all = SheetDetent.allCases
        if v >= flick {                                       // down: the nearest detent BELOW where the sheet is now
            let below = all.filter { $0.height(container: h) < height - 1 }
            return nearest(projected, in: below, container: h) ?? .collapsed
        }
        if v <= -flick {                                      // up: the nearest detent ABOVE
            let above = all.filter { $0.height(container: h) > height + 1 }
            return nearest(projected, in: above, container: h) ?? .full
        }
        return nearest(projected, in: all, container: h) ?? start
    }

    /// The grabber's tap: closed opens to half, open closes.
    public static func grabberTap(_ d: SheetDetent) -> SheetDetent { d == .collapsed ? .half : .collapsed }

    static func nearest(_ y: Double, in ds: [SheetDetent], container h: Double) -> SheetDetent? {
        ds.min { abs($0.height(container: h) - y) < abs($1.height(container: h) - y) }
    }
}

/// The phone-side proof for the next device log: one `sheet_drag` event per drag with the samples, the longest gap
/// between samples (a hitch) and the jitter count `against` = samples where the drawn sheet moved AGAINST the finger
/// (finger down, sheet up or the reverse). A sheet that follows the finger has `against` 0.
public struct SheetDragMeter: Equatable {
    public private(set) var samples = 0
    public private(set) var against = 0
    public private(set) var maxGapMs = 0.0
    public private(set) var startT: Double?
    public private(set) var lastT: Double?
    private var lastH: Double?
    private var lastF: Double?
    /// A step smaller than this (pt) has no direction (sub-point noise).
    public static let deadband = 0.75

    public init() {}

    /// One gesture sample: time (s), the finger's global y (down = larger) and the drawn sheet height.
    public mutating func sample(t: Double, fingerY: Double, height: Double) {
        samples += 1
        if startT == nil { startT = t }
        if let lt = lastT { maxGapMs = max(maxGapMs, (t - lt) * 1000) }
        lastT = t
        if let f = lastF, let h = lastH {
            let df = fingerY - f, dh = height - h
            // finger down (df > 0) should lower the sheet (dh < 0): the same sign = the sheet moved against the finger
            if abs(df) >= Self.deadband, abs(dh) >= Self.deadband, (df > 0) == (dh > 0) { against += 1 }
        }
        lastF = fingerY
        lastH = height
    }

    public var durationMs: Double { ((lastT ?? 0) - (startT ?? 0)) * 1000 }
}

// MARK: commands reachable from the sheet's search + the Record quick action's menu

/// 12.29 (owner 2026-11-30: looked for Object scan and only saw Record): tools the search field finds by name, and the
/// Record quick action's long-press menu. One-tap Record stays exactly as it was.
public enum SheetCommand: String, CaseIterable, Equatable, Identifiable {
    case recordRoom, objectScan, rescanArea, cleanWalls, walk, scans, map, layers, sendLog, appSettings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .recordRoom: return "Record room"
        case .objectScan: return "Object scan (high-res)"
        case .rescanArea: return "Rescan an area"
        case .cleanWalls: return "Clean walls (room scan)"
        case .walk: return "Walk"
        case .scans: return "Scans"
        case .map: return "Map"
        case .layers: return "Layers"
        case .sendLog: return "Send log"
        case .appSettings: return "App settings"
        }
    }

    public var subtitle: String {
        switch self {
        case .recordRoom: return "Record video + depth of a room for the map"
        case .objectScan: return "One object in detail: a robot part, furniture"
        case .rescanArea: return "One careful scan becomes this room's map"
        case .cleanWalls: return "Apple RoomPlan walls and doors"
        case .walk: return "Find your position and stream to the shared map"
        case .scans: return "Your recordings and uploads"
        case .map: return "The house plan"
        case .layers: return "What the AR view draws"
        case .sendLog: return "Send this session's log to the server"
        case .appSettings: return "Server, camera, logs"
        }
    }

    public var symbol: String {
        switch self {
        case .recordRoom: return "record.circle"
        case .objectScan: return "cube.transparent"
        case .rescanArea: return "viewfinder"
        case .cleanWalls: return "square.split.bottomrightquarter"
        case .walk: return "figure.walk"
        case .scans: return "square.stack.3d.up"
        case .map: return "map"
        case .layers: return "square.3.layers.3d"
        case .sendLog: return "paperplane"
        case .appSettings: return "gearshape"
        }
    }

    /// Extra words people search for.
    var keywords: [String] {
        switch self {
        case .recordRoom: return ["capture", "video", "scan", "recording"]
        case .objectScan: return ["3d", "model", "lidar", "photo", "capture", "robot", "part", "highres", "hi-res", "detail"]
        case .rescanArea: return ["scan", "room", "area", "redo", "fix"]
        case .cleanWalls: return ["roomplan", "walls", "room", "scan", "doors"]
        case .walk: return ["live", "localize", "stream"]
        case .scans: return ["recordings", "uploads", "captures", "scan"]
        case .map: return ["plan", "floor", "house"]
        case .layers: return ["view", "overlay", "show", "hide"]
        case .sendLog: return ["log", "debug", "bug"]
        case .appSettings: return ["settings", "server", "camera", "preferences"]
        }
    }

    /// The Record quick action's long-press menu, in order (Record itself stays the one-tap primary action).
    public static let recordMenu: [SheetCommand] = [.recordRoom, .objectScan, .rescanArea, .cleanWalls]

    /// Commands whose title or keywords match every word of the query (word prefixes, case-insensitive); best first.
    public static func matching(_ query: String) -> [SheetCommand] {
        let q = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" }).map(String.init)
        guard !q.isEmpty else { return [] }
        var scored: [(SheetCommand, Int, Int)] = []
        for (i, c) in allCases.enumerated() {
            let titleWords = words(c.title)
            let all = titleWords + c.keywords
            var score = 0
            var ok = true
            for t in q {
                if titleWords.contains(where: { $0.hasPrefix(t) }) { score += 2 }
                else if all.contains(where: { $0.hasPrefix(t) }) { score += 1 }
                else { ok = false; break }
            }
            if ok { scored.append((c, score, i)) }
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }.map(\.0)
    }

    static func words(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" }).map(String.init)
    }
}

/// 12.29 the object-scan chooser's tips (owner 2026-11-30, about to scan the robot's base). Grounded in the server
/// build (services/snailsight/object_build.py: depth used to 1.8 m, confidence >= medium, 2.5 / 3 / 4 mm voxels by box
/// size) and the app's box limits (ObjectBox.minSide ... the UI sliders' 2 m).
public enum ObjectScanTips {
    public static let text = """
    Floor-standing things (a robot base): use Quick LiDAR. Sweep the floor round it first so the box sits on the floor, \
    and check the box holds the whole object and nothing else (up to 2 m a side; under 0.6 m gets the finest 2.5-3 mm detail).
    Walk all the way round slowly at 0.3-1.5 m (depth past 1.8 m is ignored): one low pass at wheel height, one high pass \
    looking down on the top. Even light, no direct sun; don't move the object while scanning (no turntable in LiDAR mode).
    Photo-quality: keep SnailSight open the whole time, through the build on the phone (a few minutes), until it says uploading.
    The result opens in the viewer's Objects page; with the robot tag it also goes to the robot page.
    """
}
