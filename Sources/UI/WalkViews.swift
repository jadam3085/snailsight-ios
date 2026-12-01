// SnailSight 12.26 one-tap walk HUD: the walk bar (one status line + detail + the problem in plain words + at most one
// gentle capture hint + Stop) and the summary card after Stop. Driven by WalkController (Sources/Live).
import SwiftUI
import SnailSightCore

/// Bottom of the AR HUD while a walk runs or its summary is up.
struct WalkHUD: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var walker: WalkController
    @ObservedObject var rescan: RescanController          // 12.27: the coverage strip + the result card
    @ObservedObject var cloud: ScanCloudController

    var body: some View {
        if rescan.cardVisible {
            RescanCard(rescan: rescan, cloud: cloud)
        } else if let s = walker.summary {
            WalkSummaryCard(walker: walker, summary: s)
        } else if walker.active, let l = walker.line {
            VStack(spacing: 6) {
                RescanStrip(rescan: rescan, cloud: cloud)
                WalkBar(walker: walker, line: l, rescanning: rescan.scanning, cloud: cloud)
            }
        }
    }
}

private struct WalkBar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var walker: WalkController
    let line: WalkLine
    let rescanning: Bool
    @ObservedObject var cloud: ScanCloudController

    private var dot: Color {
        switch line.tone {
        case .good: return .green
        case .working: return .orange
        case .problem: return .red
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            if let h = walker.hint, walker.hintsOn {
                HStack(spacing: 6) {
                    Image(systemName: h.symbol).font(.caption2.weight(.bold))
                    Text(h.text).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    Button { walker.hintsOn = false; model.flash("Walk hints off: Mapping ▸ Walk hints turns them back on", seconds: 3) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).padding(3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Turn walk hints off")
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            }
            HStack(alignment: .center, spacing: 10) {
                Button { walker.expanded.toggle() } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Circle().fill(dot).frame(width: 9, height: 9).padding(.top, 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.title).font(.footnote.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            if let p = line.problem {
                                Text(p).font(.caption2.weight(.semibold)).foregroundStyle(.orange).lineLimit(2)
                            } else if let d = line.detail {
                                Text(d).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            }
                            if walker.expanded {
                                if let l = model.liveText { Text(l).font(.caption2).monospacedDigit().lineLimit(2) }
                                if let st = model.liveStagesDetail ?? model.liveStagesText {
                                    Text(st).font(.caption2).monospacedDigit().lineLimit(4).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Walk: \(line.title). \(line.problem ?? line.detail ?? "")")
                .accessibilityHint("Shows the live map details")
                if model.tracking.code == "limited:relocalizing" {     // 12.29: stuck after a pause → one-tap fix
                    Button { model.startFresh(cause: "walk_bar") } label: {
                        Text("Start fresh").font(.caption.weight(.bold)).padding(.horizontal, 8).frame(height: 30)
                            .background(Color.orange.opacity(0.9), in: Capsule()).foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Restarts tracking here; an unknown spot becomes a new area")
                }
                if !rescanning {                                  // 12.27 Scan view toggle (forced on in a Rescan)
                    Button { cloud.on.toggle() } label: {
                        Image(systemName: cloud.on ? "circle.grid.3x3.fill" : "circle.grid.3x3")
                            .font(.system(size: 15, weight: .semibold)).frame(width: 30, height: 32)
                            .foregroundStyle(cloud.on ? Color.green : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(cloud.on ? "Hide the live points" : "Show the live points (Scan view)")
                    if cloud.on, cloud.points > 0 {
                        Button { cloud.orbitOpen = true } label: {
                            Image(systemName: "rotate.3d").font(.system(size: 15, weight: .semibold)).frame(width: 28, height: 32)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Pause and view the points in 3D")
                    }
                }
                Button { if rescanning { model.rescan.finish(cause: "owner_tap") } else { walker.stop(cause: "owner_tap") } } label: {
                    Text(rescanning ? "Finish" : "Stop").font(.footnote.weight(.bold)).padding(.horizontal, 12).frame(height: 32)
                        .background((rescanning ? Color.green : Color.red).opacity(0.9), in: Capsule()).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rescanning ? "Finish rescan" : "Stop walk")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(dot.opacity(0.35)))
        }
        .frame(maxWidth: 440)
        .animation(.easeInOut(duration: 0.25), value: walker.hint)
    }
}

private struct WalkSummaryCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var walker: WalkController
    let summary: WalkSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: summary.empty ? "exclamationmark.triangle" : "figure.walk").font(.headline)
                    .foregroundStyle(summary.empty ? Color.orange : Color.primary)
                Text(summary.title).font(.headline)
                Spacer()
            }
            ForEach(Array(summary.lines.enumerated()), id: \.offset) { _, l in
                Text(l).font(.footnote).monospacedDigit()
            }
            Text(summary.next).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Done") { walker.dismissSummary() }.buttonStyle(.borderedProminent)
                Button("Walk again") { walker.dismissSummary(); walker.start(cause: "summary_again") }.buttonStyle(.bordered)
                Button("Rescan") { walker.dismissSummary(); model.rescan.open(cause: "walk_summary") }.buttonStyle(.bordered)
                Spacer(minLength: 0)
                Button { walker.dismissSummary(); model.setMode(.cop, cause: "walk_summary") } label: {
                    Label("snailCOP", systemImage: "scope")
                }
                .buttonStyle(.bordered)
                .disabled(summary.queueLeft > 0)
            }
            .font(.footnote.weight(.semibold))
        }
        .padding(14)
        .frame(maxWidth: 440, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
