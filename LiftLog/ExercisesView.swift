import SwiftData
import SwiftUI

struct ExercisesView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Exercise.name) private var all: [Exercise]
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.gym) private var gymName = ""
    @State private var query = ""
    @State private var muscle = "All"
    @State private var onlyHere = true
    @State private var adding = false

    var body: some View {
        let gym = gyms.current(gymName)
        NavigationStack {
            List {
                // A few quick filters, the rest in a dropdown; gym filter on the right.
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(quick, id: \.self) { m in chip(m) }
                            if !quick.contains(muscle) { chip(muscle) }
                        }
                    }
                    Menu {
                        Picker("Muscle", selection: $muscle) {
                            ForEach(["All", "Liked"] + muscleOrder, id: \.self) { Text($0).tag($0) }
                        }
                        Toggle("Only what \(gym?.name ?? "this gym") has", isOn: $onlyHere)
                    } label: {
                        Label("Filters", systemImage: onlyHere ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .labelStyle(.iconOnly).font(.title2)
                    }
                    .accessibilityLabel("Filters")
                }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                let swaps = all.filter { $0.replacedBy != nil }
                if !swaps.isEmpty && muscle == "All" && query.isEmpty {
                    Section("Your swaps") {
                        ForEach(swaps) { ex in
                            HStack {
                                Text("\(ex.replacedBy ?? "")").bold() + Text(" instead of \(ex.name)").foregroundColor(.secondary)
                                Spacer()
                                Button("Undo") { ex.replacedBy = nil }.buttonStyle(.borderless)
                            }
                            .font(.subheadline)
                        }
                    }
                }
                ForEach(muscleOrder.filter { muscle == "All" || muscle == "Liked" || $0 == muscle }, id: \.self) { m in
                    let xs = all.filter { $0.muscle == m && matches($0) && (muscle != "Liked" || $0.liked) && (!onlyHere || gym?.has($0.equipment) != false) }
                    if !xs.isEmpty {
                        Section("\(m) · \(xs.count)") {
                            ForEach(xs) { ex in
                                NavigationLink { HowToView(exercise: ex) } label: {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            HStack(spacing: 4) {
                                                if ex.liked { Image(systemName: "heart.fill").font(.caption).foregroundStyle(Color.accent) }
                                                Text(ex.name)
                                                if ex.isCustom { Text("YOURS").font(.caption2.bold()).padding(.horizontal, 5).background(.quaternary, in: Capsule()) }
                                            }
                                            Text("\(ex.equipment.isEmpty ? "Bodyweight" : ex.equipment) · rest \(fmtTime(ex.restSeconds))").font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if let w = Store.currentWeight(ex, at: gym, gyms: gyms, ctx) {
                                            Text(w).font(.subheadline.weight(.semibold).monospacedDigit())
                                        }
                                    }
                                }
                                .opacity(gym?.has(ex.equipment) == false ? 0.4 : 1)
                                .swipeActions(edge: .leading) {
                                    Button { ex.liked.toggle() } label: { Label(ex.liked ? "Unlike" : "Like", systemImage: ex.liked ? "heart.slash" : "heart") }.tint(Color.accent)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search \(all.count) exercises")
            .navigationTitle("Exercises")
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Spacer()
                    Button { adding = true } label: {
                        Label("New exercise", systemImage: "plus").font(.subheadline.bold()).padding(.horizontal, 18).frame(height: 48)
                            .foregroundStyle(Color.onAccent).background(Color.accent, in: Capsule()).shadow(radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20).padding(.bottom, 8)
            }
            .sheet(isPresented: $adding) { NewExerciseSheet() }
        }
    }

    private func matches(_ e: Exercise) -> Bool { ExerciseSearch.matches(e.name, query) }

    private let quick = ["All", "Liked", "Chest", "Back", "Shoulders", "Quads"]

    private func chip(_ m: String) -> some View {
        Button { muscle = m } label: {
            Text(m).font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                .foregroundStyle(m == muscle ? Color.onAccent : Color.primary)
                .background(m == muscle ? Color.accent : Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.borderless)
    }
}

struct ExercisePicker: View {
    var onPick: (Exercise) -> Void
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Exercise.name) private var all: [Exercise]
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.gym) private var gymName = ""
    @State private var query = ""
    @State private var onlyHere = true
    @State private var creating = false

    var body: some View {
        let gym = gyms.current(gymName)
        NavigationStack {
            List {
                Toggle("Only what \(gym?.name ?? "this gym") has", isOn: $onlyHere)
                ForEach(muscleOrder, id: \.self) { m in
                    let xs = all.filter { $0.muscle == m && ExerciseSearch.matches($0.name, query)
                        && (!onlyHere || gym?.has($0.equipment) != false) }.sorted { $0.liked && !$1.liked }
                    if !xs.isEmpty {
                        Section(m) {
                            ForEach(xs) { ex in
                                Button { onPick(ex); dismiss() } label: {
                                    HStack(spacing: 10) {
                                        MiniBody(muscle: ex.muscle, pattern: ex.pattern, size: 34)
                                        VStack(alignment: .leading) {
                                            HStack(spacing: 4) {
                                                if ex.liked { Image(systemName: "heart.fill").font(.caption).foregroundStyle(Color.accent) }
                                                Text(ex.name).foregroundStyle(.primary)
                                            }
                                            Text(ex.equipment.isEmpty ? "Bodyweight" : ex.equipment).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query)
            .navigationTitle("Add exercise")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button { creating = true } label: { Label("New exercise", systemImage: "plus") } }
            }
            .sheet(isPresented: $creating) { NewExerciseSheet() }
        }
    }
}

struct NewExerciseSheet: View {
    @Environment(\.modelContext) private var ctx
    @Query private var gyms: [Gym]
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var muscle = "Chest"
    @State private var equipment = "Dumbbells"
    @State private var compound = false
    @State private var rest = 90

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Picker("Muscle", selection: $muscle) { ForEach(muscleOrder, id: \.self) { Text($0) } }
                Picker("Equipment", selection: $equipment) { ForEach([""] + Equipment.all + Array(Set(gyms.flatMap(\.machines.keys))).sorted(), id: \.self) { Text($0.isEmpty ? "Bodyweight" : $0) } }
                Toggle("Compound lift", isOn: $compound)
                Stepper("Rest \(fmtTime(rest))", value: $rest, in: 30...300, step: 15)
            }
            .navigationTitle("New exercise")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let pattern = ["Chest": "bench", "Back": "pull", "Shoulders": "raise", "Quads": "squat",
                                       "Hamstrings": "hinge", "Triceps": "push", "Biceps": "curl"][muscle] ?? "curl"
                        let ex = Exercise(name.trimmingCharacters(in: .whitespaces), muscle, equipment, rest: rest, compound: compound, pattern: pattern)
                        ex.isCustom = true
                        ex.liked = true
                        ctx.insert(ex)
                        try? ctx.save()
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

struct HowToView: View {
    @Bindable var exercise: Exercise
    /// Today's working weight, for warm-up suggestions.
    var workWeight: Double? = nil
    var onSwap: (() -> Void)? = nil
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Gym.name) private var gyms: [Gym]

    var body: some View {
        let text = HowTo.text[exercise.pattern] ?? HowTo.text["curl"]!
        List {
            Section {
                ExerciseMediaView(exercise: exercise)
                HStack(spacing: 12) {
                    BodyFigure(side: MuscleMap.side(for: [exercise.muscle]),
                               heat: MuscleMap.heat(Dictionary(uniqueKeysWithValues: MuscleMap.helpers(muscle: exercise.muscle, pattern: exercise.pattern).map { ($0, 0.3) }))
                                .merging(MuscleMap.heat([exercise.muscle: 1])) { _, b in b })
                        .frame(width: 70, height: 120)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Works").font(.caption.bold()).foregroundStyle(.secondary)
                        MuscleTag(muscle: exercise.muscle)
                        let helpers = MuscleMap.helpers(muscle: exercise.muscle, pattern: exercise.pattern)
                        if !helpers.isEmpty { Text("Helpers: " + helpers.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if let onSwap {
                    Button(action: onSwap) { Label("Swap for a different exercise", systemImage: "arrow.left.arrow.right") }
                }
            }
            Section {
                TextField("Seat height, grip, tempo (3-1-1)…", text: $exercise.note, axis: .vertical)
            } header: { Text("Your note") } footer: { Text("Shows while you log this exercise.") }
            if let tip = HowTo.setup[exercise.name] ?? Seed.howTo[exercise.name] {
                Section("Set up") { Label(tip, systemImage: "slider.horizontal.3").foregroundStyle(.primary) }
            }
            if exercise.isCompound, let w = workWeight ?? Store.lastSession(exercise.name, ctx)?.sets.first?.weight {
                let ws = Warmup.sets(work: w, equipment: exercise.equipment)
                if !ws.isEmpty {
                    Section {
                        Text(ws.map { "\(fmtWeight($0.weight)) × \($0.reps)" }.joined(separator: "  ·  ")).font(.body.monospacedDigit())
                    } header: { Text("Warm-up before \(fmtWeight(w)) lbs") } footer: {
                        Text("Easy reps, short rests. Only before the first exercise for this muscle.")
                    }
                }
            }
            Section {
                Picker("Left / right", selection: $exercise.weakSide) {
                    Text("Even").tag(String?.none)
                    Text("Left weaker").tag(String?.some("Left"))
                    Text("Right weaker").tag(String?.some("Right"))
                }
            } footer: {
                Text(exercise.weakSide.map(WeakSide.tip) ?? "If one side can't keep up, mark it and Lifta reminds you to lead with it and match reps.")
            }
            let recent = Store.entries(exercise.name, ctx).filter { $0.workout?.end != nil && $0.sets.contains(where: \.isHard) }
                .sorted { ($0.workout?.start ?? .distantPast) > ($1.workout?.start ?? .distantPast) }.prefix(5)
            if !recent.isEmpty {
                Section("Recent sessions") {
                    ForEach(Array(recent)) { e in
                        HStack {
                            Text(e.workout?.start.formatted(date: .abbreviated, time: .omitted) ?? "")
                            Spacer()
                            Text(e.sortedSets.filter(\.isHard).map { "\(fmtWeight($0.weight))×\($0.reps)" }.joined(separator: ", "))
                                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Setup") {
                ForEach(Array(text.setup.enumerated()), id: \.offset) { i, t in
                    Label { Text(t) } icon: { Text("\(i + 1)").bold().foregroundStyle(Color.accent) }
                }
            }
            Section("Cues") {
                ForEach(text.cues, id: \.self) { t in Label(t, systemImage: "checkmark.circle").foregroundStyle(.primary) }
            }
            Section("Your numbers by gym") {
                let here = gyms.filter { $0.has(exercise.equipment) }
                if here.isEmpty { Text("None of your gyms have \(exercise.equipment)").foregroundStyle(.secondary) }
                ForEach(here) { g in
                    HStack {
                        Text(g.name)
                        Spacer()
                        Text(Store.currentWeight(exercise, at: g, gyms: gyms, ctx) ?? "—").bold().monospacedDigit()
                    }
                }
            }
        }
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { exercise.liked.toggle() } label: { Image(systemName: exercise.liked ? "heart.fill" : "heart") }
                    .tint(Color.accent).accessibilityLabel(exercise.liked ? "Unlike" : "Like")
            }
        }
    }
}

/// Pick a replacement for an exercise mid-workout. Liked ones first.
struct SwapSheet: View {
    let entry: WorkoutExercise
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Exercise.name) private var all: [Exercise]
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.gym) private var gymName = ""
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @State private var always = false

    var body: some View {
        let gym = gyms.current(gymName)
        let alts = all.filter { $0.muscle == entry.muscle && $0.name != entry.exerciseName && gym?.has($0.equipment) != false }
            .sorted { $0.liked && !$1.liked }
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: $always) {
                        VStack(alignment: .leading) {
                            Text("Always use the new one")
                            Text("Plans will use it instead of \(entry.exerciseName) from now on").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tint(Color.accent)
                }
                if let ladder = Progressions.ladder(for: entry.exerciseName) {
                    Section {
                        ForEach(ladder, id: \.self) { name in
                            let ex = all.first { $0.name == name }
                            let here = name == entry.exerciseName
                            Button {
                                guard let ex, !here else { return }
                                Store.swap(entry, to: ex, always: always, gym: gym, goal: Goal(rawValue: goalRaw) ?? .hypertrophy, ctx)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(name).foregroundStyle(here ? Color.accent : .primary).fontWeight(here ? .semibold : .regular)
                                    Spacer()
                                    if here { Text("Now").font(.caption.bold()).foregroundStyle(Color.accent) }
                                    else if name == Progressions.easier(than: entry.exerciseName) { Text("Easier").font(.caption.bold()).foregroundStyle(.green) }
                                    else if name == Progressions.harder(than: entry.exerciseName) { Text("Harder").font(.caption.bold()).foregroundStyle(.orange) }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .disabled(ex == nil || (ex.map { gym?.has($0.equipment) == false } ?? true))
                        }
                    } header: { Text("Too hard? Too easy?") } footer: {
                        Text("Easiest at the top. Hit the top of your rep range two sessions in a row, then move down a step.")
                    }
                }
                Section("\(entry.muscle) at \(gym?.name ?? "your gym")") {
                    ForEach(alts) { ex in
                        HStack {
                            Button {
                                Store.swap(entry, to: ex, always: always, gym: gym, goal: Goal(rawValue: goalRaw) ?? .hypertrophy, ctx)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(ex.name).foregroundStyle(.primary)
                                    Text(Store.currentWeight(ex, at: gym, gyms: gyms, ctx).map { "Last \($0)" } ?? (ex.equipment.isEmpty ? "Bodyweight" : ex.equipment))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            Button { ex.liked.toggle() } label: {
                                Image(systemName: ex.liked ? "heart.fill" : "heart").foregroundStyle(Color.accent).frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless).accessibilityLabel(ex.liked ? "Unlike" : "Like")
                        }
                    }
                }
            }
            .navigationTitle("Swap \(entry.exerciseName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

enum HowTo {
    /// Machine and bench settings for specific exercises.
    static let setup: [String: String] = [
        "Incline Dumbbell Press": "Set the bench to 30°, usually the 2nd or 3rd notch. Steeper turns it into a shoulder press.",
        "Incline Barbell Bench": "Set the bench to 30°. The bar should touch your upper chest, just under the collarbone.",
        "Smith Incline Press": "Bench at 30°, slid so the bar lands on your upper chest.",
        "Incline Dumbbell Curl": "Set the bench to 45–60° so your arms hang behind your body for a bigger stretch.",
        "Seated Dumbbell Press": "Set the bench to 80–90°, one notch back from straight up.",
        "Chest-Supported Row": "Set the bench to 30–45° and lie chest-down, chin just over the top.",
        "Spider Curl": "Set the bench to 45° and lie chest-down, arms hanging straight.",
        "Cable Fly": "Dual pulley: both handles at chest height. Lower them for upper chest, raise them for lower chest.",
        "Low-to-High Cable Fly": "Dual pulley: both handles at the bottom notch. Sweep up to eye level.",
        "Cable Lateral Raise": "One pulley at the bottom (or wrist height). Stand side-on and raise across your body.",
        "Cable Y-Raise": "Dual pulley: both at the bottom, cross the cables and raise in a Y.",
        "Face Pull": "Pulley at face height or a little higher, rope attachment.",
        "Cable Pushdown": "Pulley at the top, rope or straight bar.",
        "Overhead Cable Extension": "Pulley at the bottom or at hip height. Face away and press overhead.",
        "Rope Overhead Extension": "Pulley at chest height, face away, rope behind your head.",
        "Bayesian Curl": "Pulley at the bottom, face away and step forward so your arm is behind you.",
        "Cable Curl": "Pulley at the bottom, straight or EZ bar.",
        "Single-Arm Pulldown": "Pulley at the top, single handle. Kneel or sit facing it.",
        "Straight-Arm Pulldown": "Pulley at the top, rope or bar. Hinge forward slightly.",
        "Seated Cable Row": "Pulley at the bottom, close-grip handle.",
        "Lat Pulldown": "Thigh pad snug so you don't lift off the seat.",
        "Leg Press": "Feet mid-platform, shoulder width. Set the safeties so knees can bend past 90°.",
        "Hack Squat": "Shoulder pads snug, feet mid-platform. Release both safety handles before the first rep.",
        "Leg Extension": "Line the knee up with the pivot dot, ankle pad just above the feet.",
        "Seated Leg Curl": "Knee on the pivot, lap pad snug, ankle pad above the heels.",
        "Lying Leg Curl": "Knees just off the pad, ankle pad above the heels.",
        "Pec Deck": "Seat so the handles are at mid-chest. Arms slightly bent.",
        "Rear Delt Fly": "Pec deck facing the pad, handles at shoulder height.",
        "Machine Chest Press": "Seat so the handles line up with mid-chest.",
        "Machine Shoulder Press": "Seat so the handles start at shoulder height.",
        "Back Squat": "Rack the bar at mid-chest. Safeties just below your bottom position.",
        "Front Squat": "Rack the bar at upper-chest height. Safeties just below your bottom position.",
        "Barbell Bench Press": "Eyes under the bar. Safeties just above chest height.",
        "Hip Thrust": "Bench edge just under your shoulder blades. Pad on the bar.",
        "Preacher Curl": "Seat so your armpits sit on the top of the pad.",
    ]

    static let text: [String: (setup: [String], cues: [String])] = [
        "bench": (["Lie with eyes under the bar, feet flat on the floor", "Squeeze shoulder blades back and down", "Grip just outside shoulder width"],
                  ["Lower to mid-chest, elbows about 45°", "Press up and slightly back", "Keep your butt on the bench"]),
        "press": (["Bar at collarbone height in the rack", "Grip just outside shoulders", "Squeeze glutes, brace"],
                  ["Press straight up, move your head back", "Lock out over mid-foot", "Lower under control to the collarbone"]),
        "squat": (["Set the rack so the bar sits at mid-chest", "Bar on upper traps, feet shoulder width", "Brace hard before you unrack"],
                  ["Sit down between your heels", "Knees track over your toes", "Drive up through mid-foot"]),
        "raise": (["Pulley at hand height, or hold dumbbells at your sides", "Slight bend in the elbows", "Lean a little forward"],
                  ["Lead with the elbows, out to the side", "Stop around shoulder height", "Lower slowly, 2–3 seconds"]),
        "pull": (["Thigh pad snug on your legs", "Grip a little wider than shoulders", "Sit tall, chest up"],
                 ["Pull elbows down to your sides", "Bar to upper chest", "Let it back up to a full stretch"]),
        "row": (["Hinge until your torso is near 45°", "Grip shoulder width", "Brace your back flat"],
                ["Pull elbows back past your torso", "Squeeze shoulder blades", "Lower to a full stretch"]),
        "curl": (["Stand tall, elbows pinned at your sides", "Grip shoulder width"],
                 ["Move only at the elbow", "Squeeze at the top", "Full stretch at the bottom"]),
        "push": (["Pulley at the top, rope or bar attachment", "Elbows pinned at your sides"],
                 ["Push down until arms are straight", "Only the forearms move", "Control back up to chest height"]),
        "hinge": (["Bar at your hips, feet hip width", "Soft knees, keep them there"],
                  ["Push hips back, bar slides down your thighs", "Stop when hamstrings are stretched", "Squeeze glutes to stand up"]),
        "fly": (["Handles at chest height, one step forward of the stack", "Soft bend in the elbows, keep it fixed", "Chest up, shoulders down"],
                ["Hug a big tree: hands meet in front of your chest", "Feel the stretch across your chest at the back", "Elbows stay bent the same amount"]),
        "rearfly": (["Seat so handles are at shoulder height", "Chest against the pad", "Arms straight out in front"],
                    ["Sweep arms out to the sides", "Lead with the back of your hands", "Don't squeeze the shoulder blades together hard"]),
        "legext": (["Knee lined up with the machine's pivot", "Ankle pad just above the feet", "Hold the handles, hips down"],
                   ["Straighten your knees fully", "Pause and squeeze the quads at the top", "Lower slowly to a full bend"]),
        "seatcurl": (["Knee lined up with the pivot", "Lap pad snug on your thighs", "Ankle pad just above the heels"],
                     ["Pull your heels down and under", "Lean your torso forward a little for more stretch", "Return slowly to straight legs"]),
        "legcurl": (["Knees just off the end of the pad", "Ankle pad just above the heels", "Hips pressed into the pad"],
                    ["Curl heels toward your glutes", "Keep hips down, don't arch", "Lower slowly to almost straight"]),
        "thrust": (["Upper back on the bench edge, bar over the hip crease", "Feet flat, shins vertical at the top", "Use a pad on the bar"],
                   ["Tuck your chin, ribs down", "Drive through your heels until hips are level", "Squeeze glutes, don't arch your lower back"]),
        "shrug": (["Stand tall, weights at your sides", "Arms straight and relaxed"],
                  ["Lift shoulders straight up to your ears", "Pause one second at the top", "Don't roll the shoulders"]),
        "uprow": (["Grip about shoulder width", "Bar against your thighs"],
                  ["Lead with your elbows, up and out", "Stop when elbows reach shoulder height", "Bar stays close to your body"]),
        "dip": (["Grip the bars, arms locked out", "Lean slightly forward for chest, upright for triceps", "Bend knees and cross ankles"],
                ["Lower until shoulders are just below elbows", "Elbows travel back, not flared", "Press back up to lockout"]),
        "lunge": (["Dumbbells at your sides, stand tall", "Long step so both knees reach about 90°"],
                  ["Drop the back knee straight down", "Front knee tracks over the toes", "Drive through the front heel"]),
        "overhead": (["Rope or dumbbell overhead, back to the pulley", "Elbows pointing up, close to your head"],
                     ["Lower behind your head for a deep stretch", "Only the forearms move", "Extend fully overhead"]),
        "skull": (["Lie on a flat bench, bar over your shoulders", "Grip shoulder width or narrower"],
                  ["Bend at the elbow, bar toward the forehead", "Upper arms stay still, angled slightly back", "Extend back up without locking hard"]),
        "facepull": (["Pulley at face height, rope attachment", "Thumbs toward you, step back"],
                     ["Pull the rope toward your eyes", "Split the rope and rotate hands back", "Elbows high, at shoulder level"]),
        "seatrow": (["Feet on the platform, knees soft", "Sit tall, chest up", "Arms long to start"],
                    ["Pull handle to your belly button", "Squeeze shoulder blades back", "Let your shoulders reach forward on the way back"]),
        "pushup": (["Hands just outside shoulders", "Body in a straight line from head to heels"],
                   ["Lower your chest to the floor", "Elbows about 45° from your body", "Push the floor away"]),
        "nordic": (["Kneel on a pad, ankles anchored", "Body straight from knees to head"],
                   ["Lean forward as slowly as you can", "Catch yourself with your hands", "Push off lightly and pull back up with the hamstrings"]),
    ]
}

/// Animated stick figure moving between a start and end pose.
struct Figure: View {
    let pattern: String

    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { gc, size in
                let poses = Poses.get(pattern)
                let t = tl.date.timeIntervalSinceReferenceDate
                let p = (1 - cos(t / 2.6 * 2 * .pi)) / 2
                let s = min(size.width / 200, size.height / 146)
                let dx = (size.width - 200 * s) / 2
                func pt(_ k: String) -> CGPoint {
                    let a = poses.a[k] ?? .zero, b = poses.b[k] ?? .zero
                    return CGPoint(x: dx + (a.x + (b.x - a.x) * p) * s, y: (a.y + 6 + (b.y - a.y) * p) * s)
                }
                func line(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat, _ c: Color) {
                    var path = Path(); path.move(to: a); path.addLine(to: b)
                    gc.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: w * s, lineCap: .round))
                }
                func dot(_ c: CGPoint, _ r: CGFloat, _ col: Color) {
                    gc.fill(Path(ellipseIn: CGRect(x: c.x - r * s, y: c.y - r * s, width: 2 * r * s, height: 2 * r * s)), with: .color(col))
                }
                if ["bench", "skull", "legcurl", "thrust"].contains(pattern) {
                    gc.fill(Path(roundedRect: CGRect(x: dx + 40 * s, y: 96 * s, width: 120 * s, height: 6 * s), cornerRadius: 3 * s), with: .color(.gray))
                }
                line(CGPoint(x: dx + 20 * s, y: 142 * s), CGPoint(x: dx + 180 * s, y: 142 * s), 2, .gray.opacity(0.5))
                for (a, b) in Poses.limbs { line(pt(a), pt(b), 6, .primary) }
                dot(pt("h"), 9, .primary)
                switch poses.bar {
                case .dot: dot(pt("w1"), 7, Color.accent)
                case .ankle: dot(pt("a1"), 7, Color.accent)
                case .line: line(pt("w1"), pt("w2"), 5, Color.accent)
                case .hands: dot(pt("w1"), 6, Color.accent); dot(pt("w2"), 6, Color.accent)
                }
            }
        }
        .accessibilityLabel("Animated demo of the movement")
    }
}

enum Poses {
    enum Bar { case dot, line, hands, ankle }
    typealias Pose = [String: CGPoint]
    static let limbs = [("n", "hp"), ("hp", "k1"), ("k1", "a1"), ("hp", "k2"), ("k2", "a2"), ("n", "e1"), ("e1", "w1"), ("n", "e2"), ("e2", "w2")]

    private static func p(_ d: [String: (CGFloat, CGFloat)]) -> Pose { d.mapValues { CGPoint(x: $0.0, y: $0.1) } }
    /// Side view: both limbs overlap.
    private static func side(_ d: [String: (CGFloat, CGFloat)]) -> Pose {
        var r = p(d); r["k2"] = r["k1"]; r["a2"] = r["a1"]; r["e2"] = r["e1"]; r["w2"] = r["w1"]; return r
    }
    private static func stand(_ arms: [String: (CGFloat, CGFloat)]) -> Pose {
        p(["h": (100, 18), "n": (100, 32), "hp": (100, 78), "k1": (92, 106), "a1": (90, 134), "k2": (108, 106), "a2": (110, 134)]
            .merging(arms) { $1 })
    }

    static let bench = (side(["h": (150, 80), "n": (136, 84), "hp": (86, 86), "k1": (60, 78), "a1": (56, 120), "e1": (136, 58), "w1": (136, 34)]),
                        side(["h": (150, 80), "n": (136, 84), "hp": (86, 86), "k1": (60, 78), "a1": (56, 120), "e1": (120, 98), "w1": (132, 72)]))
    static let squat = (side(["h": (100, 18), "n": (100, 32), "hp": (100, 76), "k1": (100, 104), "a1": (100, 134), "e1": (86, 40), "w1": (94, 30)]),
                        side(["h": (112, 50), "n": (106, 62), "hp": (78, 92), "k1": (114, 98), "a1": (100, 134), "e1": (92, 70), "w1": (100, 60)]))
    static let raise = (stand(["e1": (90, 54), "w1": (88, 78), "e2": (110, 54), "w2": (112, 78)]),
                        stand(["e1": (76, 36), "w1": (54, 36), "e2": (124, 36), "w2": (146, 36)]))
    static let pull = (stand(["e1": (84, 18), "w1": (78, 4), "e2": (116, 18), "w2": (122, 4)]),
                       stand(["e1": (76, 52), "w1": (80, 32), "e2": (124, 52), "w2": (120, 32)]))
    static let curl = (stand(["e1": (90, 56), "w1": (90, 80), "e2": (110, 56), "w2": (110, 80)]),
                       stand(["e1": (90, 56), "w1": (86, 36), "e2": (110, 56), "w2": (114, 36)]))
    static let hinge = (side(["h": (100, 18), "n": (100, 32), "hp": (100, 76), "k1": (102, 104), "a1": (100, 134), "e1": (100, 54), "w1": (100, 76)]),
                        side(["h": (140, 44), "n": (128, 48), "hp": (94, 74), "k1": (104, 104), "a1": (100, 134), "e1": (126, 72), "w1": (124, 96)]))
    static let row = (hinge.1,
                      side(["h": (140, 44), "n": (128, 48), "hp": (94, 74), "k1": (104, 104), "a1": (100, 134), "e1": (108, 62), "w1": (118, 80)]))

    // Front view, arms sweep from wide to together (cable fly, pec deck).
    static let fly = (stand(["e1": (70, 38), "w1": (46, 44), "e2": (130, 38), "w2": (154, 44)]),
                      stand(["e1": (84, 46), "w1": (97, 52), "e2": (116, 46), "w2": (103, 52)]))
    // Seated, side view: knee straightens.
    static let legext = (p(["h": (86, 42), "n": (88, 54), "hp": (92, 96), "k1": (124, 96), "a1": (128, 132), "k2": (124, 96), "a2": (128, 132),
                            "e1": (92, 76), "w1": (104, 94), "e2": (92, 76), "w2": (104, 94)]),
                         p(["h": (86, 42), "n": (88, 54), "hp": (92, 96), "k1": (124, 96), "a1": (158, 92), "k2": (124, 96), "a2": (158, 92),
                            "e1": (92, 76), "w1": (104, 94), "e2": (92, 76), "w2": (104, 94)]))
    // Lying face down, side view: heel curls toward the glutes.
    static let legcurl = (side(["h": (154, 88), "n": (140, 94), "hp": (94, 94), "k1": (56, 94), "a1": (22, 94), "e1": (146, 112), "w1": (162, 114)]),
                          side(["h": (154, 88), "n": (140, 94), "hp": (94, 94), "k1": (56, 94), "a1": (62, 60), "e1": (146, 112), "w1": (162, 114)]))
    // Upper back on a bench, hips drive up.
    static let thrust = (side(["h": (160, 84), "n": (146, 92), "hp": (104, 118), "k1": (70, 100), "a1": (66, 134), "e1": (130, 106), "w1": (108, 114)]),
                         side(["h": (160, 84), "n": (146, 92), "hp": (106, 90), "k1": (70, 94), "a1": (66, 134), "e1": (128, 88), "w1": (108, 88)]))
    static let shrug = (stand(["e1": (88, 56), "w1": (86, 80), "e2": (112, 56), "w2": (114, 80)]),
                        stand(["n": (100, 26), "h": (100, 14), "e1": (88, 48), "w1": (86, 72), "e2": (112, 48), "w2": (114, 72)]))
    static let uprow = (stand(["e1": (90, 56), "w1": (96, 78), "e2": (110, 56), "w2": (104, 78)]),
                        stand(["e1": (72, 30), "w1": (94, 40), "e2": (128, 30), "w2": (106, 40)]))
    // Side view on parallel bars, knees bent: body lowers, elbows travel back.
    static let dip = (side(["h": (100, 22), "n": (100, 36), "hp": (100, 82), "k1": (96, 108), "a1": (112, 124), "e1": (100, 60), "w1": (100, 82)]),
                      side(["h": (104, 46), "n": (102, 60), "hp": (98, 104), "k1": (94, 130), "a1": (110, 140), "e1": (80, 74), "w1": (100, 82)]))
    static let lunge = (p(["h": (100, 18), "n": (100, 32), "hp": (100, 76), "k1": (102, 104), "a1": (104, 134), "k2": (98, 104), "a2": (96, 134),
                           "e1": (100, 54), "w1": (100, 76), "e2": (100, 54), "w2": (100, 76)]),
                        p(["h": (100, 42), "n": (100, 56), "hp": (100, 98), "k1": (126, 104), "a1": (124, 134), "k2": (86, 126), "a2": (64, 134),
                           "e1": (100, 78), "w1": (100, 98), "e2": (100, 78), "w2": (100, 98)]))
    // Seated, elbows up by the head; forearms extend overhead.
    static let overhead = (side(["h": (100, 40), "n": (100, 54), "hp": (100, 96), "k1": (126, 96), "a1": (128, 134), "e1": (104, 26), "w1": (90, 44)]),
                           side(["h": (100, 40), "n": (100, 54), "hp": (100, 96), "k1": (126, 96), "a1": (128, 134), "e1": (104, 26), "w1": (106, 2)]))
    // Lying on a bench, upper arms still; forearms lower toward the forehead.
    static let skull = (side(["h": (150, 80), "n": (136, 84), "hp": (86, 86), "k1": (60, 78), "a1": (56, 120), "e1": (132, 58), "w1": (132, 34)]),
                        side(["h": (150, 80), "n": (136, 84), "hp": (86, 86), "k1": (60, 78), "a1": (56, 120), "e1": (132, 58), "w1": (152, 66)]))
    static let facepull = (side(["h": (100, 18), "n": (100, 32), "hp": (100, 76), "k1": (100, 104), "a1": (100, 134), "e1": (122, 30), "w1": (146, 28)]),
                           side(["h": (100, 18), "n": (100, 32), "hp": (100, 76), "k1": (100, 104), "a1": (100, 134), "e1": (84, 26), "w1": (100, 16)]))
    static let seatrow = (side(["h": (86, 50), "n": (84, 64), "hp": (80, 108), "k1": (112, 98), "a1": (140, 110), "e1": (106, 72), "w1": (132, 80)]),
                          side(["h": (82, 50), "n": (80, 64), "hp": (80, 108), "k1": (112, 98), "a1": (140, 110), "e1": (60, 80), "w1": (88, 84)]))
    static let pushup = (side(["h": (152, 82), "n": (138, 88), "hp": (90, 110), "k1": (64, 122), "a1": (38, 134), "e1": (138, 111), "w1": (138, 134)]),
                         side(["h": (154, 110), "n": (140, 116), "hp": (90, 124), "k1": (64, 130), "a1": (38, 134), "e1": (120, 126), "w1": (138, 134)]))
    // Kneeling, ankles held: body leans forward from the knees.
    static let nordic = (side(["h": (80, 38), "n": (80, 52), "hp": (80, 96), "k1": (80, 134), "a1": (44, 134), "e1": (86, 72), "w1": (96, 62)]),
                         side(["h": (146, 66), "n": (136, 76), "hp": (106, 108), "k1": (80, 134), "a1": (44, 134), "e1": (146, 96), "w1": (160, 90)]))

    static func get(_ pattern: String) -> (a: Pose, b: Pose, bar: Bar) {
        switch pattern {
        case "fly": return (fly.0, fly.1, .hands)
        case "rearfly": return (fly.1, fly.0, .hands)
        case "legext": return (legext.0, legext.1, .ankle)
        case "seatcurl": return (legext.1, legext.0, .ankle)
        case "legcurl": return (legcurl.0, legcurl.1, .ankle)
        case "thrust": return (thrust.0, thrust.1, .dot)
        case "shrug": return (shrug.0, shrug.1, .hands)
        case "uprow": return (uprow.0, uprow.1, .line)
        case "dip": return (dip.0, dip.1, .hands)
        case "lunge": return (lunge.0, lunge.1, .hands)
        case "overhead": return (overhead.0, overhead.1, .dot)
        case "skull": return (skull.0, skull.1, .dot)
        case "facepull": return (facepull.0, facepull.1, .dot)
        case "seatrow": return (seatrow.0, seatrow.1, .dot)
        case "pushup": return (pushup.0, pushup.1, .hands)
        case "nordic": return (nordic.0, nordic.1, .hands)
        case "bench": return (bench.0, bench.1, .dot)
        case "squat": return (squat.0, squat.1, .dot)
        case "raise": return (raise.0, raise.1, .hands)
        case "pull": return (pull.0, pull.1, .line)
        case "press": return (pull.1, pull.0, .line)
        case "push": return (curl.1, curl.0, .line)
        case "hinge": return (hinge.0, hinge.1, .dot)
        case "row": return (row.0, row.1, .dot)
        default: return (curl.0, curl.1, .line)
        }
    }
}
