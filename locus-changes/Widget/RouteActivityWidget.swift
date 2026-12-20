import ActivityKit
import SwiftUI
import WidgetKit

@main
struct RouteActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SimulationAttributes.self) { context in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SessionLabel(context: context)
                    Spacer()
                    Text("RimoSpoof").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                SessionDetail(context: context)
            }
            .padding()
            .foregroundStyle(.white)
            .activityBackgroundTint(Color(red: 0.04, green: 0.10, blue: 0.16))
            .activitySystemActionForegroundColor(.mint)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    SessionLabel(context: context)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("RimoSpoof").font(.caption).foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    SessionDetail(context: context)
                }
            } compactLeading: {
                SessionIcon(context: context)
            } compactTrailing: {
                if context.isStale {
                    Text("Stale").font(.caption2).foregroundStyle(.orange)
                } else if context.state.phase == .clearFailed {
                    Text("Retry").font(.caption2).foregroundStyle(.orange)
                } else if let fraction = context.state.routeFraction {
                    Text(fraction, format: .percent.precision(.fractionLength(0)).rounded(rule: .down))
                        .font(.caption.monospacedDigit())
                } else {
                    Text("GPS").font(.caption2)
                }
            } minimal: {
                SessionIcon(context: context)
            }
            .keylineTint(context.isStale || context.state.phase.caution ? .orange : .mint)
        }
    }
}

private struct SessionIcon: View {
    let context: ActivityViewContext<SimulationAttributes>

    var body: some View {
        Image(systemName: context.isStale ? "clock.badge.exclamationmark" : context.state.phase.symbol)
            .foregroundStyle(context.isStale || context.state.phase.caution ? Color.orange : Color.mint)
            .accessibilityLabel(context.isStale ? "Status out of date" : context.state.phase.rawValue)
    }
}

private struct SessionLabel: View {
    let context: ActivityViewContext<SimulationAttributes>

    var body: some View {
        HStack(spacing: 6) {
            SessionIcon(context: context).accessibilityHidden(true)
            Text(context.isStale ? "Status out of date" : context.state.phase.rawValue)
                .font(.subheadline.weight(.semibold))
        }
    }
}

private struct SessionDetail: View {
    let context: ActivityViewContext<SimulationAttributes>

    var body: some View {
        let state = context.state
        VStack(alignment: .leading, spacing: 5) {
            if context.isStale {
                Text("Last known status · \(state.label)").foregroundStyle(.orange)
            } else if state.phase == .clearFailed {
                Text("Location may still be simulated. Open RimoSpoof to retry.").foregroundStyle(.orange)
            } else if let fraction = state.routeFraction {
                ProgressView(value: fraction)
                    .tint(state.phase.caution ? Color.orange : Color.mint)
            }
            HStack {
                if !context.isStale, let fraction = state.routeFraction {
                    Text("\(Int(fraction * 100))% of distance")
                }
                Spacer()
                Text("Updated \(state.updatedAt, style: .time)").foregroundStyle(.secondary)
            }
        }
        .font(.caption.monospacedDigit())
    }
}
