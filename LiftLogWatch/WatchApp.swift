import SwiftUI
import WatchKit

@main
struct LiftLogWatchApp: App {
    @State private var sync = WatchSync()
    @State private var health = WorkoutManager()

    var body: some Scene {
        WindowGroup {
            WatchRoot().environment(sync).environment(health)
        }
    }
}

struct WatchRoot: View {
    @Environment(WatchSync.self) private var sync
    @Environment(WorkoutManager.self) private var health
    @State private var page = 0

    var body: some View {
        Group {
            if let s = sync.snapshot {
                TabView(selection: $page) {
                    SetPage(snapshot: s) { page = 1 }.tag(0)
                    RestPage(snapshot: s) { page = 0 }.tag(1)
                    ListPage(snapshot: s).tag(2)
                }
                .tabViewStyle(.verticalPage)
            } else {
                VStack(spacing: 8) {
                    Text("No workout").font(.headline)
                    Text("Start one on your iPhone, or:").font(.footnote).foregroundStyle(.secondary)
                    Button("Start next workout") { sync.send(.startNext) }.tint(.blue)
                }
            }
        }
        .onChange(of: sync.snapshot == nil, initial: true) { _, none in
            health.onUpdate = { [sync = sync] bpm, energy in sync.sendVitals(bpm: bpm, energy: energy) }
            if none { health.end() } else { health.start() }
        }
    }
}

struct SetPage: View {
    let snapshot: WatchSnapshot
    var onLog: () -> Void
    @Environment(WatchSync.self) private var sync
    @Environment(WorkoutManager.self) private var health
    @State private var weight = 0.0
    @State private var reps = 0.0
    @State private var editingWeight = true

    var body: some View {
        if let c = snapshot.current {
            let ex = snapshot.exercises[c.exercise]
            let set = ex.sets[c.set]
            VStack(spacing: 4) {
                HStack(alignment: .top) {
                    Text(ex.name).font(.headline).foregroundStyle(.blue).lineLimit(2)
                    Spacer(minLength: 2)
                    if health.heartRate > 0 {
                        VStack(alignment: .trailing, spacing: 0) {
                            Label("\(Int(health.heartRate))", systemImage: "heart.fill").foregroundStyle(.red)
                            if health.energy >= 1 { Text("\(Int(health.energy)) kcal").foregroundStyle(.orange) }
                        }
                        .font(.caption2)
                    }
                }
                Text("Set \(c.set + 1) of \(ex.sets.count) · RIR \(set.rir)").font(.caption2).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    number(fmtWeight(weight), selected: editingWeight) { editingWeight = true }
                    Text("×").foregroundStyle(.secondary)
                    number("\(Int(reps))", selected: !editingWeight) { editingWeight = false }
                }
                Text(editingWeight ? "lbs · turn the Crown" : "reps · turn the Crown").font(.caption2).foregroundStyle(.secondary)
                Button {
                    sync.send(.logSet(id: set.id, weight: weight, reps: Int(reps), rir: set.rir, at: .now))
                    WKInterfaceDevice.current().play(.success)
                    onLog()
                } label: { Label("Log set", systemImage: "checkmark") }
                .tint(.blue)
            }
            .focusable()
            .digitalCrownRotation(editingWeight ? $weight : $reps, from: 0, through: editingWeight ? 1000 : 100,
                                  by: editingWeight ? ex.increment : 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            .onChange(of: set.id, initial: true) {
                weight = set.weight
                reps = Double(set.reps)
            }
        } else {
            VStack(spacing: 6) {
                Text("Workout done 🎉").font(.headline)
                Text("\(snapshot.doneCount) sets logged. Finish it on your iPhone.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func number(_ text: String, selected: Bool, tap: @escaping () -> Void) -> some View {
        Text(text).font(.system(size: 34, weight: .heavy).monospacedDigit())
            .padding(.horizontal, 4)
            .background(selected ? Color.blue.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.blue : .clear, lineWidth: 2))
            .onTapGesture(perform: tap)
    }
}

struct RestPage: View {
    let snapshot: WatchSnapshot
    var onGo: () -> Void
    @Environment(WatchSync.self) private var sync

    var body: some View {
        if let start = snapshot.restStart {
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                let elapsed = Int(tl.date.timeIntervalSince(start))
                let left = snapshot.restTarget - elapsed
                VStack(spacing: 6) {
                    ZStack {
                        Circle().stroke(Color.gray.opacity(0.3), lineWidth: 8)
                        Circle().trim(from: 0, to: min(Double(elapsed) / Double(max(snapshot.restTarget, 1)), 1))
                            .stroke(left < 0 ? Color.orange : Color.blue, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(left < 0 ? "+" + fmtTime(-left) : fmtTime(left))
                            .font(.title2.bold().monospacedDigit()).foregroundStyle(left < 0 ? Color.orange : Color.white)
                    }
                    .frame(width: 96, height: 96)
                    if let c = snapshot.current {
                        let ex = snapshot.exercises[c.exercise], s = ex.sets[c.set]
                        Text("Next: \(ex.name) · \(fmtWeight(s.weight))×\(s.reps)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    HStack(spacing: 4) {
                        Button("−15") { sync.send(.restTarget(snapshot.restTarget - 15)) }
                        Button("Go") { sync.send(.endRest); onGo() }.tint(.blue)
                        Button("+15") { sync.send(.restTarget(snapshot.restTarget + 15)) }
                    }
                    .font(.footnote.bold())
                }
            }
        } else {
            VStack(spacing: 6) {
                Text("No rest running").font(.headline)
                Text("Log a set to start one").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct ListPage: View {
    let snapshot: WatchSnapshot
    var body: some View {
        List {
            Section(snapshot.workoutName) {
                ForEach(Array(snapshot.exercises.enumerated()), id: \.element.id) { i, ex in
                    HStack {
                        Text(ex.name).font(.footnote).lineLimit(2)
                        Spacer()
                        Text("\(ex.sets.filter(\.done).count)/\(ex.sets.count)").font(.footnote.bold().monospacedDigit())
                    }
                    .listItemTint(snapshot.current?.exercise == i ? Color.blue : nil)
                }
            }
        }
    }
}
