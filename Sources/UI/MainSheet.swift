// SnailSight 12.0 (owner-approved concept C, 2026-10-18): ONE pull-up sheet over a clean AR view.
//  - collapsed: search + the four quick actions (Walk · Record · Spawn · Settings; 12.19: Room scan moved to
//    Mapping ▸ Clean walls, it is an optional RoomPlan step, not an everyday mode)
//  - half / full: a sticky chip row (12.19, owner 2026-10-30) picks ONE category: Near (bodies, robot / drones, cameras,
//    agents, nearest first + Places) · View · Mapping · Sim · Device. Every tool of the 9.8–11.3 More menu lives in exactly
//    one category (SnailSightCore.SheetCategory / SheetSection, partition tested); typing in search shows Near + Tools.
// 12.29 drag (owner 2026-11-30: "a ton of jitter … difficult to bring it back down out of the way"; SnailSightCore
// SheetDrag has the diagnosis): the drag is measured in GLOBAL space (12.0–12.28 measured it in the header's own space
// while the header moved with it = a feedback loop), it only moves the sheet (an offset over a fixed full-height layout:
// no list relayout per frame), the release projects with the finger's velocity (a small flick down = one detent down,
// a hard one closes), the grabber tap toggles, a tap on the camera view or a pull past the list's top closes it, and the
// quick actions ignore the tap that ends a drag. Each drag logs `sheet_drag` (samples, against = jitter, max gap).
import SwiftUI
import SnailSightCore
import os

/// Per-drag counters that must not redraw anything (a class held in @State).
private final class SheetDragProbe {
    var meter = SheetDragMeter()
    var publishes = 0
    var from: SheetDetent = .collapsed
    var signpost: OSSignpostIntervalState?
    static let signposter = OSSignposter(subsystem: "app.snailsight", category: "sheet")
}

