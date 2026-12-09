import SwiftData
import SwiftUI

struct WorkoutTab: View {
    @Query(filter: #Predicate<Workout> { $0.end == nil }, sort: \Workout.start, order: .reverse) private var active: [Workout]
    var body: some View {
        NavigationStack {
            if let w = active.first { WorkoutView(workout: w) } else { NoWorkoutView() }
        }
    }
}

struct NoWorkoutView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Plan.created) private var plans: [Plan]
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.gym) private var gymName = ""

    var body: some View {
        List {
            Section {
                Button { start(nil) } label: { Label("Start empty workout", systemImage: "plus.circle.fill") }
            }
            Section("Start from a plan") {
                ForEach(plans) { p in
                    Button { start(p) } label: {
                        VStack(alignment: .leading) {
                            Text(p.name).font(.headline).foregroundStyle(.primary)
                            Text(p.sortedItems.map(\.exerciseName).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Workout")
    }

    private func start(_ p: Plan?) {
        Store.startWorkout(plan: p, gym: gyms.current(gymName), goal: Goal(rawValue: goalRaw) ?? .hypertrophy, ctx)
    }
}

struct WorkoutView: View {
    @Bindable var workout: Workout
    @Environment(\.modelContext) private var ctx
    @Environment(RestTimer.self) private var timer
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.gym) private var gymName = ""
    @State private var focus = false
    @State private var picking = false
    @State private var finishing = false
    @State private var gymSheet = false
    @State private var feedback: MuscleID?
    @State private var detail: WorkoutExercise?
    @State private var swapping: WorkoutExercise?

    private var goal: Goal { Goal(rawValue: goalRaw) ?? .hypertrophy }

    var body: some View {
        List {
            ForEach(workout.sortedEntries) { e in
                Section {
                    header(e)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { Store.remove(e, ctx) } label: { Label("Remove", systemImage: "trash") }
                            Button { swapping = e } label: { Label("Swap", systemImage: "arrow.left.arrow.right") }.tint(.orange)
                        }
                    HStack(spacing: 6) {
                        Text("SET").frame(width: 34)
                        Text("PREV").frame(maxWidth: .infinity)
                        Text("LBS").frame(width: 64)
                        Text("REPS").frame(width: 50)
                        Text("RIR").frame(width: 40)
                        Text("✓").frame(width: 36)
                    }
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(Array(e.sortedSets.enumerated()), id: \.element.id) { i, s in
                        SetRow(set: s, number: i + 1,
                               onLog: { log(s, e) },
                               onAddBelow: { Store.addSet(after: s, in: e, ctx) },
                               onDelete: { Store.delete(s, ctx) })
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) { Store.delete(s, ctx) } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                    Button("+ Add set") { Store.addSet(after: nil, in: e, ctx) }.font(.subheadline.weight(.semibold))
                }
            }
            Section {
                Button { picking = true } label: { Label("Add exercise", systemImage: "plus") }
                Button { finishing = true } label: { Label("Finish workout", systemImage: "flag.checkered") }.bold()
            }
        }
        .listSectionSpacing(14)
        .scrollDismissesKeyboard(.interactively)
        .keyboardDone()
        .navigationTitle(workout.name)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { gymSheet = true } label: { Label(workout.gymName, systemImage: "mappin.and.ellipse") }
                    .labelStyle(.titleAndIcon).font(.footnote.weight(.semibold))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { focus = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .accessibilityLabel("Focus mode")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if timer.isRunning { RestBar().onTapGesture { focus = true } }
        }
        .fullScreenCover(isPresented: $focus) { FocusView(workout: workout) }
        .sheet(isPresented: $picking) {
            ExercisePicker { ex in Store.add(ex, to: workout, gym: gyms.current(gymName), goal: goal, ctx) }
        }
        .sheet(isPresented: $finishing) { FinishSheet(workout: workout) }
        .sheet(isPresented: $gymSheet) { GymSheet() }
        .sheet(item: $feedback) { m in FeedbackSheet(muscle: m.id, workout: workout) }
        .sheet(item: $detail) { e in
            if let ex = Store.library(ctx)[e.exerciseName] {
                NavigationStack {
                    HowToView(exercise: ex, onSwap: { detail = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { swapping = e } })
                }
            }
        }
        .sheet(item: $swapping) { e in SwapSheet(entry: e) }
        .onChange(of: gymName) { _, new in workout.gymName = new }
    }

    private func header(_ e: WorkoutExercise) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Button { detail = e } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        MuscleTag(muscle: e.muscle)
                        HStack(spacing: 4) {
                            Text(e.exerciseName).font(.headline).foregroundStyle(.primary)
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                        }
                        let r = goal.reps(compound: e.isCompound)
                        Text("\(e.equipment.isEmpty ? "Bodyweight" : e.equipment) · \(r.lowerBound)–\(r.upperBound) reps · RIR \(goal.targetRIR)"
                             + (e.swappedFrom.map { " · swapped from \($0)" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                Menu {
                    Button { swapping = e } label: { Label("Swap exercise", systemImage: "arrow.left.arrow.right") }
                    Button { detail = e } label: { Label("How-to & history", systemImage: "info.circle") }
                    Button { Store.addSet(after: nil, in: e, ctx) } label: { Label("Add set", systemImage: "plus") }
                    Button(role: .destructive) { Store.remove(e, ctx) } label: { Label("Remove exercise", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Exercise options")
            }
            if !e.hint.isEmpty {
                Label(e.hint, systemImage: "arrow.up").font(.caption).foregroundStyle(.red)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func log(_ s: SetLog, _ e: WorkoutExercise) {
        if let m = Store.toggle(s, in: e, workout: workout, timer: timer, ctx) { feedback = MuscleID(id: m) }
    }
}

struct SetRow: View {
    @Bindable var set: SetLog
    let number: Int
    var onLog: () -> Void
    var onAddBelow: () -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Button(action: onAddBelow) { Label("Add set below", systemImage: "plus") }
                Button { set.skipped.toggle() } label: { Label(set.skipped ? "Unskip set" : "Skip set", systemImage: "forward") }
                Button(role: .destructive, action: onDelete) { Label("Delete set", systemImage: "trash") }
                Picker("Set type", selection: $set.kind) {
                    ForEach(SetKind.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } label: {
                Text(set.kind == SetKind.regular.rawValue ? "\(number)" : set.kind)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(set.kind == "W" ? Color.orange : set.kind == "D" ? Color.pink : set.kind == "M" ? Color.cyan : Color.primary)
                    .frame(width: 34, height: 30)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
            }
            Text(set.prevText).font(.footnote.monospacedDigit()).foregroundStyle(.tertiary).frame(maxWidth: .infinity)
            TextField("lbs", value: $set.weight, format: .number).keyboardType(.decimalPad).cell(64)
            TextField("reps", value: $set.reps, format: .number).keyboardType(.numberPad).cell(50)
            TextField("rir", value: $set.rir, format: .number).keyboardType(.numberPad).cell(40)
            Button(action: onLog) {
                Image(systemName: set.done ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(set.done ? Color.red : Color.secondary)
            }
            .buttonStyle(.borderless).frame(width: 36)
            .accessibilityLabel(set.done ? "Logged" : "Log set")
        }
        .opacity(set.skipped ? 0.35 : 1)
        .listRowInsets(EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
    }
}

/// One set at a time: big controls, rest ring, up next, switch exercises.
struct FocusView: View {
    @Bindable var workout: Workout
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Environment(RestTimer.self) private var timer
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @State private var index = 0
    @State private var feedback: MuscleID?

    private var entries: [WorkoutExercise] { workout.sortedEntries }
    private var goal: Goal { Goal(rawValue: goalRaw) ?? .hypertrophy }

    var body: some View {
        NavigationStack {
            ScrollView {
                if entries.indices.contains(index) { content(entries[index]) } else { Text("No exercises yet").padding(.top, 80) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button { dismiss() } label: { Label("Close", systemImage: "chevron.down") } }
                ToolbarItem(placement: .principal) {
                    Text("\(workout.name) · \(workout.doneSets)/\(workout.totalSets) sets").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .sheet(item: $feedback) { m in FeedbackSheet(muscle: m.id, workout: workout) }
            .onAppear { index = entries.firstIndex { $0.currentSet != nil } ?? 0 }
        }
    }

    @ViewBuilder private func content(_ e: WorkoutExercise) -> some View {
        VStack(spacing: 14) {
            HStack {
                Button { index -= 1 } label: { Image(systemName: "chevron.left") }.disabled(index == 0)
                VStack(spacing: 2) {
                    MuscleTag(muscle: e.muscle)
                    Text(e.exerciseName).font(.title2.bold()).multilineTextAlignment(.center)
                    let r = goal.reps(compound: e.isCompound)
                    Text("\(e.equipment) · \(r.lowerBound)–\(r.upperBound) reps · RIR \(goal.targetRIR)").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                Button { index += 1 } label: { Image(systemName: "chevron.right") }.disabled(index >= entries.count - 1)
            }
            .font(.title3.weight(.semibold))

            HStack(spacing: 6) {
                ForEach(Array(e.sortedSets.enumerated()), id: \.element.id) { i, s in
                    Text(s.done ? "✓" : "\(i + 1)").font(.footnote.weight(.semibold))
                        .frame(width: 30, height: 30)
                        .background(s.done ? Color.red : Color(.tertiarySystemFill), in: Circle())
                        .overlay(Circle().stroke(s.id == e.currentSet?.id ? Color.red : .clear, lineWidth: 2).padding(-3))
                }
            }

            if timer.isRunning { restPanel(next: e.currentSet) }
            else if let s = e.currentSet { SetPanel(set: s, compound: e.isCompound, range: goal.reps(compound: e.isCompound)) { log(s, e) } }

            if e.currentSet == nil {
                VStack(spacing: 10) {
                    Label("\(e.exerciseName) done", systemImage: "checkmark.circle.fill").font(.headline)
                    if index < entries.count - 1 {
                        Button { index += 1 } label: { Text("Next: \(entries[index + 1].exerciseName)").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    } else {
                        Button { dismiss() } label: { Text("Back to workout").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                }
                .card()
            } else if index < entries.count - 1 {
                Text("Then: \(entries[index + 1].exerciseName)").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private func restPanel(next: SetLog?) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { tl in
            let left = timer.remaining(at: tl.date)
            VStack(spacing: 12) {
                ZStack {
                    RestRing(elapsed: timer.elapsed(at: tl.date), target: timer.target, lineWidth: 14).frame(width: 210, height: 210)
                    VStack(spacing: 2) {
                        Text("RESTING").font(.caption).foregroundStyle(.secondary)
                        Text(left < 0 ? "+" + fmtTime(-left) : fmtTime(left))
                            .font(.system(size: 54, weight: .heavy).monospacedDigit()).foregroundStyle(left < 0 ? Color.orange : Color.primary)
                        Text(left < 0 ? "Over your rest — go!" : "suggested \(fmtTime(timer.target))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text("Rest time").foregroundStyle(.secondary)
                    Spacer()
                    Text(fmtTime(timer.target)).bold().monospacedDigit()
                }
                .font(.subheadline)
                Slider(value: Binding(get: { Double(timer.target) }, set: { timer.setTarget(Int($0)) }), in: 30...300, step: 15)
                HStack(spacing: 8) {
                    Button { timer.setTarget(timer.target - 15) } label: { Text("−15s").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                    Button { timer.stop() } label: { Text("End rest").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                    Button { timer.setTarget(timer.target + 15) } label: { Text("+15s").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                }
                .controlSize(.large)
                if let s = next {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("UP NEXT").font(.caption).foregroundStyle(.secondary)
                        Text("Set \(s.order + 1) · \(fmtWeight(s.weight)) lbs × \(s.reps) · RIR \(s.rir)").font(.headline)
                    }
                    .card()
                }
            }
        }
    }

    private func log(_ s: SetLog, _ e: WorkoutExercise) {
        if let m = Store.toggle(s, in: e, workout: workout, timer: timer, ctx) { feedback = MuscleID(id: m) }
    }
}

struct SetPanel: View {
    @Bindable var set: SetLog
    let compound: Bool
    let range: ClosedRange<Int>
    var onLog: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            stepper(value: fmtWeight(set.weight), label: "lbs · last \(set.prevText)",
                    minus: { set.weight = max(0, set.weight - (compound ? 5 : 2.5)) },
                    plus: { set.weight += compound ? 5 : 2.5 })
            stepper(value: "\(set.reps)", label: "reps · target \(range.lowerBound)–\(range.upperBound)",
                    minus: { set.reps = max(0, set.reps - 1) }, plus: { set.reps += 1 })
            Picker("Reps in reserve", selection: $set.rir) {
                ForEach(0..<5) { Text($0 == 4 ? "4+" : "\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            Text("Reps in reserve").font(.caption).foregroundStyle(.secondary)
            Button(action: onLog) { Label("Log set", systemImage: "checkmark").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 40) }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }
    }

    private func stepper(value: String, label: String, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack {
            Button(action: minus) { Image(systemName: "minus").frame(width: 48, height: 48) }.buttonStyle(.bordered).clipShape(Circle())
            VStack(spacing: 0) {
                Text(value).font(.system(size: 36, weight: .heavy).monospacedDigit())
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            Button(action: plus) { Image(systemName: "plus").frame(width: 48, height: 48) }.buttonStyle(.bordered).clipShape(Circle())
        }
        .card()
    }
}
