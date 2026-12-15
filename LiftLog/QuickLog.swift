import SwiftData
import SwiftUI

// Typing sets fast ("bench 185 8 8 6"), for catching up mid-workout and for importing typed notes.

/// Finds the library exercise someone means by a loose name. Used by quick logging and by imports from other apps.
enum ExerciseMatch {
    typealias Item = (name: String, muscle: String, equipment: String)

    private static let shorthand: [String: String] = [
        "db": "dumbbell", "dbs": "dumbbell", "dumbell": "dumbbell", "bb": "barbell", "kb": "kettlebell", "ohp": "overhead press",
        "rdl": "romanian deadlift", "sldl": "single leg romanian deadlift", "bss": "bulgarian split squat", "cgbp": "close grip bench",
        "dl": "deadlift", "pullup": "pull up", "chinup": "chin up", "pushup": "push up", "situp": "sit up",
        "skullcrusher": "skull crusher", "tbar": "t bar", "flye": "fly",
    ]
    /// Words that say which equipment is used, and the library equipment each one can mean.
    private static let equipmentWords: [String: Set<String>] = [
        "barbell": ["Barbell", "Squat rack"], "dumbbell": ["Dumbbells"], "cable": ["Cables", "Lat pulldown"],
        "smith": ["Smith machine"], "band": ["Bands"], "kettlebell": ["Kettlebells"], "bodyweight": ["", "Pull-up bar"],
        "machine": ["Leg press", "Hack squat", "Leg curl", "Leg extension", "Pec deck", "Lat pulldown", "Chest press", "Cables", ""],
    ]
    /// What people call lifts when they don't use the library's name.
    private static let aliases: [Set<String>: String] = {
        let list: [(String, String)] = [
            ("bench", "Barbell Bench Press"), ("flat bench", "Barbell Bench Press"), ("bench press", "Barbell Bench Press"),
            ("incline", "Incline Dumbbell Press"), ("incline dumbbell", "Incline Dumbbell Press"), ("incline bench", "Incline Barbell Bench"), ("incline bench press", "Incline Barbell Bench"),
            ("incline bench press barbell", "Incline Barbell Bench"), ("incline bench press dumbbell", "Incline Dumbbell Press"),
            ("squat", "Back Squat"), ("squat barbell", "Back Squat"), ("barbell back squat", "Back Squat"), ("deadlift", "Deadlift"),
            ("military press", "Overhead Press"), ("strict press", "Overhead Press"), ("press", "Overhead Press"),
            ("shoulder press", "Seated Dumbbell Press"), ("shoulder press dumbbell", "Seated Dumbbell Press"),
            ("seated shoulder press dumbbell", "Seated Dumbbell Press"),
            ("row", "Barbell Row"), ("bent over row", "Barbell Row"), ("bent over row barbell", "Barbell Row"), ("cable row", "Seated Cable Row"),
            ("seated row", "Seated Cable Row"), ("bent over row dumbbell", "Dumbbell Row"), ("single arm dumbbell row", "Dumbbell Row"),
            ("pulldown", "Lat Pulldown"), ("pushdown", "Cable Pushdown"), ("triceps pushdown", "Cable Pushdown"),
            ("triceps pushdown cable", "Cable Pushdown"), ("triceps rope pushdown", "Cable Pushdown"),
            ("skull crusher barbell", "Skull Crusher"), ("curl", "EZ Bar Curl"), ("lateral raise", "Dumbbell Lateral Raise"),
            ("lateral", "Dumbbell Lateral Raise"), ("side raise", "Dumbbell Lateral Raise"), ("leg curl", "Seated Leg Curl"),
            ("hamstring curl", "Seated Leg Curl"), ("leg ext", "Leg Extension"), ("calf raise", "Standing Calf Raise"), ("fly", "Cable Fly"),
            ("chest fly machine", "Pec Deck"), ("butterfly pec deck", "Pec Deck"), ("dip", "Dips"), ("chest dip", "Dips"),
            ("triceps dip", "Dips"), ("split squat", "Split Squat"), ("lunge", "Walking Lunge"), ("rear delt", "Rear Delt Fly"),
        ]
        return Dictionary(list.map { (tokens($0.0), $0.1) }, uniquingKeysWith: { a, _ in a })
    }()

    /// "Bench Press (Barbell)" → {bench, press, barbell}. Plurals, hyphens and gym shorthand are evened out.
    static func tokens(_ name: String) -> Set<String> {
        let words = name.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let full = words.flatMap { w -> [String] in
            let one = w.count > 2 && w.hasSuffix("s") && !w.hasSuffix("ss") ? String(w.dropLast()) : w
            return (shorthand[w] ?? shorthand[one] ?? one).split(separator: " ").map(String.init)
        }
        return Set(full)
    }