struct MainSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var drag: CGFloat = 0
    @State private var dragging = false
    @State private var dragBase: Double = 0
    @State private var probe = SheetDragProbe()
    @FocusState private var searching: Bool

    /// Extra layout height above the full detent so the rubber band never shows a gap under the sheet.
    private static let overshoot = 60.0
    static let settle = Animation.spring(response: 0.32, dampingFraction: 0.86)

    var body: some View {
        GeometryReader { geo in
            let h = Double(geo.size.height)
            let layoutH = SheetDetent.full.height(container: h) + Self.overshoot
            let base = model.sheetDetent.height(container: h)
            let shown = dragging ? min(layoutH, SheetDrag.height(base: dragBase, translation: Double(drag), container: h)) : base
            VStack(spacing: 0) {
                header(container: h, base: base)
                if model.sheetDetent != .collapsed || dragging {
                    // the list is laid out once at the full height; its bottom margin keeps the last rows reachable at half
                    SheetContent(searching: $searching, bottomMargin: CGFloat(layoutH - base), frozen: dragging,
                                 onPullClose: { model.collapseSheet(cause: "pull_down") })
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .frame(width: geo.size.width, height: CGFloat(layoutH), alignment: .top)
            .background(.regularMaterial, in: UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
            .overlay(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22).stroke(.white.opacity(0.08)))
            .offset(y: CGFloat(layoutH - shown))                       // the drag moves the sheet; nothing re-lays out
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
            .animation(Self.settle, value: model.sheetDetent)
        }
        .ignoresSafeArea(edges: .bottom)
        .onReceive(model.objectWillChange) { _ in if dragging { probe.publishes += 1 } }
        .onChange(of: searching) { _, s in if s && model.sheetDetent == .collapsed { model.sheetDetent = .half } }
        .onChange(of: model.sheetDetent) { _, d in
            if d == .collapsed { searching = false }
            model.log.event("sheet", ["detent": .int(d.rawValue)])
        }
    }

    private func header(container h: Double, base: Double) -> some View {
        VStack(spacing: 10) {
            Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 40, height: 5)
                .frame(width: 120, height: 19, alignment: .bottom)               // 12.29: a real tap target
                .contentShape(Rectangle())
                .onTapGesture { grabberTap() }
                .accessibilityLabel("Sheet")
                .accessibilityHint("Tap to open or close, swipe up for more, down to close")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { grabberTap() }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a room, animal, camera, tool…", text: $model.sheetQuery)
                    .focused($searching)
                    .submitLabel(.search)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if !model.sheetQuery.isEmpty {
                    Button { model.sheetQuery = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .frame(width: 44, height: 44)
                        .accessibilityLabel("Clear search")
                } else {
                    ViewPresetMenu()                                    // 12.4 quick chip: Camera + animals / Full world
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            QuickActionsRow(walker: model.walker)
            if model.sheetDetent != .collapsed || dragging { CategoryChips() }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .gesture(
            // 12.29: GLOBAL space. The header moves with the drag, so its local space fed each frame's offset back into
            // the next sample (12.0–12.28 jitter, SheetDrag).
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { v in
                    if !dragging { begin(base: base) }
                    var t = Transaction()
                    t.disablesAnimations = true                         // the sheet follows the finger, no retargeting
                    withTransaction(t) { drag = v.translation.height }
                    probe.meter.sample(t: v.time.timeIntervalSinceReferenceDate, fingerY: Double(v.location.y),
                                       height: SheetDrag.height(base: dragBase, translation: Double(v.translation.height), container: h))
                }
                .onEnded { v in end(v, container: h) }
        )
    }

    private func begin(base: Double) {
        dragBase = base
        probe.meter = SheetDragMeter()
        probe.publishes = 0
        probe.from = model.sheetDetent
        probe.signpost = SheetDragProbe.signposter.beginInterval("sheet_drag")
        model.sheetDragging = true
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { dragging = true }
    }

    private func end(_ v: DragGesture.Value, container h: Double) {
        let dy = Double(v.translation.height)
        let at = SheetDrag.height(base: dragBase, translation: dy, container: h)
        let vel = Double(v.velocity.height)                           // pt/s, > 0 = down (iOS 17 DragGesture velocity)
        let to = SheetDrag.release(from: probe.from, height: at, translation: dy, velocity: vel, container: h)
        withAnimation(Self.settle) {
            model.sheetDetent = to
            dragging = false
            drag = 0
        }
        model.sheetDragging = false
        model.sheetDragEndedAt = CACurrentMediaTime()
        if let s = probe.signpost { SheetDragProbe.signposter.endInterval("sheet_drag", s); probe.signpost = nil }
        let m = probe.meter
        model.log.event("sheet_drag", ["from": .int(probe.from.rawValue), "to": .int(to.rawValue),
                                       "dy": .double(dy.rounded()), "v": .double(vel.rounded()),
                                       "ms": .double(m.durationMs.rounded()), "samples": .int(m.samples),
                                       "against": .int(m.against), "max_gap_ms": .double(m.maxGapMs.rounded()),
                                       "publishes": .int(probe.publishes)])
    }

    private func grabberTap() {
        let to = SheetDrag.grabberTap(model.sheetDetent)
        model.log.event("sheet_grabber", ["from": .int(model.sheetDetent.rawValue), "to": .int(to.rawValue)])
        withAnimation(Self.settle) { model.sheetDetent = to }
    }
}

// MARK: quick actions (C1)

/// 12.4 the view-preset quick chip in the sheet's search row (same choice as Layers ▸ View).
private struct ViewPresetMenu: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Menu {
            ForEach(ViewPreset.allCases) { p in
                Button { model.selectPreset(p) } label: {
                    if model.viewPresets.preset == p { Label(p.title, systemImage: "checkmark") } else { Text(p.title) }
                }
            }
            Divider()
            Toggle("3D world", isOn: model.worldBinding)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: model.worldOn ? "eye" : "eye.slash")
                Text(model.viewPresets.preset == .cameraAnimals ? "Cam" : (model.viewPresets.preset == .fullWorld ? "Full" : "Custom"))
                    .font(.caption2.weight(.semibold))
            }
            .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("View preset: \(model.viewPresets.preset.title)")
    }
}

