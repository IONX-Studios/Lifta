import SwiftData
import SwiftUI
import UserNotifications

// When each muscle is ready again, how big the pump probably was, and whether to do more or less next time.

/// Pure rules. Covered by LogicTests.
enum Recovery {
    struct Check: Equatable { var date: Date; var level: Int }

    /// Hours a muscle needs: a guess from its hard sets, replaced by your own median as you mark it recovered.
    static func expectedHours(sets: Int, history: [Double]) -> Double {
        let guess = min(72, 24 + 6 * Double(max(0, sets)))
        guard !history.isEmpty else { return guess }
        let trust = min(1, Double(history.count) / 4)
        return min(120, max(16, guess * (1 - trust) + history.sorted()[history.count / 2] * trust))
    }

    /// How long the muscle took after a session, or nil when that isn't known. Marking "not sore" days later
    /// without ever saying it was sore only shows when you opened the app, so it doesn't count.
    static func hours(after session: Date, until next: Date?, checks: [Check]) -> Double? {
        let mine = checks.filter { $0.date > session && $0.date < (next ?? .distantFuture) }.sorted { $0.date < $1.date }
        guard let i = mine.firstIndex(where: { $0.level == 0 }) else { return nil }
        let h = mine[i].date.timeIntervalSince(session) / 3600
        return h <= 168 && (h <= 48 || mine[..<i].contains { $0.level > 0 }) ? h : nil
    }

    /// When it should be ready. Saying it's sore pushes that back; marking it recovered ends it.
    static func readyAt(session: Date, expected: Double, latest: Check?) -> Date {
        let usual = session.addingTimeInterval(expected * 3600)
        guard let c = latest, c.date > session else { return usual }
        return c.level == 0 ? c.date : max(usual, c.date.addingTimeInterval(Double(c.level) * 12 * 3600))
    }

    /// Sets to add next time, with the reason. nil when recovery isn't known yet or the volume is right.
    static func advice(hours: Double?, soreFor: Double?, pump: Int) -> (delta: Int, why: String)? {
        if let s = soreFor, s > 72 { return (-1, "still sore after \(Int(s / 24)) days") }
        guard let h = hours else { return nil }
        if h > 72 { return (-1, "took \(Int((h / 24).rounded())) days to recover") }
        let feel = pump <= 2 ? "light pump" : "okay pump"
        if h <= 36 && pump <= 3 || h <= 48 && pump <= 2 { return (1, "recovered within \(Int(h.rounded(.up))) h, \(feel)") }
        return nil
    }
}

/// Guesses the pump (1–5) from the sets: more hard sets, higher reps and short rests pump more.
enum Pump {
    struct Work { var reps: Int; var rir: Int; var rest: Int? }

    // ponytail: hand-tuned weights, not a study; your own ratings correct them in `estimate`.
    static func raw(_ sets: [Work]) -> Double {
        let sum = sets.reduce(0.0) { total, s in
            let effort: Double = [1.0, 0.95, 0.8, 0.6][safe: max(0, s.rir)] ?? 0.35
            let reps: Double = s.reps >= 8 ? 1.0 : s.reps >= 5 ? 0.7 : 0.4
            let seconds = s.rest ?? 120
            let rest: Double = seconds <= 90 ? 1.0 : seconds <= 150 ? 0.85 : 0.7
            return total + effort * reps * rest
        }
        return 1 + min(4, sum * 0.6)
    }

    /// `rated`: past sessions you scored yourself. The guess shifts toward how you rate, fully after three.
    static func estimate(_ sets: [Work], rated: [(score: Int, raw: Double)] = []) -> Int {
        let trust = min(1, Double(rated.count) / 3)
        let off = rated.isEmpty ? 0 : rated.reduce(0.0) { $0 + Double($1.score) - $1.raw } / Double(rated.count) * trust
        return min(5, max(1, Int((raw(sets) + off).rounded())))
    }
}

/// One muscle's latest session and where its recovery stands.
struct MuscleState: Identifiable {
    let muscle: String
    let workout: Workout
    let trained: Date
    let readyAt: Date
    /// Latest soreness you gave since that session.
    let level: Int?
    let pump: Int
    let pumpRated: Bool
    let advice: (delta: Int, why: String)?
    var id: String { muscle }
    var isReady: Bool { readyAt <= .now }
    var isSore: Bool { !isReady && (level ?? 0) > 0 }
    /// Share of the recovery still to go, 1 → 0.
    var left: Double {
        let total = readyAt.timeIntervalSince(trained)
        return total > 0 ? min(1, max(0, readyAt.timeIntervalSinceNow / total)) : 0
    }
}