    /// Only a match you'd call the same exercise. Imports use this, so someone's history never lands on the wrong lift.
    static func strict(_ name: String, in library: [Item]) -> Item? {
        let q = tokens(name)
        guard !q.isEmpty else { return nil }
        if let same = library.first(where: { tokens($0.name) == q }) { return same }
        if let a = aliases[q], let hit = library.first(where: { $0.name == a }) { return hit }
        // "Deadlift (Barbell)" is the library's "Deadlift" when that one is done with a barbell.
        var said = q.filter { equipmentWords[$0] != nil }
        if said.contains("smith") { said.remove("machine") }
        guard !said.isEmpty else { return nil }
        func bare(_ t: Set<String>) -> Set<String> { t.filter { equipmentWords[$0] == nil } }
        let core = bare(q)
        guard !core.isEmpty else { return nil }
        return library.first { item in
            bare(tokens(item.name)) == core && said.allSatisfy { equipmentWords[$0]?.contains(item.equipment) ?? false }
        }
    }

    /// Best guess for something typed in a hurry. `prefer`: names you use often, which win when several fit.
    static func loose(_ name: String, in library: [Item], prefer: [String] = []) -> Item? {
        let q = tokens(name)
        guard !q.isEmpty else { return nil }
        if let same = library.first(where: { tokens($0.name) == q }) { return same }
        func fits(_ item: Item) -> Bool {
            let t = tokens(item.name)
            return q.allSatisfy { w in t.contains { $0.hasPrefix(w) } }
        }
        let hits = library.filter(fits)
        if let mine = prefer.first(where: { p in hits.contains { $0.name == p } }) { return hits.first { $0.name == mine } }
        if let s = strict(name, in: library) { return s }
        return hits.min { (tokens($0.name).count, $0.name) < (tokens($1.name).count, $1.name) }
    }
}

/// Reads sets the way people write them: "bench 185 8 8 6", "squat 225x5x3", "3x8 @ 185 bench", "pull-ups 10 8 6", "curl 20kg x 12".
enum QuickLog {
    struct Entry: Equatable { var weight: Double; var reps: Int }
    struct Line: Equatable { var name: String; var sets: [Entry] }

    private static let filler: Set<String> = ["x", "of", "for", "at", "then", "and", "with", "lb", "lbs", "pounds", "reps", "rep", "sets", "set", "bw", "bodyweight"]

    /// Every exercise in a block of text. A line with only a name applies to the number lines under it.
    static func lines(_ text: String, bodyweight: (String) -> Bool = { _ in false }) -> [Line] {
        var out: [Line] = []
        var current = ""
        for raw in text.components(separatedBy: CharacterSet(charactersIn: "\n;")) {
            let l = scan(raw, under: current, bodyweight: bodyweight)
            if !l.name.isEmpty { current = l.name }
            guard !l.sets.isEmpty, !current.isEmpty else { continue }
            if l.name.isEmpty, out.last?.name == current { out[out.count - 1].sets += l.sets }
            else { out.append(Line(name: current, sets: l.sets)) }
        }
        return out
    }

    private enum Token { case number(Double), cross([Double]) }

