import CoreLocation
import PhotosUI
import SwiftData
import SwiftUI
import UserNotifications

struct EquipmentGrid: View {
    @Bindable var gym: Gym
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(Equipment.all, id: \.self) { e in
                let on = gym.equipment.contains(e)
                Button {
                    if on { gym.equipment.removeAll { $0 == e } } else { gym.equipment.append(e) }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: Equipment.icon(e)).font(.title3)
                        Text(e).font(.caption.weight(.medium)).multilineTextAlignment(.center).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, minHeight: 70)
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(on ? Color.accent : .clear, lineWidth: 2))
                    .overlay(alignment: .topTrailing) {
                        if on { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.accent).padding(5) }
                    }
                }
                .buttonStyle(.plain) // each tile is its own tap target inside a List row
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct GymSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Gym.name) private var gyms: [Gym]
    @Query private var workouts: [Workout]
    @AppStorage(Prefs.gym) private var gymName = ""
    @State private var naming = false
    @State private var newName = ""
    @State private var locationNote: String?
    @State private var machineName = ""
    @State private var machineKind = "Cables"
    @State private var addingMachine = false

    var body: some View {
        NavigationStack {
            List {
                Section("Saved gyms") {
                    ForEach(gyms) { g in
                        Button { gymName = g.name } label: {
                            HStack {
                                Image(systemName: gyms.current(gymName) === g ? "largecircle.fill.circle" : "circle").foregroundStyle(Color.accent)
                                VStack(alignment: .leading) {
                                    Text(g.name + (g.isBase ? " · home base" : "")).foregroundStyle(.primary)
                                    Text("Last used \(g.lastUsed?.formatted(date: .abbreviated, time: .omitted) ?? "never") · \(g.equipment.count) equipment")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete { idx in for i in idx where !gyms[i].isBase { ctx.delete(gyms[i]) } }
                    Button { newName = ""; naming = true } label: { Label("Add gym", systemImage: "plus") }
                }
                if let g = gyms.current(gymName) {
                    Section {
                        EquipmentGrid(gym: g).listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    } header: {
                        HStack {
                            Text("What \(g.name) has")
                            Spacer()
                            Button(g.equipment.count == Equipment.all.count ? "Clear all" : "Select all") {
                                g.equipment = g.equipment.count == Equipment.all.count ? [] : Equipment.all
                            }
                            .textCase(nil)
                        }
                    }
                    machinesSection(g)
                    Section {
                        Button {
                            Places.shared.here { loc in
                                guard let loc else { locationNote = "Couldn't get your location. Check Settings › Lifta › Location."; return }
                                g.latitude = loc.coordinate.latitude
                                g.longitude = loc.coordinate.longitude
                                try? ctx.save()
                                Places.shared.refresh()
                                locationNote = "Saved. Lifta switches to \(g.name) when you arrive."
                            }
                        } label: { Label(g.latitude == nil ? "I'm at \(g.name) now: save its location" : "Update location to here", systemImage: "location") }
                    } header: { Text("Location") } footer: {
                        Text(locationNote ?? (g.latitude == nil ? "Save it once and Lifta spots this gym by GPS. Needs location set to Always."
                                                               : "Saved. Lifta switches to \(g.name) when you arrive."))
                    }
                    if !g.isBase { calibration(g) }
                }
            }
            .navigationTitle("Gym")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { try? ctx.save(); dismiss() } } }
            .alert("New gym", isPresented: $naming) {
                TextField("Name", text: $newName)
                Button("Add") {
                    let n = newName.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty, gyms.named(n) == nil else { return }
                    ctx.insert(Gym(name: n, equipment: []))
                    gymName = n
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    @ViewBuilder private func machinesSection(_ g: Gym) -> some View {
        Section {
            ForEach(g.machines.keys.sorted(), id: \.self) { name in
                HStack {
                    Image(systemName: Equipment.icon(g.machines[name] ?? "")).foregroundStyle(Color.accent).frame(width: 28)
                    VStack(alignment: .leading) {
                        Text(name)
                        Text("Counts as \(g.machines[name] ?? "")").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { idx in let keys = g.machines.keys.sorted(); for i in idx { g.machines[keys[i]] = nil } }
            Button { machineName = ""; addingMachine = true } label: { Label("Add machine", systemImage: "plus") }
        } header: { Text("Your machines") } footer: {
            Text("Add machines by name, like a dual pulley cable. Exercises for the type it counts as unlock here, and new exercises can use it.")
        }
        .sheet(isPresented: $addingMachine) {
            NavigationStack {
                Form {
                    TextField("Name, e.g. Dual pulley cable", text: $machineName)
                    Picker("Counts as", selection: $machineKind) { ForEach(Equipment.all, id: \.self) { Text($0) } }
                }
                .navigationTitle("New machine")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { addingMachine = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") {
                            let n = machineName.trimmingCharacters(in: .whitespaces)
                            g.machines[n] = machineKind
                            if !g.equipment.contains(machineKind) { g.equipment.append(machineKind) }
                            addingMachine = false
                        }
                        .disabled(machineName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    @ViewBuilder private func calibration(_ g: Gym) -> some View {
        let machines = g.equipment.filter { !Equipment.free.contains($0) }
        let base = gyms.first(where: \.isBase)?.name ?? "home base"
        if !machines.isEmpty {
            Section {
                ForEach(machines, id: \.self) { m in
                    let f = g.calibration[m] ?? 1
                    HStack {
                        VStack(alignment: .leading) {
                            Text(m)
                            Text(f == 1 ? "Same as \(base)" : "100 lbs here ≈ \(Int(100 * f)) lbs there").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Stepper("\(Int((f * 100).rounded()))%", value: Binding(get: { f }, set: { g.calibration[m] = ($0 * 100).rounded() / 100 }),
                                in: 0.3...2, step: 0.05)
                            .fixedSize()
                    }
                    .swipeActions {
                        if let est = Store.estimateFactor(m, gym: g, workouts: workouts, gyms: gyms) {
                            Button("Use \(Int(est * 100))%") { g.calibration[m] = est }.tint(Color.accent)
                        }
                    }
                }
            } header: {
                Text("Machine weights vs \(base)")
            } footer: {
                Text("Machines differ between gyms. Swipe a row to use the estimate from sets you've done at both gyms. Free weights are the same everywhere.")
            }
        }
    }
}

struct GoalForm: View {
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.height) private var height = ""
    @AppStorage(Prefs.goalWeight) private var goalWeight = 0.0
    var body: some View {
        Section {
            ForEach(Goal.allCases) { g in
                Button { goalRaw = g.rawValue } label: {
                    HStack {
                        Image(systemName: goalRaw == g.rawValue ? "largecircle.fill.circle" : "circle").foregroundStyle(Color.accent)
                        VStack(alignment: .leading) {
                            Text(g.title).foregroundStyle(.primary)
                            let c = g.reps(compound: true), i = g.reps(compound: false)
                            Text("Compounds \(c.lowerBound)–\(c.upperBound) reps · isolation \(i.lowerBound)–\(i.upperBound) · RIR \(g.targetRIR)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } footer: { Text("Sets rep ranges, rest and which templates are suggested.") }
        if Goal(rawValue: goalRaw)?.tracksBody == true {
            Section {
                HStack { Text("Height"); Spacer(); TextField("5'11\"", text: $height).multilineTextAlignment(.trailing) }
                HStack {
                    Text("Goal weight"); Spacer()
                    TextField("lbs", value: $goalWeight, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                    Text("lbs").foregroundStyle(.secondary)
                }
            } header: { Text("Body") } footer: {
                Text("You'll get a weigh-in and photo prompt after workouts. Skip it at the gym and do it from Check-in at home.")
            }
        }
    }
}

struct GoalSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List { GoalForm() }
                .navigationTitle("Your goal")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Weigh-in, progress photos and measurements. After a workout it also asks how the pump was.
struct CheckInSheet: View {
    var workout: Workout? = nil
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \BodyLog.date, order: .reverse) private var logs: [BodyLog]
    @State private var weight: Double?
    @State private var photos: [BodyLog] = []
    @State private var measures: [String: Double] = [:]
    @State private var pump: [String: Int] = [:]
    /// What Lifta thinks the pump was, shown faintly until you rate it.
    @State private var guess: [String: Int] = [:]

    private var muscles: [String] {
        var seen: [String] = []
        for e in workout?.sortedEntries ?? [] where !seen.contains(e.muscle) && e.sets.contains(where: \.done) { seen.append(e.muscle) }
        return seen
    }

    var body: some View {
        NavigationStack {
            Form {
                if let w = workout, !muscles.isEmpty {
                    Section {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                            ForEach(muscles, id: \.self) { m in
                                VStack(spacing: 6) {
                                    MusclePic(muscle: m)
                                    Text(m).font(.caption.weight(.semibold))
                                    HStack(spacing: 4) {
                                        ForEach(1...5, id: \.self) { n in
                                            Button { pump[m] = n } label: {
                                                Circle().fill(pumpDot(n, m)).frame(width: 14, height: 14)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel("\(m) pump \(n) of 5")
                                        }
                                    }
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity)
                                .background(Color(.tertiarySystemFill).opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                        .padding(.vertical, 4)
                    } header: { Text("Pump · \(w.name)") } footer: { Text("1 = barely felt it, 5 = skin-tight. Faint dots are Lifta's guess from your sets, reps and rest; your rating teaches it.") }
                }
                Section("Weight") {
                    HStack {
                        TextField("lbs", value: $weight, format: .number).keyboardType(.decimalPad).font(.title2.bold())
                        Text("lbs").foregroundStyle(.secondary)
                    }
                    if let last = logs.first(where: { $0.weight != nil }), let w = last.weight {
                        Text("Last: \(fmtWeight(w)) lbs on \(last.date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    PhotoBatch(added: $photos, workoutStart: workout?.start, defaultTag: muscles.first.map(PhotoTag.forMuscle) ?? "Front", muscles: muscles)
                } header: { Text("Progress photos") } footer: {
                    Text("Same spot, same light, same time of day makes the comparison fair.")
                }
                Section {
                    ForEach(Measurement.names, id: \.self) { n in
                        HStack {
                            Text(n)
                            Spacer()
                            TextField("—", value: Binding(get: { measures[n] }, set: { measures[n] = $0 }), format: .number)
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                            Text("in").foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("Measurements (optional)") }
            }
            .keyboardDone()
            .navigationTitle(workout == nil ? "Check-in" : "Post-workout check-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(weight == nil && photos.isEmpty && measures.isEmpty && pump.isEmpty)
                }
            }
            .onAppear {
                weight = logs.first(where: { $0.weight != nil })?.weight
                pump = workout?.pump ?? [:]
                if let w = workout {
                    let past = Store.all(Workout.self, ctx).filter { $0.end != nil }.sorted { $0.start > $1.start }
                    for m in muscles { guess[m] = RecoveryData.pump(w, m, history: past) }
                }
            }
        }
    }

    private func pumpDot(_ n: Int, _ m: String) -> Color {
        if let rated = pump[m] { return n <= rated ? Color.accent : Color(.tertiarySystemFill) }
        return n <= guess[m, default: 0] ? Color.accent.opacity(0.35) : Color(.tertiarySystemFill)
    }

    private func save() {
        let lastWeight = logs.first(where: { $0.weight != nil })?.weight
        if let weight, weight != lastWeight || !Calendar.current.isDateInToday(logs.first(where: { $0.weight != nil })?.date ?? .distantPast) {
            ctx.insert(BodyLog(weight: weight, photo: nil))
            HealthSync.syncAll(ctx)
        }
        for (n, v) in measures { ctx.insert(Measurement(name: n, value: v)) }
        if let workout, !pump.isEmpty { workout.pump = pump }
        try? ctx.save()
        dismiss()
    }
}

struct FeedbackSheet: View {
    let muscle: String
    let workout: Workout
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var answers: [Int?] = [nil, nil, nil, nil]
    @State private var result: String?

    var body: some View {
        let m = muscle.lowercased()
        let qs: [(String, String, [String])] = [
            ("Joint pain", "How did your joints feel during \(m) work?", ["None", "Low", "Moderate", "A lot"]),
            ("\(muscle) soreness", "How sore did your \(m) get after last time?", ["Never sore", "Healed early", "Healed on time", "Still sore"]),
            ("\(muscle) pump", "How much of a pump did you get today?", ["Low", "Moderate", "Amazing"]),
            ("\(muscle) volume", "How was the number of hard sets?", ["Not enough", "Just right", "Pushed limits", "Too much"]),
        ]
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Takes 5 seconds. Used to set next time's sets.").font(.subheadline).foregroundStyle(.secondary)
                    ForEach(qs.indices, id: \.self) { qi in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(qs[qi].0).font(.headline)
                            Text(qs[qi].1).font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(qs[qi].2.indices, id: \.self) { oi in
                                    Button { answers[qi] = oi } label: {
                                        Text(qs[qi].2[oi]).font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .foregroundStyle(answers[qi] == oi ? Color.white : Color.primary)
                                            .background(answers[qi] == oi ? Color.accent : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                                    }
                                }
                            }
                        }
                    }
                    if let result { Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                }
                .padding()
            }
            .navigationTitle("\(muscle) feedback")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Skip") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        result = Store.applyFeedback(muscle: muscle, joint: answers[0] ?? 0, sore: answers[1] ?? 2, pump: answers[2] ?? 1,
                                                     volume: answers[3] ?? 1, workout: workout, ctx)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { dismiss() }
                    }
                    .disabled(answers.contains { $0 == nil } || result != nil)
                }
            }
        }
        .presentationDetents([.large])
    }
}

struct FinishSheet: View {
    let workout: Workout
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(RestTimer.self) private var timer
    @State private var checkIn = false
    @State private var photos: [BodyLog] = []

    var body: some View {
        let rests = workout.allSets.compactMap(\.restTaken)
        let longest = workout.entries.flatMap { e in e.sets.compactMap { s in s.restTaken.map { ($0, e.exerciseName) } } }.max { $0.0 < $1.0 }
        let m = workout.minutes
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        StatTile(value: "\(workout.doneSets)", label: "sets logged")
                        StatTile(value: m < 60 ? "\(m)" : String(format: "%d:%02d", m / 60, m % 60), label: m < 60 ? "minutes" : "hr:min")
                        StatTile(value: rests.isEmpty ? "—" : fmtTime(rests.reduce(0, +) / rests.count), label: "avg rest")
                    }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if let l = longest {
                    Section { HStack { Text("Longest rest"); Spacer(); Text("\(fmtTime(l.0)) on \(l.1)").foregroundStyle(.orange) } }
                }
                Section {
                    PhotoBatch(added: $photos, workoutStart: workout.start, defaultTag: workout.sortedEntries.first.map { PhotoTag.forMuscle($0.muscle) } ?? "Front",
                               muscles: workout.sortedEntries.map(\.muscle))
                } header: { Text("Photos · add now or later") } footer: {
                    Text("You can also add photos to this workout later from Progress › History.")
                }
                Section("Post-workout") {
                    Button { checkIn = true } label: { Label("Check in now: pump, weight, photos", systemImage: "scalemass") }
                    Button { remindLater(); finish() } label: {
                        Label(Places.homeSet ? "Remind me when I get home" : "Remind me in an hour", systemImage: "house")
                    }
                }
                Section {
                    if workout.doneSets == 0 {
                        Button(role: .destructive) { timer.stop(); Store.deleteWorkout(workout, ctx); dismiss() } label: {
                            Text("Discard empty workout").bold().frame(maxWidth: .infinity)
                        }
                    } else {
                        Button { finish() } label: { Text("Save workout").bold().frame(maxWidth: .infinity) }
                    }
                } footer: {
                    if workout.doneSets == 0 { Text("No sets were logged, so there's nothing to save.") }
                }
            }
            .navigationTitle("Workout done")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Keep going") { dismiss() } } }
            .sheet(isPresented: $checkIn) { CheckInSheet(workout: workout) }
            .onAppear { timer.stop() } // rest doesn't count once you're finishing
        }
    }

    private func finish() {
        timer.stop()
        Store.finish(workout, ctx)
        HealthSync.syncAll(ctx)
        Ads.shared.workoutFinished()
        Task { await Crew.shared.share(ctx) }
        dismiss()
    }

    /// With a home location set, the geofence asks when you arrive; otherwise a one-hour reminder.
    private func remindLater() {
        guard !Places.homeSet || Places.shared.status != .authorizedAlways else { return }
        Places.notify("checkin", "Post-workout check-in", "How was the pump? Log your weight and photos.", checkIn: true, after: 3600)
    }
}