private struct QuickActionsRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var walker: WalkController

    var body: some View {
        HStack(spacing: 8) {
            ForEach(QuickAction.allCases, id: \.self) { a in
                if a == .record {
                    // 12.29: one tap = Record as before; long-press = Record room · Object scan · Rescan · Clean walls
                    Menu {
                        RecordMenuItems()
                    } label: {
                        tile(a).overlay(alignment: .topTrailing) {
                            Image(systemName: "chevron.up").font(.system(size: 8, weight: .heavy)).foregroundStyle(.secondary)
                                .padding(5)
                        }
                    } primaryAction: { run(a) }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .accessibilityLabel(a.accessibility(on: on(a)))
                    .accessibilityHint("Long-press for Object scan, Rescan an area and Clean walls")
                } else {
                    Button { run(a) } label: { tile(a) }
                        .buttonStyle(.plain)
                        .disabled(disabled(a))
                        .opacity(disabled(a) ? 0.4 : 1)
                        .accessibilityLabel(a.accessibility(on: on(a)))
                }
            }
        }
    }

    private func tile(_ a: QuickAction) -> some View {
        VStack(spacing: 4) {
            ZStack {
                if a == .record {
                    Circle().stroke(Color.primary.opacity(0.85), lineWidth: 2).frame(width: 26, height: 26)
                    if model.recording { RoundedRectangle(cornerRadius: 3).fill(Color.red).frame(width: 12, height: 12) }
                    else { Circle().fill(Color.red).frame(width: 19, height: 19) }
                } else {
                    Image(systemName: a.symbol).font(.system(size: 20, weight: .semibold))
                }
            }
            .frame(height: 26)
            Text(on(a) && (a == .record || a == .walk) ? (a == .walk ? "Stop walk" : "Stop") : a.title)
                .font(.caption2.weight(.semibold)).lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .foregroundStyle(on(a) ? Color.accentColor : (a == .walk ? Color.green : Color.primary))
        .background(on(a) ? Color.accentColor.opacity(0.16) : (a == .walk ? Color.green.opacity(0.16) : Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func on(_ a: QuickAction) -> Bool {
        switch a {
        case .spawn: return model.spawnMode
        case .walk: return walker.active
        case .record: return model.recording
        case .settings: return model.sheetDetent != .collapsed && model.sheetCategory.isSettings && model.sheetQuery.isEmpty
        }
    }

    private func disabled(_ a: QuickAction) -> Bool {
        switch a {
        case .spawn: return model.recording
        case .walk, .record, .settings: return false
        }
    }

    private func run(_ a: QuickAction) {
        if model.sheetTapGuarded {                       // 12.29: the finger was dragging the sheet, not tapping
            model.log.event("quick_action_ignored", ["action": .string(a.rawValue), "why": .string("sheet_drag")])
            return
        }
        model.log.event("quick_action", ["action": .string(a.rawValue), "on": .bool(!on(a))])
        switch a {
        case .spawn:
            if model.spawnMode { model.endSpawnMode() } else {
                if !model.simOn { model.simOn = true }
                model.startSpawnMode()
                model.sheetDetent = .collapsed
            }
        case .settings:
            if on(a) { model.sheetDetent = .collapsed } else { model.sheetQuery = ""; model.openSettings(from: "quick") }
        case .walk:                                 // 12.26 one tap: AR + localize + Live map + status (Live map alone: Mapping)
            if walker.active { walker.stop(cause: "owner_tap") } else { walker.start(cause: "quick_action") }
        case .record: model.toggleRecording()
        }
    }
}

// MARK: half + full content

/// 12.19 the sticky category chips (under the quick actions, never scrolled away) + the category's one-line subtitle.
private struct CategoryChips: View {
    @EnvironmentObject var model: AppModel
    @State private var loggedFit = false

    var body: some View {
        let shown: SheetCategory = model.sheetQuery.isEmpty ? model.sheetCategory : .near
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                ScrollView(.horizontal, showsIndicators: false) {      // fits at 343 pt (tested); scrolls if Dynamic Type grows
                    HStack(spacing: 6) {
                        ForEach(SheetCategory.allCases) { c in
                            Button { pick(c) } label: {
                                Text(c.title).font(.footnote.weight(.semibold)).lineLimit(1)
                                    .padding(.horizontal, 12).frame(minHeight: 34)
                                    .foregroundStyle(shown == c ? Color.white : Color.primary)
                                    .background(shown == c ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
                                    .contentShape(Rectangle().inset(by: -5))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(c.title): \(c.subtitle)")
                            .accessibilityAddTraits(shown == c ? .isSelected : [])
                        }
                    }
                    .background(GeometryReader { row in
                        Color.clear.onAppear { logFit(row: Double(row.size.width), avail: Double(geo.size.width)) }
                    })
                }
            }
            .frame(height: 44)
            Text(shown.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                .padding(.leading, 4)
        }
    }

    private func pick(_ c: SheetCategory) {
        model.sheetQuery = ""
        model.sheetCategory = c
        if model.sheetDetent == .collapsed { model.sheetDetent = .half }
        model.log.event("sheet_category", ["category": .string(c.rawValue), "from": .string("chip")])
    }

    /// once per launch: did the five chips fit the sheet width on this phone (portrait-only app)?
    private func logFit(row: Double, avail: Double) {
        guard !loggedFit, avail > 0 else { return }
        loggedFit = true
        model.log.event("sheet_chips", ["row_pt": .double(row.rounded()), "avail_pt": .double(avail.rounded()),
                                        "fit": .bool(row <= avail + 0.5)])
    }
}

/// 12.29 the Record quick action's long-press menu (SheetCommand.recordMenu).
private struct RecordMenuItems: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ForEach(SheetCommand.recordMenu) { c in
            Button { model.run(c, from: "record_menu") } label: {
                Label(c == .recordRoom && model.recording ? "Stop recording" : c.title, systemImage: c.symbol)
            }
            .disabled(model.commandDisabled(c))
        }
    }
}

private struct SheetContent: View {
    @EnvironmentObject var model: AppModel
    var searching: FocusState<Bool>.Binding
    /// 12.29: the list is laid out at the full height; this margin keeps its last rows above the screen's bottom.
    var bottomMargin: CGFloat
    /// 12.29: no 1 s refresh while a finger drags the sheet.
    var frozen: Bool
    var onPullClose: () -> Void
    @State private var pullArmed = true

    var body: some View {
        let category: SheetCategory = model.sheetQuery.isEmpty ? model.sheetCategory : .near
        let commands = SheetCommand.matching(model.sheetQuery)
        TimelineView(.animation(minimumInterval: 1, paused: frozen)) { _ in
            ScrollViewReader { proxy in
                List {
                    if !commands.isEmpty {                       // 12.29: "object", "scan", "rescan", "log" … find tools
                        Section("Tools") {
                            ForEach(commands) { c in
                                Button { searching.wrappedValue = false; model.run(c, from: "search") } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Label(c == .recordRoom && model.recording ? "Stop recording" : c.title, systemImage: c.symbol)
                                        Text(c.subtitle).font(.caption).foregroundStyle(.secondary)
                                    }
                                    .frame(minHeight: 44, alignment: .leading)
                                }
                                .disabled(model.commandDisabled(c))
                            }
                        }
                    }
                    ForEach(category.sections, id: \.self) { sec in section(sec) }
                    if category == .near && model.sheetQuery.isEmpty {
                        Section {
                            Button { model.openSettings(from: "all_button") } label: {
                                Label("Tools and settings", systemImage: "slider.horizontal.3")
                            }
                            .frame(minHeight: 44)
                        } footer: { Text("Or tap View · Mapping · Sim · Device above") }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .contentMargins(.bottom, bottomMargin, for: .scrollContent)
                .scrollDismissesKeyboard(.immediately)
                // 12.29: pulling down past the top of the list closes the sheet (the list keeps its own scrolling)
                .onScrollGeometryChange(for: Double.self) { g in Double(g.contentOffset.y + g.contentInsets.top) } action: { _, y in
                    if y < -56, pullArmed { pullArmed = false; onPullClose() }
                    if y >= -2 { pullArmed = true }
                }
                .onAppear { model.planData.ensureCameras() }
                .onChange(of: category) { _, c in
                    if let first = c.sections.first { proxy.scrollTo(first, anchor: .top) }   // a new chip starts at its top
                }
            }
        }
    }

    @ViewBuilder private func section(_ sec: SheetSection) -> some View {
        Group {
            switch sec {
            case .near: nearSection
            case .places: placesSection
            default: CategorySection(section: sec)
            }
        }
        .id(sec)
    }

    private var items: [NearItem] {
        NearList.filter(NearList.build(model.nearItems(), me: model.meZUp, limit: 40), query: model.sheetQuery)
    }

    @ViewBuilder private var nearSection: some View {
        let list = Array(items.prefix(model.sheetDetent == .full ? 20 : 8))
        Section(SheetSection.near.title) {
            if list.isEmpty {
                Text(model.sheetQuery.isEmpty ? "Nothing near yet: turn Sim on and Spawn, or wait for the house map to find you"
                                              : "No match for \"\(model.sheetQuery)\"")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(list) { it in NearRow(item: it) }
        }
    }

    @ViewBuilder private var placesSection: some View {
        let rooms = model.roomChips.filter { r in
            model.sheetQuery.isEmpty
                || !NearList.filter([NearItem(id: r.id, kind: .room, title: r.title)], query: model.sheetQuery).isEmpty
        }
        Section(SheetSection.places.title) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(rooms) { r in
                        Button { model.showOnMap(r) } label: {
                            Text(r.title).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 44)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(r.title), show on the map")
                    }
                    Button { model.showPlaces = true } label: {
                        Label("Saved places", systemImage: "mappin.and.ellipse").font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
        }
    }
}

private struct NearRow: View {
    @EnvironmentObject var model: AppModel
    let item: NearItem

    var body: some View {
        HStack(spacing: 12) {
            Button { model.focus(item) } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: item.kind == .animal ? 18 : 10, style: .continuous)
                            .fill(color.gradient)
                        Image(systemName: item.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    }
                    .frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text([item.subtitle, NearList.distanceText(item.distance)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.title), \(item.subtitle), \(NearList.distanceText(item.distance))")
            .accessibilityHint("Selects it")
            Button(item.primaryTitle) { model.primary(item) }
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 64, minHeight: 44)
                .buttonStyle(.borderless)
                .accessibilityLabel("\(item.primaryTitle) \(item.title)")
        }
        .frame(minHeight: 52)
    }

    private var color: Color {
        switch item.kind {
        case .animal: return .orange
        case .robot: return .blue
        case .drone: return .teal
        case .camera: return .gray
        case .agent: return .purple
        case .object: return .brown
        case .place, .room: return .green
        }
    }
}

// MARK: the settings categories: every former More-menu tool, in exactly one section (SheetSection)

private struct CategorySection: View {
    @EnvironmentObject var model: AppModel
    let section: SheetSection

    var body: some View {
        switch section {
        case .near, .places: EmptyView()                                // drawn by SheetContent
        case .tapTool:
            Section(section.title) {
                Picker("Tap tool", selection: $model.tool) {
                    ForEach(ToolMode.allCases) { t in Label(t.rawValue, systemImage: ToolIcons.icon(t)).tag(t) }
                }
                .pickerStyle(.menu)
                .onChange(of: model.tool) { _, t in model.flash(t.help) }
            }
        case .view:
            Section(section.title) {
                Button { model.showLayers = true } label: { Label("Layers…", systemImage: "square.3.layers.3d") }
                Button { model.openMap() } label: { Label("Map", systemImage: "map") }
                Picker(selection: $model.arLook) {                        // 12.21 (also one tap on the right rail)
                    ForEach(ARLook.allCases) { Text($0.short).tag($0) }
                } label: { Label("AR view", systemImage: model.arLook.symbol) }
                Picker(selection: $model.meshStyle) {
                    ForEach(MeshStyle.allCases) { Text($0.rawValue).tag($0) }
                } label: { Label("LiDAR mesh style", systemImage: "square.grid.3x3") }
                Toggle(isOn: $model.occlusion) { Label("Occlusion", systemImage: "square.2.layers.3d") }
                Toggle(isOn: $model.peopleOcclusion) { Label("People occlusion", systemImage: "person.fill") }
            }
        case .house:
            Section(section.title) {
                Picker(selection: $model.houseStyle) {
                    ForEach(HouseStyle.allCases) { Text($0.rawValue).tag($0) }
                } label: { Label("House overlay", systemImage: "house") }
                Toggle(isOn: $model.rawScan) { Label("Raw scan (instead of structure)", systemImage: "cube.transparent") }
                Toggle(isOn: $model.cleanLook) { Label("Clean look (lit, visual only)", systemImage: "sparkles") }
                Toggle(isOn: $model.arObjects) { Label("Objects", systemImage: "shippingbox") }
                Toggle(isOn: $model.arDoors) { Label("Doors", systemImage: "door.left.hand.open") }
                Toggle(isOn: $model.arTerrain) { Label("Robot terrain", systemImage: "square.grid.3x3.topleft.filled") }
                Toggle(isOn: $model.arAgents) { Label("Other agents", systemImage: "person.2.wave.2") }
            }
        case .liveMap:
            Section {
                Toggle(isOn: Binding(get: { model.liveOn }, set: { model.setLive($0, cause: "sheet_toggle") })) { Label("Live map", systemImage: "dot.radiowaves.left.and.right") }
                // 12.26: the walk's small capture hints (weak / far / edge-on depth, too fast, coverage)
                Toggle(isOn: Binding(get: { model.walker.hintsOn }, set: { model.walker.hintsOn = $0 })) { Label("Walk hints", systemImage: "lightbulb") }
                ScanViewToggle(cloud: model.scanCloud)                      // 12.27 Scan view: the live point cloud
                Button { model.rescan.open(cause: "sheet_mapping") } label: {   // 12.27 Rescan area
                    VStack(alignment: .leading, spacing: 3) {
                        Label("Rescan an area", systemImage: "viewfinder")
                        Text("One careful scan becomes this room's or area's map").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Picker(selection: $model.liveRateHz) {
                    ForEach(LiveGate.allowedRates, id: \.self) { Text(LiveText.rate($0)).tag($0) }
                } label: { Label("Live rate", systemImage: "metronome") }
                Text(model.meshStore.summary(me: model.agentID)).font(.footnote).foregroundStyle(.secondary)
            } header: { Text(section.title) } footer: { Text("Your walk keeps the shared map current: surfaces are added and removed as you see them.") }
        case .mesh:
            Section(section.title) {
                Toggle(isOn: $model.meshLive) { Label("Mesh (live) — see the mesh as it is built", systemImage: "cube.transparent") }
                Toggle(isOn: $model.meshMapOn) { Label("Map mesh (upload, no video)", systemImage: "cube.transparent") }
                Toggle(isOn: $model.meshMapAuto) { Label("Auto when localized", systemImage: "location.viewfinder") }
            }
        case .roomScan:
            Section {
                Button { model.roomScanner.toggle() } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Label(model.roomScanOn ? "Stop clean walls" : RoomScanRole.title, systemImage: "square.split.bottomrightquarter")
                        Text(RoomScanRole.subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                }
                .disabled(!RoomScanner.supported || model.recording)
                .accessibilityHint(RoomScanRole.subtitle)
            } header: { Text(section.title) } footer: { Text(RoomScanRole.caution) }
        case .cameras:
            Section(section.title) { CameraMarkRows() }
        case .place:
            Section(section.title) {
                Button { model.placeCtl.saveNow() } label: { Label("Save place", systemImage: "square.and.arrow.down") }
                    .disabled(model.place.relocalizing)
                Button { model.showPlaces = true } label: { Label("Places…", systemImage: "map") }
            }
        case .capture:
            Section(section.title) {
                Button { model.toggleRecording() } label: {
                    Label(model.recording ? "Stop recording" : "Record room", systemImage: "record.circle")
                }
                if !model.recording {
                    Button { model.objectScan.showChooser = true } label: { Label("Object scan (high-res)", systemImage: "cube.transparent") }
                }
                Button { model.openScans() } label: { Label("Scans", systemImage: "square.stack.3d.up") }
                    .disabled(model.recording)
            }
        case .sim:
            Section(section.title) {
                Toggle(isOn: $model.simOn) { Label("Sim", systemImage: "pawprint") }
                    .disabled(model.recording && !model.simAllowWhileRecording)
                if model.simOn {
                    Button { model.startSpawnMode(); model.sheetDetent = .collapsed } label: { Label("Spawn…", systemImage: "plus.circle") }
                    Toggle(isOn: Binding(get: { model.controller.sim.ui.scaleRef }, set: { model.controller.sim.ui.scaleRef = $0 })) {
                        Label("1 m reference", systemImage: "ruler")
                    }
                    Toggle(isOn: $model.simXRay) { Label("X-ray (see bodies through walls)", systemImage: "eye.circle") }
                    Button(role: .destructive) { model.controller.sim.clear() } label: { Label("Clear sim", systemImage: "xmark.circle") }
                }
                if model.serverFeatures.serverSim(forced: model.forceServerSim) {
                    Toggle(isOn: $model.sharedSim) { Label("Shared sim (server)", systemImage: "server.rack") }
                    if model.simOn && model.serverSim.isActive {
                        Button { model.serverSim.spawn("sim-rover", arView: model.controller.arView); model.sheetDetent = .collapsed } label: {
                            Label("Spawn sim rover at +", systemImage: "car.side")
                        }
                        Button { model.serverSim.spawn("sim-drone", arView: model.controller.arView); model.sheetDetent = .collapsed } label: {
                            Label("Spawn sim drone at +", systemImage: "airplane")
                        }
                        Button { model.serverSim.startDroneAssist(); model.sheetDetent = .collapsed } label: {
                            Label("Drone-assist demo (selected rover)", systemImage: "airplane.departure")
                        }
                    }
                }
                Picker(selection: $model.simScale) {
                    ForEach([0.25, 0.35, 0.5, 0.75, 1.0], id: \.self) { Text(SimScale.label($0)).tag($0) }
                } label: { Label("Sim scale", systemImage: "arrow.down.right.and.arrow.up.left") }
                Picker(selection: $model.simPerf) {
                    ForEach(SimPerfMode.allCases) { Text($0.title).tag($0) }
                } label: { Label("Sim quality", systemImage: "leaf") }
            }
        case .robotTools:
            Section(section.title) {
                Button { model.tool = .robotPath; model.sheetDetent = .collapsed } label: {
                    Label("Robot path tool", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                Button { model.tool = .objects; model.sheetDetent = .collapsed } label: { Label("Fix objects tool", systemImage: "pencil") }
            }
        case .session:
            Section(section.title) {
                Button { model.showCubes = true } label: { Label("Cubes…", systemImage: "cube") }
                Button { model.controller.clearCubes() } label: { Label("Clear cubes", systemImage: "trash") }
                Button { model.controller.clearMeasures() } label: { Label("Clear measures", systemImage: "ruler") }
                Button { model.controller.resetSession() } label: { Label("Reset AR", systemImage: "arrow.counterclockwise") }
                Button { model.sendLog() } label: { Label(model.sendingLog ? "Sending log…" : "Send log", systemImage: "paperplane") }
                    .disabled(model.sendingLog)
                if let url = model.logURL {
                    ShareLink(item: url) { Label("Share log file…", systemImage: "square.and.arrow.up") }
                }
                Button { model.showSettings = true } label: {
                    Label("App settings (server, camera, logs)…", systemImage: "gearshape")
                }
                // 12.25 app modes
                Button { model.setMode(.cop, cause: "sheet") } label: { Label("Open snailCOP (camera off)", systemImage: "scope") }
                Toggle(isOn: $model.askModeAtLaunch) { Label("Ask snailCOP / AR at launch", systemImage: "questionmark.circle") }
                Button { model.showCopAddress = true } label: { Label("snailCOP address…", systemImage: "network") }
            }
        }
    }
}

/// 12.2: Mark camera + Camera check (Mapping ▸ Cameras).
private struct CameraMarkRows: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Button { model.cameraMark.showPicker = true } label: {
            Label("Mark camera… (confirm where a camera or sensor is)", systemImage: "scope")
        }
        .frame(minHeight: 44)
        .accessibilityLabel("Mark camera")
        .accessibilityHint("Pick a camera or sensor, then aim at the real one to locate it")
        CameraCheckToggle(check: model.cameraCheck)
    }
}

private struct CameraCheckToggle: View {
    @ObservedObject var check: CameraCheck

    var body: some View {
        Toggle(isOn: $check.on) { Label("Camera check — which cameras see me", systemImage: "video.badge.checkmark") }
            .frame(minHeight: 44)
            .accessibilityLabel("Camera check")
            .accessibilityHint("While you walk, shows which cameras see you and logs your path for calibration")
    }
}

enum ToolIcons {
    static func icon(_ t: ToolMode) -> String {
        switch t {
        case .select: return "hand.point.up.left"
        case .cube: return "cube"
        case .measure: return "ruler"
        case .ruler: return "lines.measurement.horizontal"
        case .objects: return "shippingbox"
        case .robotPath: return "point.topleft.down.to.point.bottomright.curvepath"
        }
    }
}

// MARK: - the sheet's data + actions

/// A room of the house map as a Places chip.
struct RoomChip: Identifiable, Equatable {
    var id: String
    var title: String
    var center: [Double]          // map frame x, y, z
}

extension AppModel {
    /// This phone in the world frame turned z-up ([x, −z, y]) so NearList's distances are horizontal.
    var meZUp: [Double] { Self.zUp(controller.mapLayer.camWorld) }

    static func zUp(_ w: SIMD3<Float>) -> [Double] { [Double(w.x), Double(-w.z), Double(w.y)] }

    /// Every row of "Near you", positions in the z-up world frame (bodies, robot / drones, cameras, other agents).
    func nearItems() -> [NearItem] {
        let layer = controller.mapLayer
        var out: [NearItem] = []
        for b in serverSim.bodyInfos() {
            let kind: NearItem.Kind = b.drone ? .drone : b.rover ? .robot : b.role == .robot ? .robot
                : b.role == .object ? .object : .animal
            out.append(NearItem(id: "srv:\(b.id)", kind: kind, title: b.title, subtitle: b.subtitle,
                                position: layer.toWorld(map: b.pose).map(Self.zUp), level: b.level))
        }
        for b in controller.sim.bodyInfos() {
            let kind: NearItem.Kind = b.role == .robot ? .robot : b.role == .object ? .object : .animal
            out.append(NearItem(id: "loc:\(b.id)", kind: kind, title: b.title, subtitle: "local sim", position: Self.zUp(b.world)))
        }
        if showCameras {
            for c in planData.cameras {
                out.append(NearItem(id: "cam:\(c.id)", kind: .camera, title: c.title, subtitle: c.subtitle,
                                    position: layer.toWorld(map: [c.pose.x, c.pose.y, c.pose.z]).map(Self.zUp),
                                    level: c.record?.level, primary: .show))
            }
        }
        if arAgents {
            for a in liveAgents where a.position.count >= 3 {
                out.append(NearItem(id: "agt:\(a.id)", kind: .agent, title: a.label, subtitle: a.live ? "live" : "seen",
                                    position: layer.toWorld(map: a.position).map(Self.zUp), primary: .show))
            }
        }
        return out
    }

    /// The house map's rooms (Places chips), from the rooms doc of the shown version.
    var roomChips: [RoomChip] {
        (controller.mapLayer.roomsDoc?.rooms ?? []).compactMap { r in
            let p = r.points
            guard !p.isEmpty else { return nil }
            let cx = p.map { $0[0] }.reduce(0, +) / Double(p.count), cy = p.map { $0[1] }.reduce(0, +) / Double(p.count)
            return RoomChip(id: r.id, title: r.name, center: [cx, cy, (r.floorZ ?? 0) + 0.1])
        }.sorted { $0.title < $1.title }
    }

    func openMap(focus: [Double]? = nil) {
        mapFocus = focus
        showMap = true
        sheetDetent = .collapsed
        log.event("map_open", ["focus": .bool(focus != nil)])
    }

    func showOnMap(_ r: RoomChip) { openMap(focus: r.center) }

    /// 12.29 a tool from the sheet's search or the Record long-press menu (SheetCommand).
    func run(_ c: SheetCommand, from: String) {
        log.event("sheet_command", ["command": .string(c.rawValue), "from": .string(from)])
        sheetQuery = ""
        switch c {
        case .recordRoom: collapseSheet(cause: "command"); toggleRecording()
        case .objectScan: collapseSheet(cause: "command"); objectScan.showChooser = true
        case .rescanArea: collapseSheet(cause: "command"); rescan.open(cause: from)
        case .cleanWalls: collapseSheet(cause: "command"); roomScanner.toggle()
        case .walk:
            collapseSheet(cause: "command")
            if walker.active { walker.stop(cause: from) } else { walker.start(cause: from) }
        case .scans: openScans()
        case .map: openMap()
        case .layers: showLayers = true
        case .sendLog: sendLog()
        case .appSettings: showSettings = true
        }
    }

    func commandDisabled(_ c: SheetCommand) -> Bool {
        switch c {
        case .objectScan, .rescanArea, .scans: return recording
        case .cleanWalls: return !RoomScanner.supported || recording
        case .sendLog: return sendingLog
        case .recordRoom, .walk, .map, .layers, .appSettings: return false
        }
    }

    /// Tap on a row: select the body (the command ring opens on it), or show the item on the Map.
    func focus(_ it: NearItem) {
        let parts = it.id.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        switch parts[0] {
        case "srv": serverSim.select(id: parts[1]); sheetDetent = .collapsed
        case "loc": controller.sim.select(id: Int(parts[1])); sheetDetent = .collapsed
        case "cam":
            if let c = planData.cameras.first(where: { $0.id == parts[1] }) { openMap(focus: [c.pose.x, c.pose.y, c.pose.z]) }
        case "agt":
            if let a = liveAgents.first(where: { $0.id == parts[1] }) { openMap(focus: a.position) }
        default: break
        }
    }

    /// The row's ONE primary action (Follow / Go to / Show …).
    func primary(_ it: NearItem) {
        log.event("near_action", ["id": .string(it.id), "action": .string(it.primary.rawValue)])
        switch it.primary {
        case .follow, .goTo:
            focus(it)
            let cmd: SimCommand = it.primary == .follow ? .follow : .goTo
            if it.id.hasPrefix("srv:") { serverSim.command(cmd) } else { controller.sim.command(cmd) }
        case .select, .show, .live, .locate: focus(it)
        }
    }
}