@MainActor enum RecoveryData {
    private static func work(_ w: Workout, _ muscle: String) -> [Pump.Work] {
        w.entries.filter { $0.muscle == muscle }.flatMap(\.sets).filter(\.isHard).map { Pump.Work(reps: $0.reps, rir: $0.rir, rest: $0.restTaken) }
    }

    /// The likely pump for a muscle in one workout, tuned by how you rated that muscle before.
    static func pump(_ w: Workout, _ muscle: String, history: [Workout]) -> Int {
        let rated = history.filter { $0 !== w }.compactMap { p -> (score: Int, raw: Double)? in
            guard let score = p.pump[muscle], score > 0 else { return nil }
            return (score, Pump.raw(work(p, muscle)))
        }
        return Pump.estimate(work(w, muscle), rated: Array(rated.prefix(10)))
    }

    /// Every muscle trained in your last 40 workouts. `finished` is newest first.
    static func states(_ finished: [Workout], soreness: [Soreness]) -> [MuscleState] {
        let recent = Array(finished.filter { $0.end != nil }.sorted { $0.start > $1.start }.prefix(40))
        var sessions: [String: [(workout: Workout, at: Date, sets: Int)]] = [:]
        for w in recent {
            var sets: [String: Int] = [:], at: [String: Date] = [:]
            for e in w.entries {
                for s in e.sets where s.isHard {
                    sets[e.muscle, default: 0] += 1
                    at[e.muscle] = max(at[e.muscle] ?? w.start, s.doneAt ?? w.start)
                }
            }
            for (m, n) in sets { sessions[m, default: []].append((workout: w, at: at[m] ?? w.start, sets: n)) }
        }
        return sessions.compactMap { muscle, list -> MuscleState? in
            guard let now = list.first else { return nil }
            let starts = Set(list.map { $0.workout.start })
            let checks = soreness.filter { s in
                if s.muscle == muscle { return true }
                guard s.muscle.isEmpty, let start = s.workoutStart else { return false }
                return starts.contains(start)
            }
                .map { Recovery.Check(date: $0.date, level: $0.level) }
            var past: [Double] = []
            for i in list.indices.dropFirst() {
                if let h = Recovery.hours(after: list[i].at, until: list[i - 1].at, checks: checks) { past.append(h) }
            }
            let latest = checks.filter { $0.date > now.at }.max { $0.date < $1.date }
            let expected = Recovery.expectedHours(sets: now.sets, history: past)
            let rated = now.workout.pump[muscle] ?? 0
            let pump = rated > 0 ? rated : Self.pump(now.workout, muscle, history: recent)
            let soreFor = latest.flatMap { $0.level > 0 ? $0.date.timeIntervalSince(now.at) / 3600 : nil }
            return MuscleState(muscle: muscle, workout: now.workout, trained: now.at,
                               readyAt: Recovery.readyAt(session: now.at, expected: expected, latest: latest),
                               level: latest?.level, pump: pump, pumpRated: rated > 0,
                               advice: Recovery.advice(hours: Recovery.hours(after: now.at, until: nil, checks: checks), soreFor: soreFor, pump: pump))
        }
        .sorted { $0.readyAt > $1.readyAt }
    }

    static func mark(_ s: MuscleState, level: Int, _ ctx: ModelContext) {
        ctx.insert(Soreness(muscle: s.muscle, level: level, workoutStart: s.workout.start))
        try? ctx.save()
        remind(finished: Store.all(Workout.self, ctx), ctx)
    }

    /// One notification when the last sore muscle should be fine, so you can say whether it is.
    static func remind(finished: [Workout], _ ctx: ModelContext) {
        let sore = states(finished, soreness: Store.all(Soreness.self, ctx)).filter(\.isSore)
        guard let last = sore.map(\.readyAt).max() else {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["recovery"])
            return
        }
        let names = sore.map { $0.muscle.lowercased() }.joined(separator: ", ")
        Places.notify("recovery", "Still sore?", "Your \(names) should be ready. Mark it in Lifta so it learns how long you need.",
                      after: max(60, last.timeIntervalSinceNow))
    }

    // Advice you've already used, per muscle: the session it was about.
    private static let usedKey = "volumeAdviceUsed"
    static func used(_ s: MuscleState) -> Bool {
        (UserDefaults.standard.dictionary(forKey: usedKey) as? [String: Double])?[s.muscle] == s.workout.start.timeIntervalSince1970
    }
    static func markUsed(_ s: MuscleState) {
        var d = UserDefaults.standard.dictionary(forKey: usedKey) as? [String: Double] ?? [:]
        d[s.muscle] = s.workout.start.timeIntervalSince1970
        UserDefaults.standard.set(d, forKey: usedKey)
    }
}

