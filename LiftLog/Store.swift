import Foundation
import Observation
import SwiftData
import UserNotifications

@Observable final class RestTimer {
    var start: Date?
    var target = 90
    /// Whose rest this is in duo mode ("Sam"); nil for yours.
    var who: String?
    var isRunning: Bool { start != nil }
    private let key: String

    /// Restores a rest that was running when the app was closed.
    init(key: String = "rest") {
        self.key = key
        let d = UserDefaults.standard
        if d.double(forKey: "\(key).start") > 0 { start = Date(timeIntervalSince1970: d.double(forKey: "\(key).start")) }
        if d.integer(forKey: "\(key).target") > 0 { target = d.integer(forKey: "\(key).target") }
        who = d.string(forKey: "\(key).who")
    }

    func begin(_ seconds: Int) { start = .now; target = seconds; schedule(); persist() }
    func stop() {
        start = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [key])
        persist()
    }
    func setTarget(_ s: Int) { target = max(15, s); schedule(); persist() }

    private func persist() {
        UserDefaults.standard.set(start?.timeIntervalSince1970 ?? 0, forKey: "\(key).start")
        UserDefaults.standard.set(target, forKey: "\(key).target")
        UserDefaults.standard.set(who, forKey: "\(key).who")
    }
    func elapsed(at d: Date) -> Int { start.map { Int(d.timeIntervalSince($0)) } ?? 0 }
    func remaining(at d: Date) -> Int { target - elapsed(at: d) }

    /// Buzz when rest is up, even with the phone locked.
    private func schedule() {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: [key])
        guard let start else { return }
        let fire = start.addingTimeInterval(TimeInterval(target)).timeIntervalSinceNow
        guard fire > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = who.map { "\($0)'s rest is up" } ?? "Rest's up"
        content.body = who.map { "Time for \($0)'s next set." } ?? "Time for your next set."
        content.sound = .default
        c.add(UNNotificationRequest(identifier: key, content: content,
                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: fire, repeats: false)))
    }
}

struct Point: Identifiable, Equatable {
    let date: Date
    let value: Double
    var id: Date { date }
}

/// Deterministic data actions shared by the screens.
@MainActor enum Store {
    static func all<T: PersistentModel>(_ t: T.Type, _ ctx: ModelContext) -> [T] { (try? ctx.fetch(FetchDescriptor<T>())) ?? [] }

