import Foundation
import HealthKit
import Observation

/// HealthKit strength workout: keeps the app running during the session and reads heart rate.
@Observable final class WorkoutManager: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    private(set) var heartRate: Double = 0
    private(set) var energy: Double = 0
    /// Called with heart rate and calories each time the watch measures them.
    @ObservationIgnored var onUpdate: ((Double, Double) -> Void)?
    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?

    func start() {
        guard session == nil, HKHealthStore.isHealthDataAvailable() else { return }
        let share: Set<HKSampleType> = [HKObjectType.workoutType()]
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
        store.requestAuthorization(toShare: share, read: read) { ok, error in
            if let error { print("WorkoutManager: authorization failed: \(error)") }
            guard ok else { return }
            DispatchQueue.main.async { self.begin() }
        }
    }

    private func begin() {
        guard session == nil else { return }
        let config = HKWorkoutConfiguration()
        config.activityType = .traditionalStrengthTraining
        config.locationType = .indoor
        do {
            let s = try HKWorkoutSession(healthStore: store, configuration: config)
            let b = s.associatedWorkoutBuilder()
            b.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
            s.delegate = self
            b.delegate = self
            session = s
            builder = b
            let now = Date()
            s.startActivity(with: now)
            b.beginCollection(withStart: now) { _, error in
                if let error { print("WorkoutManager: collection failed: \(error)") }
            }
        } catch {
            print("WorkoutManager: could not start session: \(error)")
        }
    }

    func end() {
        guard let s = session, let b = builder else { return }
        session = nil
        builder = nil
        s.end()
        b.endCollection(withEnd: Date()) { _, _ in b.finishWorkout { _, _ in } }
        heartRate = 0
        energy = 0
    }

    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let hr = HKQuantityType(.heartRate), kcal = HKQuantityType(.activeEnergyBurned)
        guard collectedTypes.contains(hr) || collectedTypes.contains(kcal) else { return }
        let bpm = workoutBuilder.statistics(for: hr)?.mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        let burned = workoutBuilder.statistics(for: kcal)?.sumQuantity()?.doubleValue(for: .kilocalorie())
        DispatchQueue.main.async {
            if let bpm { self.heartRate = bpm }
            if let burned { self.energy = burned }
            self.onUpdate?(self.heartRate, self.energy)
        }
    }

    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date) {}
    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        print("WorkoutManager: session failed: \(error)")
    }
}
