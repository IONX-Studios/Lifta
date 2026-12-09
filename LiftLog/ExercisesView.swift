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
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(["All", "Liked"] + muscleOrder, id: \.self) { m in
                            Button { muscle = m } label: {
                                Text(m).font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                                    .foregroundStyle(m == muscle ? Color.white : Color.primary)
                                    .background(m == muscle ? Color.red : Color(.tertiarySystemFill), in: Capsule())
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                Toggle("Only what \(gym?.name ?? "this gym") has", isOn: $onlyHere)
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
                        Section(m) {
                            ForEach(xs) { ex in
                                NavigationLink { HowToView(exercise: ex) } label: {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            HStack(spacing: 4) {
                                                if ex.liked { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.red) }
                                                Text(ex.name)
                                                if ex.isCustom { Text("Custom").font(.caption2.bold()).padding(.horizontal, 5).background(.quaternary, in: Capsule()) }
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
                                    Button { ex.liked.toggle() } label: { Label(ex.liked ? "Unlike" : "Like", systemImage: ex.liked ? "heart.slash" : "heart") }.tint(.red)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search \(all.count) exercises")
            .navigationTitle("Exercises")
            .toolbar { Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("New exercise") }
            .sheet(isPresented: $adding) { NewExerciseSheet() }
        }
    }

    private func matches(_ e: Exercise) -> Bool { query.isEmpty || e.name.localizedCaseInsensitiveContains(query) }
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
                    let xs = all.filter { $0.muscle == m && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
                        && (!onlyHere || gym?.has($0.equipment) != false) }.sorted { $0.liked && !$1.liked }
                    if !xs.isEmpty {
                        Section(m) {
                            ForEach(xs) { ex in
                                Button { onPick(ex); dismiss() } label: {
                                    VStack(alignment: .leading) {
                                        HStack(spacing: 4) {
                                            if ex.liked { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.red) }
                                            Text(ex.name).foregroundStyle(.primary)
                                        }
                                        Text(ex.equipment).font(.caption).foregroundStyle(.secondary)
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
                Picker("Equipment", selection: $equipment) { ForEach([""] + Equipment.all, id: \.self) { Text($0.isEmpty ? "Bodyweight" : $0) } }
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
    var onSwap: (() -> Void)? = nil
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Gym.name) private var gyms: [Gym]

    var body: some View {
        let text = HowTo.text[exercise.pattern] ?? HowTo.text["curl"]!
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    MuscleTag(muscle: exercise.muscle)
                    Figure(pattern: exercise.pattern).frame(height: 200)
                }
                if let onSwap {
                    Button(action: onSwap) { Label("Swap for a different exercise", systemImage: "arrow.left.arrow.right") }
                }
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
                    Label { Text(t) } icon: { Text("\(i + 1)").bold().foregroundStyle(.red) }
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
                    .tint(.red).accessibilityLabel(exercise.liked ? "Unlike" : "Like")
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
                    .tint(.red)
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
                                Image(systemName: ex.liked ? "heart.fill" : "heart").foregroundStyle(.red).frame(width: 44, height: 44)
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
                if pattern == "bench" {
                    gc.fill(Path(roundedRect: CGRect(x: dx + 40 * s, y: 96 * s, width: 120 * s, height: 6 * s), cornerRadius: 3 * s), with: .color(.gray))
                }
                line(CGPoint(x: dx + 20 * s, y: 142 * s), CGPoint(x: dx + 180 * s, y: 142 * s), 2, .gray.opacity(0.5))
                for (a, b) in Poses.limbs { line(pt(a), pt(b), 6, .white) }
                dot(pt("h"), 9, .white)
                switch poses.bar {
                case .dot: dot(pt("w1"), 7, .red)
                case .line: line(pt("w1"), pt("w2"), 5, .red)
                case .hands: dot(pt("w1"), 6, .red); dot(pt("w2"), 6, .red)
                }
            }
        }
        .accessibilityLabel("Animated demo of the movement")
    }
}

enum Poses {
    enum Bar { case dot, line, hands }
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

    static func get(_ pattern: String) -> (a: Pose, b: Pose, bar: Bar) {
        switch pattern {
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
