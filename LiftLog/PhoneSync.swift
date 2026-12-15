import Foundation
import SwiftData
import WatchConnectivity

/// Sends today's workout to the watch and applies the watch's commands to SwiftData.
final class PhoneSync: NSObject, WCSessionDelegate {
    static let shared = PhoneSync()
    private var container: ModelContainer?
    private var timer: RestTimer?

    func start(container: ModelContainer, timer: RestTimer) {
        self.container = container
        self.timer = timer
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor func push(_ w: Workout?) {
        let s = WCSession.default
        guard WCSession.isSupported(), s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return }
        let ctx = container?.mainContext
        do {
            try s.updateApplicationContext(SyncCoding.encode(w.map { snapshot($0, ctx) }, key: SyncCoding.snapshotKey))
        } catch {
            print("PhoneSync: could not update watch: \(error)")
        }
    }

    @MainActor private func snapshot(_ w: Workout, _ ctx: ModelContext?) -> WatchSnapshot {
        WatchSnapshot(
            workoutName: w.name, gymName: w.gymName,
            exercises: w.sortedEntries.map { e in
                let rest = ctx.map { Rest.suggested(base: e.restSeconds, history: Store.restHistory(e.exerciseName, $0)) } ?? e.restSeconds
                return WatchExercise(id: e.uid, name: e.exerciseName, muscle: e.muscle,
                                     increment: Progression.increment(equipment: e.equipment, compound: e.isCompound),
                                     restSeconds: rest,
                                     sets: e.sortedSets.filter { !$0.skipped }.map {
                                         WatchSet(id: $0.uid, weight: $0.weight, reps: $0.reps, rir: $0.rir, done: $0.done)
                                     })
            },
            restStart: timer?.start, restTarget: timer?.target ?? 90)
    }

    @MainActor private func handle(_ cmd: WatchCommand) {
        if case let .vitals(bpm, energy) = cmd { WatchVitals.shared.update(bpm: bpm, energy: energy); return }
        guard let ctx = container?.mainContext, let timer else { return }
        let active = Store.all(Workout.self, ctx).first { $0.end == nil }
        switch cmd {
        case let .logSet(id, weight, reps, rir, _):
            guard let w = active,
                  let e = w.entries.first(where: { entry in entry.sets.contains { set in set.uid == id } }),
                  let s = e.sets.first(where: { $0.uid == id }), !s.done else { break }
            s.weight = weight
            s.reps = reps
            s.rir = rir
            _ = Store.toggle(s, in: e, workout: w, timer: timer, ctx)
        case let .restTarget(t):
            timer.setTarget(t)
        case .endRest:
            timer.stop()
        case .vitals: break
        case .startNext:
            guard active == nil else { break }
            let plans = Store.all(Plan.self, ctx).sorted { $0.created < $1.created }
            let finished = Store.all(Workout.self, ctx).filter { $0.end != nil }
            let goal = Goal(rawValue: UserDefaults.standard.string(forKey: Prefs.goal) ?? "") ?? .hypertrophy
            let gym = Store.all(Gym.self, ctx).current(UserDefaults.standard.string(forKey: Prefs.gym) ?? "")
            Store.startWorkout(plan: Store.nextPlan(plans: plans, finished: finished), gym: gym, goal: goal, ctx)
        }
        try? ctx.save()
        push(Store.all(Workout.self, ctx).first { $0.end == nil })
    }

    private func receive(_ dict: [String: Any]) {
        guard let cmd = SyncCoding.decode(WatchCommand.self, from: dict, key: SyncCoding.commandKey) else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.handle(cmd) } }
    }

    // MARK: WCSessionDelegate (called on a background queue)
    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error { print("PhoneSync: activation failed: \(error)") }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { receive(message) }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { receive(userInfo) }
}