/// Home: what's still recovering (one tap when it isn't sore any more), what you can train now, and volume advice.
struct RecoveryCard: View {
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<Workout> { $0.end != nil }, sort: \Workout.start, order: .reverse) private var finished: [Workout]
    @Query(sort: \Soreness.date, order: .reverse) private var soreness: [Soreness]
    @Query(sort: \Plan.created) private var plans: [Plan]
    @State private var note: String?
    /// Bumped when advice is used, since that lives outside SwiftData.
    @State private var refresh = 0

    var body: some View {
        let states = RecoveryData.states(finished, soreness: soreness)
        let tired = states.filter { !$0.isReady }
        let advice = states.filter { s in
            guard s.advice != nil, !RecoveryData.used(s) else { return false }
            return Store.volumeItem(s.workout.planName, muscle: s.muscle, ctx) != nil
        }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tired.isEmpty ? "Everything's recovered" : "\(tired.count) muscle\(tired.count == 1 ? "" : "s") still recovering").font(.headline)
                Text(readyLine(tired: Set(tired.map(\.muscle)))).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(tired) { s in
                Divider()
                recoveryRow(s)
            }
            ForEach(advice) { s in
                Divider()
                adviceRow(s)
            }
            if let note { Label(note, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green) }
        }
        .card()
        .id(refresh)
    }

    /// Saved workouts whose muscles are all ready.
    private func readyLine(tired: Set<String>) -> String {
        let lib = Store.library(ctx)
        let ready = plans.filter { p in
            let muscles = Set(p.items.compactMap { lib[$0.exerciseName]?.muscle })
            return !muscles.isEmpty && muscles.isDisjoint(with: tired)
        }
        if ready.isEmpty { return tired.isEmpty ? "You're good to train anything." : "None of your saved workouts are fully ready yet." }
        return "Ready to train: " + ready.prefix(3).map(\.name).joined(separator: ", ")
    }

    private func recoveryRow(_ s: MuscleState) -> some View {
        HStack(spacing: 10) {
            MiniBody(muscle: s.muscle, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.muscle).font(.subheadline.weight(.semibold))
                Text("\(s.isSore ? "Sore" : "Recovering") · ready \(s.readyAt.formatted(.dateTime.weekday(.abbreviated).hour()))")
                    .font(.caption).foregroundStyle(s.isSore ? Color.orange : Color.secondary)
            }
            Spacer(minLength: 4)
            Menu {
                Button("Mild") { RecoveryData.mark(s, level: 1, ctx) }
                Button("Sore") { RecoveryData.mark(s, level: 2, ctx) }
                Button("Very sore") { RecoveryData.mark(s, level: 3, ctx) }
            } label: { Text("Still sore").font(.caption.weight(.semibold)).frame(minHeight: 36) }
            Button { withAnimation { RecoveryData.mark(s, level: 0, ctx) } } label: {
                Label("Not sore", systemImage: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Color.onAccent)
                    .padding(.horizontal, 10).frame(minHeight: 36).background(Color.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(s.muscle) is not sore any more")
        }
    }

    @ViewBuilder private func adviceRow(_ s: MuscleState) -> some View {
        if let a = s.advice {
            let why = a.why.prefix(1).uppercased() + String(a.why.dropFirst()) + (s.pumpRated ? "" : " (estimated)")
            HStack(spacing: 10) {
                Image(systemName: a.delta > 0 ? "plus.circle.fill" : "minus.circle.fill").font(.title3).foregroundStyle(a.delta > 0 ? Color.green : Color.orange)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(s.muscle): \(a.delta > 0 ? "do one more set" : "do one set less")").font(.subheadline.weight(.semibold))
                    Text(why).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button("Apply") {
                    note = Store.adjustPlan(s.workout.planName, muscle: s.muscle, by: a.delta, ctx)
                    RecoveryData.markUsed(s)
                    refresh += 1
                }
                .font(.caption.weight(.bold)).buttonStyle(.bordered).tint(Color.accent)
            }
        }
    }
}
