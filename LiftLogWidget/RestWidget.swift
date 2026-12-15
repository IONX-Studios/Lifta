import ActivityKit
import SwiftUI
import WidgetKit

@main
struct LiftLogWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        RestLiveActivity()
    }
}

struct RestLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestAttributes.self) { ctx in
            LockView(state: ctx.state, workout: ctx.attributes.workout)
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.red)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(ctx.state.done)/\(ctx.state.total)", systemImage: "dumbbell.fill").font(.caption.bold()).foregroundStyle(.red)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let range = restRange(ctx.state) {
                        Text(timerInterval: range, countsDown: true).font(.title3.bold().monospacedDigit()).foregroundStyle(.red)
                            .multilineTextAlignment(.trailing).frame(width: 70)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(ctx.state.exercise).font(.headline).lineLimit(1)
                        Text(ctx.state.detail).font(.caption).foregroundStyle(.secondary)
                        if restRange(ctx.state) != nil { RestButtons() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: restRange(ctx.state) == nil ? "dumbbell.fill" : "timer").foregroundStyle(.red)
            } compactTrailing: {
                if let range = restRange(ctx.state) {
                    Text(timerInterval: range, countsDown: true).monospacedDigit().foregroundStyle(.red).frame(width: 44)
                } else {
                    Text("\(ctx.state.done)/\(ctx.state.total)").monospacedDigit()
                }
            } minimal: {
                if let range = restRange(ctx.state) {
                    Text(timerInterval: range, countsDown: true).monospacedDigit().font(.caption2).foregroundStyle(.red)
                } else {
                    Image(systemName: "dumbbell.fill").foregroundStyle(.red)
                }
            }
        }
    }
}

/// Only while resting and the rest isn't over yet.
private func restRange(_ s: RestAttributes.ContentState) -> ClosedRange<Date>? {
    guard let a = s.restStart, let b = s.restEnd, b > Date.now, b > a else { return nil }
    return a...b
}

private struct RestButtons: View {
    var body: some View {
        HStack(spacing: 8) {
            Button(intent: RestIntent(change: -15)) { Text("−15s").frame(maxWidth: .infinity) }
            Button(intent: RestIntent(change: 15)) { Text("+15s").frame(maxWidth: .infinity) }
            Button(intent: RestIntent(change: 0)) { Text("Skip").frame(maxWidth: .infinity) }
        }
        .font(.caption.bold())
        .buttonStyle(.bordered)
        .tint(.red)
    }
}

private struct LockView: View {
    let state: RestAttributes.ContentState
    let workout: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(restRange(state) == nil ? "Lifta · \(workout)" : "Lifta · Resting").font(.subheadline.bold()).foregroundStyle(.red)
                Spacer()
                if let range = restRange(state) {
                    Text(timerInterval: range, countsDown: true).font(.title.bold().monospacedDigit()).multilineTextAlignment(.trailing)
                } else {
                    Text("\(state.done)/\(state.total) sets").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if let range = restRange(state) {
                ProgressView(timerInterval: range, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }.tint(.red)
            }
            Text("\(restRange(state) == nil ? "Now" : "Next"): \(state.exercise) · \(state.detail)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if restRange(state) != nil { RestButtons() }
        }
        .foregroundStyle(.white)
    }
}
