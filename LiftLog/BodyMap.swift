import SwiftData
import SwiftUI

// Front/back muscle map. Drawing: react-native-body-highlighter (MIT, © 2022 ELABBASSI Hicham), converted by
// tools/bodymap/convert.py into BodyMap.json (absolute M/L/Q/C/Z paths in a 724×1448 box per side).

enum BodySide: String, CaseIterable { case front, back }

enum MuscleMap {
    /// Lifta muscle → drawing regions.
    static let slugs: [String: [String]] = [
        "Chest": ["chest"], "Back": ["upper-back"], "Lower back": ["lower-back"], "Shoulders": ["deltoids"],
        "Quads": ["quadriceps"], "Hamstrings": ["hamstring"], "Triceps": ["triceps"], "Biceps": ["biceps"],
        "Core": ["abs", "obliques"], "Forearms": ["forearm"], "Grip": ["forearm"], "Calves": ["calves", "tibialis"],
        "Glutes": ["gluteal"], "Traps": ["trapezius"], "Adductors": ["adductors"], "Neck": ["neck"],
    ]
    /// Drawing region → Lifta muscle (for taps).
    static func muscle(for slug: String) -> String? {
        if slug == "forearm" { return "Forearms" }
        return slugs.first { $0.value.contains(slug) }?.key
    }

    /// Helpers each movement pattern also trains (beyond the exercise's main muscle).
    static let helpers: [String: [String]] = [
        "bench": ["Triceps", "Shoulders"], "fly": ["Shoulders"], "pushup": ["Triceps", "Shoulders", "Core"],
        "dip": ["Triceps", "Shoulders"], "press": ["Triceps", "Traps"], "raise": ["Traps"], "rearfly": ["Back"],
        "pull": ["Biceps", "Forearms"], "row": ["Biceps", "Traps"], "seatrow": ["Biceps", "Traps"], "curl": ["Forearms"],
        "squat": ["Glutes", "Core"], "lunge": ["Glutes", "Adductors"], "hinge": ["Glutes", "Lower back", "Forearms"],
        "thrust": ["Glutes", "Hamstrings"],
    ]

    static func helpers(muscle: String, pattern: String) -> [String] { (helpers[pattern] ?? []).filter { $0 != muscle } }

    /// The side that shows a set of muscles best: back when most of them live there.
    static func side(for muscles: [String]) -> BodySide {
        let s = muscles.flatMap { slugs[$0] ?? [] }
        let back = s.filter { BodyShapes.backOnly.contains($0) }.count
        let front = s.filter { BodyShapes.frontOnly.contains($0) }.count
        return back > front ? .back : .front
    }

    /// Hard sets per muscle since `since`: the main muscle counts 1, helpers ½.
    static func sets(_ workouts: [Workout], since: Date, library: [String: Exercise]) -> [String: Double] {
        var out: [String: Double] = [:]
        for w in workouts where w.start >= since {
            for e in w.entries {
                let n = Double(e.sets.filter(\.isHard).count)
                guard n > 0 else { continue }
                out[e.muscle, default: 0] += n
                for h in helpers(muscle: e.muscle, pattern: library[e.exerciseName]?.pattern ?? "") { out[h, default: 0] += n / 2 }
            }
        }
        return out
    }

    /// When each muscle last did hard work (main muscle only).
    static func lastTrained(_ workouts: [Workout]) -> [String: Date] {
        var out: [String: Date] = [:]
        for w in workouts {
            for e in w.entries {
                guard let d = e.sets.filter(\.isHard).compactMap(\.doneAt).max() else { continue }
                out[e.muscle] = max(out[e.muscle] ?? .distantPast, d)
            }
        }
        return out
    }

    /// Lifta muscles → 0–1 heat per drawing region (the strongest muscle wins a shared region).
    static func heat(_ muscles: [String: Double]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (m, v) in muscles { for s in slugs[m] ?? [] { out[s] = max(out[s] ?? 0, min(1, max(0, v))) } }
        return out
    }
}