    static func scan(_ raw: String, under current: String = "", bodyweight: (String) -> Bool = { _ in false }) -> Line {
        var s = " " + raw.lowercased().replacingOccurrences(of: "×", with: "x").replacingOccurrences(of: "*", with: "x") + " "
        func sub(_ pattern: String, _ with: String) { s = s.replacingOccurrences(of: pattern, with: with, options: .regularExpression) }
        while let r = s.range(of: #"\d+(\.\d+)?\s*kgs?(?![a-wyz])"#, options: .regularExpression) {
            let kg = Double(s[r].prefix(while: { $0.isNumber || $0 == "." })) ?? 0
            s.replaceSubrange(r, with: " \(fmtWeight(Units.pounds(kg))) ")
        }
        sub(#"(?<=\d)\s*(lbs?|pounds?|#)"#, " ")
        sub(#"(\d+)\s*sets?\s*(?:of|x)?\s*(\d+)"#, "$1x$2")
        sub(#"(?<=\d)\s*reps?\b"#, " ")
        sub(#"(?<=\d)\s*by\s*(?=\d)"#, "x")
        sub(#"(?<=\d)\s*x\s*(?=\d)"#, "x")
        sub(#"(x\d+)\s*@\s*(?:10|[5-9](?:\.5)?)(?![\d.])"#, "$1 ")                          // "185x5 @8" is effort, not a set
        sub(#"(?<![x\d.])(\d+)\s*(?:@|\bat\b)\s*(\d+(?:\.\d+)?)(?![\dx.])"#, "$2x$1")            // "8 @ 185"
        sub(#"(?<=\d)-(?=\d)"#, " ")

        var words: [String] = [], tokens: [Token] = []
        for t in s.components(separatedBy: CharacterSet(charactersIn: " \t,:()[]@+&/|")) where !t.isEmpty {
            if let n = Double(t), n.isFinite, n >= 0 { tokens.append(.number(n)); continue }
            let parts = t.split(separator: "x", omittingEmptySubsequences: false).map { Double($0) }
            if parts.count > 1, !parts.contains(where: { $0 == nil }) { tokens.append(.cross(parts.compactMap { $0 })); continue }
            let w = t.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            if !w.isEmpty, !w.contains(where: \.isNumber), !filler.contains(w) { words.append(w) }
        }
        let name = words.joined(separator: " ")
        let bw = bodyweight(name.isEmpty ? current : name)

        var sets: [Entry] = []
        func add(_ weight: Double, _ reps: Double, times: Double = 1) {
            guard (0...2000).contains(weight), (1...200).contains(reps), reps.rounded() == reps, (1...20).contains(times) else { return }
            for _ in 0..<Int(times) { sets.append(Entry(weight: weight, reps: Int(reps))) }
        }
        var weight: Double? = bw ? 0 : nil
        var i = 0
        while i < tokens.count {
            defer { i += 1 }
            switch tokens[i] {
            case .number(let n):
                if let w = weight, bw || n < 30 { add(w, n) } else { weight = n }   // 30 and up can only be the next weight
            case .cross(let v) where v.count >= 3:
                if v[0] <= 10 && v[2] > v[1] { add(v[2], v[1], times: v[0]); weight = v[2] }   // 3x8x185
                else { add(v[0], v[1], times: v[2]); weight = v[0] }                           // 185x8x3
            case .cross(let v):
                let a = v[0], b = v[1]
                if b > 30 && a <= 30 { add(b, a); weight = b; continue }                       // 8x185
                if a <= 10 {
                    // "3x8" is sets × reps when the weight is written next to it, or there isn't one.
                    if i + 1 < tokens.count, case .number(let w) = tokens[i + 1], w > b { add(w, b, times: a); weight = w; i += 1; continue }
                    if let w = weight, bw || w > a { add(w, b, times: a); continue }
                    if tokens.count == 1, a <= 6 { add(0, b, times: a); continue }
                }
                add(a, b); weight = a
            }
        }
        return Line(name: name, sets: sets)
    }

    /// "185 × 8, 8, 6 · 205 × 5"
    static func text(_ sets: [Entry], bodyweight: Bool) -> String {
        var groups: [(Double, [Int])] = []
        for s in sets {
            if groups.last?.0 == s.weight { groups[groups.count - 1].1.append(s.reps) } else { groups.append((s.weight, [s.reps])) }
        }
        return groups.map { g in
            let reps = g.1.map(String.init).joined(separator: ", ")
            return "\(Bodyweight.label(g.0, bodyweight: bodyweight)) × \(reps)"
        }.joined(separator: " · ")
    }
}

enum Units {
    /// Kilos as pounds, to the nearest half pound.
    static func pounds(_ kg: Double) -> Double { (kg * 2.20462 * 2).rounded() / 2 }
}

extension Store {
    /// Logs sets you already did today, spread between when you started (or your last logged set) and now.
    @discardableResult
    static func catchUp(_ items: [(ex: Exercise, sets: [QuickLog.Entry])], minutesAgo: Int, gym: Gym?, goal: Goal, now: Date = .now, _ ctx: ModelContext) -> Workout {
        let open = all(Workout.self, ctx).filter { $0.end == nil }.max { $0.start < $1.start }
        let w = open ?? startWorkout(plan: nil, gym: gym, goal: goal, ctx)
        let last = w.allSets.compactMap(\.doneAt).max()
        let from = last ?? now.addingTimeInterval(Double(-60 * minutesAgo))
        if last == nil { w.start = from }
        let total = items.reduce(0) { $0 + $1.sets.count }
        let gap = max(0, now.timeIntervalSince(from)) / Double(max(1, last == nil ? total - 1 : total))
        var n = last == nil ? 0 : 1
        for item in items where !item.sets.isEmpty {
            if !w.entries.contains(where: { $0.exerciseName == item.ex.name }) {
                add(item.ex, sets: item.sets.count, to: w, gym: gym, goal: goal, ctx)
            }
            guard let e = w.entries.first(where: { $0.exerciseName == item.ex.name }) else { continue }
            for q in item.sets {
                if e.currentSet == nil { addSet(after: nil, in: e, ctx) }
                guard let s = e.currentSet else { continue }
                s.weight = q.weight
                s.reps = q.reps
                s.done = true
                s.doneAt = from.addingTimeInterval(gap * Double(n))
                n += 1
            }
        }
        try? ctx.save()
        return w
    }
}

/// "Log fast": type what you've done so far and every set goes in at once. Starts a workout if there isn't one.
struct QuickLogSheet: View {
    var onDone: () -> Void = {}
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @Query(sort: \Workout.start, order: .reverse) private var workouts: [Workout]
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.gym) private var gymName = ""
    @State private var text = ""
    @State private var minutes = 30
    /// Typed name → the exercise you picked for it.
    @State private var picked: [String: String] = [:]
    @State private var picking: MuscleID?
    @FocusState private var typing: Bool

    private static let common = ["Barbell Bench Press", "Back Squat", "Deadlift", "Overhead Press", "Lat Pulldown", "Barbell Row",
                                 "Incline Dumbbell Press", "Leg Press", "Dumbbell Lateral Raise", "EZ Bar Curl", "Cable Pushdown", "Pull-up"]

    private struct Row: Identifiable {
        let id: Int
        let typed: String
        let exercise: Exercise?
        let sets: [QuickLog.Entry]
    }

    /// Exercises you're likely to mean: in today's workout, then recent, then liked.
    private var likely: [String] {
        var out: [String] = []
        let recent = workouts.prefix(8).flatMap { $0.sortedEntries.map(\.exerciseName) }
        for n in recent + exercises.filter(\.liked).map(\.name) where !out.contains(n) { out.append(n) }
        return out
    }

    private func matched() -> [Row] {
        let library: [ExerciseMatch.Item] = exercises.map { ($0.name, $0.muscle, $0.equipment) }
        let byName = Dictionary(exercises.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let prefer = likely
        func find(_ typed: String) -> Exercise? {
            let name = picked[typed] ?? ExerciseMatch.loose(typed, in: library, prefer: prefer)?.name
            return name.flatMap { byName[$0] }
        }
        let lines = QuickLog.lines(text) { typed in
            find(typed).map { Bodyweight.check($0.name, equipment: $0.equipment) } ?? false
        }
        return lines.enumerated().map { Row(id: $0.offset, typed: $0.element.name, exercise: find($0.element.name), sets: $0.element.sets) }
    }

    var body: some View {
        let rows = matched()
        let ready = rows.filter { $0.exercise != nil }
        let count = ready.reduce(0) { $0 + $1.sets.count }
        let often = likely
        let chips = Array((often + Self.common.filter { !often.contains($0) }).prefix(12))
        let started = workouts.first { $0.end == nil }?.allSets.contains(where: \.done) ?? false
        NavigationStack {
            Form {
                Section {
                    TextField("bench 185 8 8 6\nsquat 225x5x3\npull-ups 10 8 6", text: $text, axis: .vertical)
                        .lineLimit(3...10).font(.title3).autocorrectionDisabled().textInputAutocapitalization(.never).focused($typing)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(chips, id: \.self) { n in
                                Button { insert(n) } label: {
                                    Text(n).font(.subheadline.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(Color.chip, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } header: { Text("One exercise per line") } footer: {
                    Text("Name, weight, then the reps of each set. Short names work, and so does the keyboard's mic.")
                }
                if !rows.isEmpty {
                    Section("Will be logged") {
                        ForEach(rows) { r in
                            Button { picking = MuscleID(id: r.typed) } label: { rowLabel(r) }
                        }
                    }
                }
                if !started {
                    Section {
                        Picker("Started", selection: $minutes) {
                            ForEach([15, 30, 45, 60, 90], id: \.self) { Text("\($0)m").tag($0) }
                        }
                        .pickerStyle(.segmented)
                    } header: { Text("Started about … ago") }
                }
            }
            .navigationTitle("Log fast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(count > 0 ? "Log \(count) set\(count == 1 ? "" : "s")" : "Log") { save(ready) }.bold().disabled(count == 0)
                }
            }
            .sheet(item: $picking) { p in ExercisePicker { ex in picked[p.id] = ex.name } }
            .onAppear { typing = true }
        }
    }

    private func rowLabel(_ r: Row) -> some View {
        let bw = r.exercise.map { Bodyweight.check($0.name, equipment: $0.equipment) } ?? false
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(r.exercise?.name ?? "“\(r.typed)”: tap to pick the exercise")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(r.exercise == nil ? Color.orange : Color.primary)
                Text(QuickLog.text(r.sets, bodyweight: bw)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            Text("Change").font(.caption).foregroundStyle(Color.accent)
        }
    }

    private func insert(_ name: String) {
        if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
        text += name + " "
        typing = true
    }

    private func save(_ rows: [Row]) {
        let items = rows.compactMap { r in r.exercise.map { (ex: $0, sets: r.sets) } }
        Store.catchUp(items, minutesAgo: minutes, gym: gyms.current(gymName), goal: Goal(rawValue: goalRaw) ?? .hypertrophy, ctx)
        dismiss()
        onDone()
    }
}