    static func library(_ ctx: ModelContext) -> [String: Exercise] {
        Dictionary(all(Exercise.self, ctx).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    }

    static func entries(_ name: String, _ ctx: ModelContext) -> [WorkoutExercise] {
        let d = FetchDescriptor<WorkoutExercise>(predicate: #Predicate<WorkoutExercise> { $0.exerciseName == name })
        return (try? ctx.fetch(d)) ?? []
    }

    /// Working sets of the most recent finished session of an exercise, and the gym it was done at.
    static func lastSession(_ name: String, _ ctx: ModelContext) -> (sets: [SetLog], gym: String)? {
        let done = entries(name, ctx).filter { $0.workout?.end != nil && $0.sets.contains(where: \.isHard) }
        guard let e = done.max(by: { ($0.workout?.start ?? .distantPast) < ($1.workout?.start ?? .distantPast) }) else { return nil }
        return (e.sortedSets.filter(\.isHard), e.workout?.gymName ?? "")
    }

    /// Last top weight for an exercise, converted to the given gym.
    static func currentWeight(_ ex: Exercise, at gym: Gym?, gyms: [Gym], _ ctx: ModelContext) -> String? {
        guard let last = lastSession(ex.name, ctx), let top = last.sets.max(by: { $0.weight < $1.weight }) else { return nil }
        let w = gym?.name == last.gym ? top.weight
            : Calibration.fromBase(Calibration.toBase(top.weight, factor: gyms.named(last.gym)?.factor(ex.equipment)), factor: gym?.factor(ex.equipment))
        return "\(fmtWeight(w)) × \(top.reps)"
    }

    static func restHistory(_ name: String, _ ctx: ModelContext) -> [Int] {
        let sets = entries(name, ctx).filter { $0.workout?.duo != true }.flatMap(\.sets).filter(\.done)
        return sets.sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }.prefix(12).compactMap(\.restTaken)
    }

    /// Next plan in rotation after the last finished one.
    /// The saved workout whose muscles have rested longest (pull yesterday → legs today), rotation order on ties.
    static func nextPlan(plans: [Plan], finished: [Workout]) -> Plan? {
        guard !plans.isEmpty else { return nil }
        let ctx = AppState.container.mainContext
        let lib = library(ctx)
        var last: [String: Date] = [:]
        for w in finished where w.end != nil {
            for e in w.entries where e.sets.contains(where: \.isHard) { last[e.muscle] = max(last[e.muscle] ?? .distantPast, w.start) }
        }
        // A muscle you said is still sore counts as not rested at all.
        for m in RecoveryData.states(finished, soreness: all(Soreness.self, ctx)) where m.isSore { last[m.muscle] = .now }
        let shapes = plans.map { p in (name: p.name, muscles: Set(p.items.compactMap { lib[$0.exerciseName]?.muscle })) }
        let after = finished.max(by: { $0.start < $1.start })?.planName
        let name = NextWorkout.pick(shapes, last: last, rotationAfter: after)
        return plans.first { $0.name == name } ?? plans.first
    }

    @discardableResult
    static func startWorkout(plan: Plan?, gym: Gym?, goal: Goal, _ ctx: ModelContext) -> Workout {
        let w = Workout(name: plan?.name ?? "Workout", gymName: gym?.name ?? "", planName: plan?.name)
        ctx.insert(w)
        gym?.lastUsed = .now
        let lib = library(ctx)
        if let gym, gym.equipment.count == Equipment.all.count, let preset = Equipment.preset(forGym: gym.name),
           !UserDefaults.standard.bool(forKey: "preset-\(gym.name)") {
            gym.equipment = preset   // e.g. Planet Fitness: no barbells
            UserDefaults.standard.set(true, forKey: "preset-\(gym.name)")
        }
        let items = (plan?.sortedItems ?? []).compactMap { i in resolve(i.exerciseName, lib).map { (ex: $0, item: i) } }
        let deload = isDeload
        for i in Order.spread(items.map { $0.ex.muscle }) {
            let (ex, item) = items[i]
            // Not at this gym (barbell bench at a Planet Fitness): use the closest thing it has.
            let use = gym.flatMap { g in g.has(ex.equipment) ? nil : substitute(for: ex, at: g, lib) } ?? ex
            add(use, sets: deload ? Meso.deloadSets(item.sets) : item.sets, planWeight: use === ex ? item.weight : 0, to: w, gym: gym, goal: goal, ctx)
            if use !== ex, let e = w.sortedEntries.last { e.swappedFrom = ex.name }
        }
        if deload {
            for e in w.entries {
                for s in e.sets { s.weight = Meso.deloadWeight(s.weight); s.rir = min(4, s.rir + 2) }
                e.hint = "Deload week: lighter and fewer sets so you recover. Back to normal next week."
            }
        }
        try? ctx.save()
        return w
    }

    /// Same muscle and movement with equipment the gym has; liked ones first, then the same pattern, then compound-ness.
    static func substitute(for ex: Exercise, at gym: Gym, _ lib: [String: Exercise]) -> Exercise? {
        lib.values.filter { $0.name != ex.name && $0.muscle == ex.muscle && gym.has($0.equipment) }
            .sorted { a, b in
                let ka = (a.pattern == ex.pattern ? 0 : 1, a.isCompound == ex.isCompound ? 0 : 1, a.liked ? 0 : 1, a.name)
                let kb = (b.pattern == ex.pattern ? 0 : 1, b.isCompound == ex.isCompound ? 0 : 1, b.liked ? 0 : 1, b.name)
                return ka < kb
            }
            .first
    }

    /// The easier option shown on every exercise.
    static func easier(_ name: String, gym: Gym?, _ lib: [String: Exercise]) -> Exercise? {
        guard let ex = lib[name] else { return nil }
        let all = lib.values.map { (name: $0.name, muscle: $0.muscle, pattern: $0.pattern, equipment: $0.equipment) }
        return Easier.pick((ex.name, ex.muscle, ex.pattern, ex.equipment), from: all, has: { gym?.has($0) ?? true }).flatMap { lib[$0] }
    }

    static var isDeload: Bool {
        let d = UserDefaults.standard
        let len = d.integer(forKey: Prefs.mesoLength)
        guard len > 1, d.double(forKey: Prefs.mesoStart) > 0 else { return false }
        return Meso.isDeload(start: Date(timeIntervalSince1970: d.double(forKey: Prefs.mesoStart)), length: len)
    }

    /// Hold-and-drag: puts the exercise with `uid` where `target` is.
    static func moveEntry(_ w: Workout, uid: String, to target: WorkoutExercise) {
        var list = w.sortedEntries
        list.move(where: { $0.uid == uid }, to: { $0 === target })
        for (i, e) in list.enumerated() { e.order = i }
    }

    /// Drag-to-reorder from the workout overview.
    static func move(_ w: Workout, from: IndexSet, to: Int) {
        var list = w.sortedEntries
        list.move(fromOffsets: from, toOffset: to)
        for (i, e) in list.enumerated() { e.order = i }
    }

    /// "More volume": adds another exercise for a muscle, liked ones first, skipping what's already in the workout.
    @discardableResult
    static func addVolume(_ muscle: String, to w: Workout, gym: Gym?, goal: Goal, _ ctx: ModelContext) -> String? {
        let used = Set(w.entries.map(\.exerciseName))
        let pick = all(Exercise.self, ctx).filter { $0.muscle == muscle && !used.contains($0.name) && $0.replacedBy == nil && gym?.has($0.equipment) != false }
            .sorted { ($0.liked ? 0 : 1, $0.isCompound ? 1 : 0, $0.name) < ($1.liked ? 0 : 1, $1.isCompound ? 1 : 0, $1.name) }.first
        guard let ex = pick else { return nil }
        add(ex, sets: 2, to: w, gym: gym, goal: goal, ctx)
        try? ctx.save()
        return ex.name
    }

    static func toggleSuperset(_ e: WorkoutExercise, with next: WorkoutExercise) {
        if e.superset != 0 && e.superset == next.superset { e.superset = 0; next.superset = 0; return }
        let g = e.superset != 0 ? e.superset : next.superset != 0 ? next.superset : (e.workout?.entries.map(\.superset).max() ?? 0) + 1
        // Joining two supersets merges them whole.
        if next.superset != 0 && next.superset != g { let old = next.superset; for x in e.workout?.entries ?? [] where x.superset == old { x.superset = g } }
        e.superset = g; next.superset = g
    }

    static func partners(_ e: WorkoutExercise) -> [WorkoutExercise] {
        guard e.superset != 0, let w = e.workout else { return [] }
        return w.sortedEntries.filter { $0.superset == e.superset && $0 !== e }
    }

    static func addWarmups(_ e: WorkoutExercise, _ ctx: ModelContext) {
        guard let work = e.currentSet?.weight else { return }
        let ws = Warmup.sets(work: work, equipment: e.equipment)
        for s in e.sets { s.order += ws.count }
        for (i, w) in ws.enumerated() {
            let s = SetLog(order: i, weight: w.weight, reps: w.reps, rir: 4)
            s.kind = SetKind.warmup.rawValue
            ctx.insert(s)
            e.sets.append(s)
        }
    }

    /// Change the remaining sets after coaching advice.
    static func apply(_ a: Coach.Advice, to e: WorkoutExercise) {
        for s in e.sets where !s.done && !s.skipped && s.kind != SetKind.warmup.rawValue {
            switch a {
            case .addWeight(let w), .dropWeight(let w): s.weight = w
            case .addReps(let r): s.reps = r
            }
        }
    }

    /// A new best estimated max for this exercise (in this gym's units), or nil.
    static func personalRecord(_ s: SetLog, in e: WorkoutExercise, _ ctx: ModelContext) -> String? {
        guard s.isHard, s.weight > 0 else { return nil }
        let past = entries(e.exerciseName, ctx).filter { $0.workout?.end != nil && $0.workout?.gymName == e.workout?.gymName }
            .flatMap(\.sets).filter(\.isHard)
        guard !past.isEmpty else { return nil }
        let best = past.map { Strength.e1RM(weight: $0.weight, reps: $0.reps) }.max() ?? 0
        let now = Strength.e1RM(weight: s.weight, reps: s.reps)
        let heaviest = past.map(\.weight).max() ?? 0
        if s.weight > heaviest { return "New weight PR: \(fmtWeight(s.weight)) lbs on \(e.exerciseName)" }
        if now > best + 0.5 { return "New PR on \(e.exerciseName): est. max \(fmtWeight(now.rounded())) lbs (+\(fmtWeight((now - best).rounded())))" }
        return nil
    }

    /// The exercise to actually do, following a saved "always use instead" swap.
    static func resolve(_ name: String, _ lib: [String: Exercise]) -> Exercise? {
        guard let ex = lib[name] else { return nil }
        if let r = ex.replacedBy, let to = lib[r] { return to }
        return ex
    }

    /// Replace an exercise mid-workout. Logged sets stay; the rest are refilled for the new exercise.
    static func swap(_ e: WorkoutExercise, to ex: Exercise, always: Bool, gym: Gym?, goal: Goal, _ ctx: ModelContext) {
        let old = e.exerciseName
        if always, let from = library(ctx)[old] {
            from.replacedBy = ex.name
            if ex.replacedBy == old { ex.replacedBy = nil }
        }
        let pending = e.sets.filter { !$0.done }
        let next = (e.sets.filter(\.done).map(\.order).max() ?? -1) + 1
        for s in pending { e.sets.removeAll { $0 === s }; ctx.delete(s) }
        e.exerciseName = ex.name
        e.muscle = ex.muscle
        e.equipment = ex.equipment
        e.isCompound = ex.isCompound
        e.restSeconds = ex.restSeconds
        e.swappedFrom = old
        prefill(e, count: max(1, pending.count), planWeight: 0, gym: gym, goal: goal, startOrder: next, ctx)
        if let p = e.workout?.partnerUID {
            Duo.clearPending(e, ctx)
            Duo.fill(e, partner: p, goal: goal, ctx)
        }
        try? ctx.save()
    }

    /// Deletes a workout and its sets. Its photos stay in Progress.
    static func deleteWorkout(_ w: Workout, _ ctx: ModelContext) {
        for p in all(BodyLog.self, ctx) where p.workoutStart == w.start { p.workoutStart = nil }
        ctx.delete(w)
        try? ctx.save()
    }

    static func remove(_ e: WorkoutExercise, _ ctx: ModelContext) {
        e.workout?.entries.removeAll { $0 === e }
        ctx.delete(e)
        try? ctx.save()
    }

    static func add(_ ex: Exercise, sets: Int = 3, planWeight: Double = 0, to w: Workout, gym: Gym?, goal: Goal, _ ctx: ModelContext) {
        let e = WorkoutExercise(ex, order: (w.entries.map(\.order).max() ?? -1) + 1)
        ctx.insert(e)
        w.entries.append(e)
        prefill(e, count: max(1, sets), planWeight: planWeight, gym: gym, goal: goal, ctx)
        if let p = w.partnerUID { Duo.fill(e, partner: p, goal: goal, ctx) }
    }

    /// "+ Superset": adds an exercise right after `e` and links the two.
    static func addSuperset(_ ex: Exercise, with e: WorkoutExercise, gym: Gym?, goal: Goal, _ ctx: ModelContext) {
        guard let w = e.workout else { return }
        let rounds = e.sets.filter { !$0.skipped && $0.kind != SetKind.warmup.rawValue }.count
        add(ex, sets: max(1, rounds), to: w, gym: gym, goal: goal, ctx)
        guard let new = w.entries.max(by: { $0.order < $1.order }) else { return }
        let group = w.sortedEntries.filter { $0.superset != 0 && $0.superset == e.superset }
        let after = (group.last ?? e).order
        for x in w.entries where x !== new && x.order > after { x.order += 1 }
        new.order = after + 1
        toggleSuperset(e, with: new)
        try? ctx.save()
    }

    /// Fill sets from last session (adjusted for gym + progression) or from the plan.
    static func prefill(_ e: WorkoutExercise, count: Int, planWeight: Double, gym: Gym?, goal: Goal, startOrder: Int = 0, _ ctx: ModelContext) {
        let range = goal.reps(compound: e.isCompound)
        let inc = Progression.increment(equipment: e.equipment, compound: e.isCompound)
        var made: [SetLog] = []
        if let last = lastSession(e.exerciseName, ctx), !last.sets.isEmpty {
            let gyms = all(Gym.self, ctx)
            let sameGym = gym?.name == last.gym
            for i in 0..<count {
                let s = last.sets[min(i, last.sets.count - 1)]
                let w = sameGym ? s.weight
                    : Calibration.fromBase(Calibration.toBase(s.weight, factor: gyms.named(last.gym)?.factor(e.equipment)), factor: gym?.factor(e.equipment))
                let n = Progression.next(after: SetTarget(weight: w, reps: s.reps, rir: s.rir), range: range, targetRIR: goal.targetRIR, increment: inc)
                made.append(SetLog(order: startOrder + i, weight: n.weight, reps: n.reps, rir: n.rir, prevText: "\(fmtWeight(s.weight))×\(s.reps)"))
            }
            let f = last.sets[0]
            e.hint = "Try \(fmtWeight(made[0].weight)) lbs × \(made[0].reps) — last time \(fmtWeight(f.weight)) × \(f.reps) at RIR \(f.rir)"
                + (sameGym ? "" : " at \(last.gym), adjusted")
        } else {
            for i in 0..<count { made.append(SetLog(order: startOrder + i, weight: planWeight, reps: range.lowerBound, rir: goal.targetRIR)) }
            e.hint = "First time: pick a weight you can do for \(range.lowerBound)–\(range.upperBound) reps with \(goal.targetRIR) left in the tank"
        }
        for s in made { ctx.insert(s); e.sets.append(s) }
    }

    /// Logs or un-logs a set and starts the rest timer.
    /// Returns a muscle when all of its sets are finished and feedback hasn't been asked for yet.
    static func toggle(_ set: SetLog, in e: WorkoutExercise, workout: Workout, timer: RestTimer, _ ctx: ModelContext) -> String? {
        set.done.toggle()
        guard set.done else { set.doneAt = nil; set.restTaken = nil; return nil }
        let now = Date.now
        if let prev = workout.allSets.compactMap(\.doneAt).max() { set.restTaken = min(Int(now.timeIntervalSince(prev)), 900) }
        else { workout.start = now } // the clock starts at the first set, not when the workout was created
        set.doneAt = now
        let anyLeft = workout.allSets.contains { !$0.done && !$0.skipped }
        let partnerNext = partners(e).contains { $0.order > e.order && $0.currentSet != nil }
        if !anyLeft { timer.stop() }
        else if partnerNext { timer.stop() } // superset: go straight to the partner, rest after the round
        else { timer.begin(Rest.suggested(base: e.restSeconds, history: restHistory(e.exerciseName, ctx))) }
        let m = e.muscle
        let sets = workout.entries.filter { $0.muscle == m }.flatMap(\.sets)
        guard sets.allSatisfy({ $0.done || $0.skipped }), !workout.feedbackGiven.contains(m) else { return nil }
        workout.feedbackGiven.append(m)
        return m
    }

    /// Logs one lift on a past date: into that day's workout if there is one, else a new one-set workout.
    @discardableResult
    static func logPastLift(_ ex: Exercise, weight: Double, reps: Int, on date: Date, gym: Gym?, _ ctx: ModelContext) -> SetLog {
        let cal = Calendar.current
        let w: Workout
        if let have = all(Workout.self, ctx).first(where: { $0.end != nil && cal.isDate($0.start, inSameDayAs: date) }) { w = have } else {
            w = Workout(name: "Logged lift", gymName: gym?.name ?? "", planName: nil)
            w.start = cal.isDateInToday(date) ? .now : cal.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
            w.end = w.start
            ctx.insert(w)
        }
        let e = w.entries.first { $0.exerciseName == ex.name } ?? {
            let e = WorkoutExercise(ex, order: (w.entries.map(\.order).max() ?? -1) + 1)
            ctx.insert(e)
            w.entries.append(e)
            return e
        }()
        let s = SetLog(order: (e.sets.map(\.order).max() ?? -1) + 1, weight: weight, reps: reps, rir: 0)
        s.done = true
        s.doneAt = w.start
        ctx.insert(s)
        e.sets.append(s)
        try? ctx.save()
        return s
    }

    /// "Add set" on a finished workout: a logged copy of the last set.
    static func addPastSet(to e: WorkoutExercise, _ ctx: ModelContext) {
        let last = e.sortedSets.last
        let s = SetLog(order: (last?.order ?? -1) + 1, weight: last?.weight ?? 0, reps: last?.reps ?? 8, rir: last?.rir ?? 2)
        s.done = true
        s.doneAt = last?.doneAt ?? e.workout?.start
        ctx.insert(s)
        e.sets.append(s)
        try? ctx.save()
    }

    static func addPastExercise(_ ex: Exercise, to w: Workout, _ ctx: ModelContext) {
        let e = WorkoutExercise(ex, order: (w.entries.map(\.order).max() ?? -1) + 1)
        ctx.insert(e)
        w.entries.append(e)
        addPastSet(to: e, ctx)
    }

    static func addSet(after s: SetLog?, in e: WorkoutExercise, _ ctx: ModelContext) {
        let base = s ?? e.sortedSets.last
        let order = (base?.order ?? -1) + 1
        for x in e.sets where x.order >= order { x.order += 1 }
        let n = SetLog(order: order, weight: base?.weight ?? 0, reps: base?.reps ?? 8, rir: base?.rir ?? 2)
        ctx.insert(n)
        e.sets.append(n)
    }

    static func delete(_ s: SetLog, _ ctx: ModelContext) {
        s.entry?.sets.removeAll { $0 === s }
        ctx.delete(s)
        try? ctx.save()
    }

    /// Ends the workout and carries the top working weights back into its plan.
    static func finish(_ w: Workout, _ ctx: ModelContext) {
        w.end = .now
        if let name = w.planName, let plan = all(Plan.self, ctx).first(where: { $0.name == name }) {
            for item in plan.items {
                if let top = w.entries.first(where: { $0.exerciseName == item.exerciseName })?.sets.filter(\.isHard).map(\.weight).max() {
                    item.weight = top
                }
            }
        }
        try? ctx.save()
    }

    /// Saves feedback and adjusts next time's sets for that muscle in the plan. Returns a short summary.
    static func applyFeedback(muscle: String, joint: Int, sore: Int, pump: Int, volume: Int, workout: Workout, _ ctx: ModelContext) -> String {
        ctx.insert(MuscleFeedback(muscle: muscle, joint: joint, sore: sore, pump: pump, volume: volume))
        let delta = FeedbackRule.setDelta(joint: joint, sore: sore, pump: pump, volume: volume)
        if delta != 0, let done = adjustPlan(workout.planName, muscle: muscle, by: delta, ctx) { return done }
        try? ctx.save()
        return "\(muscle): keeping the same sets next time"
    }

    /// The exercise that gains or loses a set when a muscle's volume changes: its first one in the plan.
    static func volumeItem(_ planName: String?, muscle: String, _ ctx: ModelContext) -> PlanItem? {
        let lib = library(ctx)
        return all(Plan.self, ctx).first { $0.name == planName }?.sortedItems.first { lib[$0.exerciseName]?.muscle == muscle }
    }

    /// Changes next time's sets for a muscle in a saved workout. Returns a short summary, or nil when there's nothing to change.
    static func adjustPlan(_ planName: String?, muscle: String, by delta: Int, _ ctx: ModelContext) -> String? {
        guard planName != nil, let item = volumeItem(planName, muscle: muscle, ctx) else { return nil }
        item.sets = max(1, item.sets + delta)
        try? ctx.save()
        return "\(muscle): \(delta > 0 ? "+1" : "−1") set of \(item.exerciseName) next time"
    }

    static func weeklySets(_ workouts: [Workout], now: Date = .now) -> [String: Int] {
        guard let week = Calendar.current.dateInterval(of: .weekOfYear, for: now) else { return [:] }
        var r: [String: Int] = [:]
        for w in workouts where week.contains(w.start) {
            for e in w.entries { r[e.muscle, default: 0] += e.sets.filter(\.isHard).count }
        }
        return r
    }

    /// Best estimated max per session, in home-base gym units.
    static func e1RMSeries(_ name: String, workouts: [Workout], gyms: [Gym]) -> [Point] {
        workouts.filter { $0.end != nil }.sorted { $0.start < $1.start }.compactMap { w in
            guard let e = w.entries.first(where: { $0.exerciseName == name }) else { return nil }
            let f = gyms.named(w.gymName)?.factor(e.equipment)
            let best = e.sets.filter(\.isHard).map { Strength.e1RM(weight: Calibration.toBase($0.weight, factor: f), reps: $0.reps) }.max()
            return best.map { Point(date: w.start, value: $0.rounded()) }
        }
    }

    /// Calibration factor for a machine at `gym`, from estimated maxes logged there vs the home base.
    static func estimateFactor(_ equipment: String, gym: Gym, workouts: [Workout], gyms: [Gym]) -> Double? {
        guard let base = gyms.first(where: \.isBase), base.name != gym.name else { return nil }
        func maxes(_ g: String) -> [Double] {
            workouts.filter { $0.gymName == g && $0.end != nil }.flatMap(\.entries).filter { $0.equipment == equipment }
                .flatMap(\.sets).filter(\.isHard).map { Strength.e1RM(weight: $0.weight, reps: $0.reps) }
        }
        return Calibration.estimate(base: maxes(base.name), here: maxes(gym.name))
    }
}