/// The parsed drawing, loaded once.
enum BodyShapes {
    static let size = CGSize(width: 724, height: 1448)
    static let skin: Set<String> = ["head", "hair", "hands", "feet", "ankles", "knees"]

    static let paths: [BodySide: [String: Path]] = {
        guard let url = Bundle.main.url(forResource: "BodyMap", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: [String: [String]]].self, from: data) else {
            print("BodyShapes: BodyMap.json missing or unreadable")
            return [:]
        }
        var out: [BodySide: [String: Path]] = [:]
        for (k, parts) in raw {
            guard let side = BodySide(rawValue: k) else { continue }
            let dx: CGFloat = side == .back ? -724 : 0
            out[side] = parts.mapValues { ds in
                var p = Path()
                for d in ds { p.addPath(parse(d), transform: CGAffineTransform(translationX: dx, y: 0)) }
                return p
            }
        }
        return out
    }()

    static var frontOnly: Set<String> { Set(paths[.front]?.keys.map { $0 } ?? []).subtracting(paths[.back]?.keys.map { $0 } ?? []) }
    static var backOnly: Set<String> { Set(paths[.back]?.keys.map { $0 } ?? []).subtracting(paths[.front]?.keys.map { $0 } ?? []) }

    /// Parses the converter's output: absolute M, L, Q, C and Z only.
    static func parse(_ d: String) -> Path {
        var p = Path()
        let t = d.split(separator: " ")
        var i = 0
        func n() -> CGFloat { defer { i += 1 }; return i < t.count ? CGFloat(Double(t[i]) ?? 0) : 0 }
        func pt() -> CGPoint { let x = n(); return CGPoint(x: x, y: n()) }
        while i < t.count {
            let c = t[i]; i += 1
            switch c {
            case "M": p.move(to: pt())
            case "L": p.addLine(to: pt())
            case "Q": let c1 = pt(); p.addQuadCurve(to: pt(), control: c1)
            case "C": let c1 = pt(), c2 = pt(); p.addCurve(to: pt(), control1: c1, control2: c2)
            case "Z": p.closeSubpath()
            default: print("BodyShapes: unexpected token \(c)"); return p
            }
        }
        return p
    }
}

