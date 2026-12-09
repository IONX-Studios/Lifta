import Foundation
import Observation
import SwiftData
import UserNotifications

@Observable final class RestTimer {
    var start: Date?
    var target = 90
    var isRunning: Bool { start != nil }

    func begin(_ seconds: Int) { start = .now; target = seconds; schedule() }
    func stop() { start = nil; UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["rest"]) }
    func setTarget(_ s: Int) { target = max(15, s); schedule() }
    func elapsed(at d: Date) -> Int { start.map { Int(d.timeIntervalSince($0)) } ?? 0 }
    func remaining(at d: Date) -> Int { target - elapsed(at: d) }

    /// Buzz when rest is up, even with the phone locked.
    private func schedule() {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: ["rest"])
        guard let start else { return }
        let fire = start.addingTimeInterval(TimeInterval(target)).timeIntervalSinceNow
        guard fire > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest's up"
        content.body = "Time for your next set."
        content.sound = .default
        c.add(UNNotificationRequest(identifier: "rest", content: content,
                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: fire, repeats: false)))
    }
}

struct Point: Identifiable {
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
        let sets = entries(name, ctx).flatMap(\.sets).filter(\.done)
        return sets.sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }.prefix(12).compactMap(\.restTaken)
    }

    /// Next plan in rotation after the last finished one.
    static func nextPlan(plans: [Plan], finished: [Workout]) -> Plan? {
        guard let last = finished.max(by: { $0.start < $1.start })?.planName,
              let i = plans.firstIndex(where: { $0.name == last }) else { return plans.first }
        return plans[(i + 1) % plans.count]
    }

    @discardableResult
    static func startWorkout(plan: Plan?, gym: Gym?, goal: Goal, _ ctx: ModelContext) -> Workout {
        let w = Workout(name: plan?.name ?? "Workout", gymName: gym?.name ?? "", planName: plan?.name)
        ctx.insert(w)
        gym?.lastUsed = .now
        let lib = library(ctx)
        for item in plan?.sortedItems ?? [] {
            if let ex = resolve(item.exerciseName, lib) { add(ex, sets: item.sets, planWeight: item.weight, to: w, gym: gym, goal: goal, ctx) }
        }
        try? ctx.save()
        return w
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
        set.doneAt = now
        timer.begin(Rest.suggested(base: e.restSeconds, history: restHistory(e.exerciseName, ctx)))
        let m = e.muscle
        let sets = workout.entries.filter { $0.muscle == m }.flatMap(\.sets)
        guard sets.allSatisfy({ $0.done || $0.skipped }), !workout.feedbackGiven.contains(m) else { return nil }
        workout.feedbackGiven.append(m)
        return m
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
        let lib = library(ctx)
        guard delta != 0, let name = workout.planName, let plan = all(Plan.self, ctx).first(where: { $0.name == name }),
              let item = plan.sortedItems.first(where: { lib[$0.exerciseName]?.muscle == muscle }) else {
            try? ctx.save()
            return "\(muscle): keeping the same sets next time"
        }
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