/// One side of the body. `heat` is per drawing region, 0–1; untouched regions are drawn idle.
struct BodyFigure: View {
    let side: BodySide
    var heat: [String: Double] = [:]
    var hot: Color = .accent
    var idle: Color = Color(.tertiarySystemFill)
    var skin: Color = Color(.quaternarySystemFill)
    /// Tap a region: called with the Lifta muscle it belongs to.
    var onTap: ((String) -> Void)? = nil

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width / BodyShapes.size.width, g.size.height / BodyShapes.size.height)
            let ox = (g.size.width - BodyShapes.size.width * s) / 2, oy = (g.size.height - BodyShapes.size.height * s) / 2
            let tf = CGAffineTransform(translationX: ox, y: oy).scaledBy(x: s, y: s)
            let parts = BodyShapes.paths[side] ?? [:]
            Canvas { c, _ in
                for (slug, path) in parts {
                    let p = path.applying(tf)
                    if let h = heat[slug], h > 0 {
                        c.fill(p, with: .color(idle))
                        c.fill(p, with: .color(hot.opacity(0.3 + 0.7 * h)))
                    } else {
                        c.fill(p, with: .color(BodyShapes.skin.contains(slug) ? skin : idle))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { loc in
                guard let onTap else { return }
                let q = loc.applying(tf.inverted())
                if let slug = parts.first(where: { !BodyShapes.skin.contains($0.key) && $0.value.contains(q) })?.key,
                   let m = MuscleMap.muscle(for: slug) { onTap(m) }
            }
            .allowsHitTesting(onTap != nil)   // inside a button, let taps through
        }
        .aspectRatio(BodyShapes.size, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("\(side.rawValue.capitalized) of body" + (heat.isEmpty ? "" : ", highlighted: " + heat.keys.sorted().joined(separator: ", ")))
    }
}

/// Small body in a circle showing which muscles an exercise works (main bright, helpers faint).
struct MiniBody: View {
    let muscle: String
    var pattern: String = ""
    var size: CGFloat = 40

    var body: some View {
        let helpers = MuscleMap.helpers(muscle: muscle, pattern: pattern)
        var h = MuscleMap.heat(Dictionary(uniqueKeysWithValues: helpers.map { ($0, 0.25) }))
        for (k, v) in MuscleMap.heat([muscle: 1]) { h[k] = v }
        return BodyFigure(side: MuscleMap.side(for: [muscle]), heat: h, idle: Color(.systemGray4), skin: Color(.systemGray5))
            .padding(size * 0.06)
            .frame(width: size, height: size)
            .background(Color(.systemBackground), in: Circle())
            .clipShape(Circle())
            .accessibilityLabel("Works \(([muscle] + helpers).joined(separator: ", "))")
    }
}

/// Front + back, with a mode switch: what you trained this week, what's recovered, or where you're sore.
struct BodyMapCard: View {
    enum Mode: String, CaseIterable { case week = "This week", recovery = "Recovery", sore = "Soreness" }
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<Workout> { $0.end != nil }, sort: \Workout.start, order: .reverse) private var finished: [Workout]
    @Query(sort: \Soreness.date, order: .reverse) private var soreness: [Soreness]
    @State private var mode = Mode.week
    @State private var picked: MuscleID?

    var body: some View {
        let cal = Calendar.current
        let weekStart = cal.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let last = MuscleMap.lastTrained(Array(finished.prefix(30)))
        let fresh = muscleOrder.filter { (last[$0].map { Date.now.timeIntervalSince($0) } ?? .infinity) > 48 * 3600 }
        let heat: [String: Double] = {
            switch mode {
            case .week:
                return MuscleMap.heat(MuscleMap.sets(Array(finished.prefix(14)), since: weekStart, library: Store.library(ctx)).mapValues { $0 / 12 })
            case .recovery:
                // Bright = still recovering; fades over 72 h.
                return MuscleMap.heat(last.mapValues { max(0, 1 - Date.now.timeIntervalSince($0) / (72 * 3600)) })
            case .sore:
                let recent = soreness.filter { Date.now.timeIntervalSince($0.date) < 4 * 86_400 }
                var m: [String: Double] = [:]
                for s in recent where m[s.muscle] == nil { m[s.muscle] = Double(s.level) / 3 }
                return MuscleMap.heat(m)
            }
        }()
        VStack(spacing: 12) {
            HStack {
                stat("\(finished.first.map { max(0, cal.dateComponents([.day], from: cal.startOfDay(for: $0.start), to: cal.startOfDay(for: .now)).day ?? 0) } ?? 0)",
                     "days since\nlast workout")
                Spacer()
                stat("\(fresh.count)", "fresh muscle\ngroups")
            }
            HStack(spacing: 12) {
                ForEach(BodySide.allCases, id: \.self) { side in
                    BodyFigure(side: side, heat: heat, hot: mode == .sore ? .yellow : .accent) { picked = MuscleID(id: $0) }
                        .frame(maxHeight: 300)
                }
            }
            Picker("Show", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            Text(caption(fresh: fresh)).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        .card()
        .sheet(item: $picked) { m in MuscleDetailSheet(muscle: m.id) }
    }

    private func caption(fresh: [String]) -> String {
        switch mode {
        case .week: return "Brighter = more sets this week (12+ hard sets is full). Tap a muscle for its exercises."
        case .recovery: return fresh.isEmpty ? "Everything was trained in the last 2 days." : "Fresh: " + fresh.joined(separator: ", ")
        case .sore: return "From your soreness check-ins over the last 4 days."
        }
    }

    private func stat(_ v: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(v).font(.system(size: 30, weight: .light).monospacedDigit())
            Text(label.uppercased()).font(.system(size: 9, weight: .bold)).tracking(0.6).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
    }
}

/// Tap a muscle: this week's sets and exercises that train it.
struct MuscleDetailSheet: View {
    let muscle: String
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Workout> { $0.end != nil }, sort: \Workout.start, order: .reverse) private var finished: [Workout]
    @Query(sort: \Exercise.name) private var exercises: [Exercise]

    var body: some View {
        let weekStart = Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let sets = MuscleMap.sets(Array(finished.prefix(14)), since: weekStart, library: Store.library(ctx))[muscle] ?? 0
        NavigationStack {
            List {
                Section {
                    HStack {
                        BodyFigure(side: MuscleMap.side(for: [muscle]), heat: MuscleMap.heat([muscle: 1])).frame(height: 160)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(fmtWeight(sets)).font(.largeTitle.bold())
                            Text("hard sets this week").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Exercises") {
                    ForEach(exercises.filter { $0.muscle == muscle || MuscleMap.helpers(muscle: $0.muscle, pattern: $0.pattern).contains(muscle) }) { ex in
                        NavigationLink { HowToView(exercise: ex) } label: {
                            HStack {
                                MiniBody(muscle: ex.muscle, pattern: ex.pattern, size: 34)
                                Text(ex.name)
                                Spacer()
                                if ex.muscle != muscle { Text("helper").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
            }
            .navigationTitle(muscle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// The day after a workout: tap where you're sore. Feeds the Soreness view of the body map.
struct SorenessCard: View {
    let workout: Workout
    @Environment(\.modelContext) private var ctx
    @State private var picked: Set<String> = []
    @State private var level = 2

    var body: some View {
        let trained = Array(Set(workout.entries.filter { $0.sets.contains(where: \.isHard) }.map(\.muscle))).sorted()
        VStack(alignment: .leading, spacing: 10) {
            Text("Sore from \(workout.name)?").font(.headline)
            Text("Tap where it's sore, pick how much, then Save.").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(BodySide.allCases, id: \.self) { side in
                    BodyFigure(side: side, heat: MuscleMap.heat(Dictionary(uniqueKeysWithValues: picked.map { ($0, 1.0) })), hot: .yellow) { m in
                        if picked.contains(m) { picked.remove(m) } else { picked.insert(m) }
                    }
                    .frame(height: 190)
                }
            }
            FlowLayout(spacing: 6).callAsFunction {
                ForEach(trained, id: \.self) { m in
                    Button { if picked.contains(m) { picked.remove(m) } else { picked.insert(m) } } label: {
                        Text(m).font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 5)
                            .background(picked.contains(m) ? Color.yellow.opacity(0.35) : Color.chip, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            Picker("How sore", selection: $level) {
                Text("Mild").tag(1); Text("Sore").tag(2); Text("Very").tag(3)
            }
            .pickerStyle(.segmented)
            HStack {
                Button("Not sore") { save([]) }.buttonStyle(SecondaryButtonStyle(height: 40))
                Spacer()
                Button("Save") { save(picked) }.buttonStyle(PrimaryButtonStyle(height: 40)).disabled(picked.isEmpty)
            }
        }
        .card()
    }

    private func save(_ muscles: Set<String>) {
        // A "none" row marks the workout as answered so the card goes away.
        if muscles.isEmpty { ctx.insert(Soreness(muscle: "", level: 0, workoutStart: workout.start)) }
        for m in muscles { ctx.insert(Soreness(muscle: m, level: level, workoutStart: workout.start)) }
        try? ctx.save()
    }

    /// The workout to ask about: finished 12–48 h ago and not answered yet.
    static func due(_ finished: [Workout], answered: [Soreness]) -> Workout? {
        guard let w = finished.first, let end = w.end else { return nil }
        let h = Date.now.timeIntervalSince(end) / 3600
        guard h >= 12, h <= 48, w.allSets.contains(where: \.isHard) else { return nil }
        return answered.contains { $0.workoutStart == w.start } ? nil : w
    }
}
