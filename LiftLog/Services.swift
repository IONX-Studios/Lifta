import ActivityKit
import AppIntents
import CoreLocation
import HealthKit
import Observation
import SwiftData
import SwiftUI
import UserNotifications
import WidgetKit

/// Shared by the app, Siri and background location events (which can launch the app without UI).
@MainActor enum AppState {
    static let container: ModelContainer = {
        do {
            return try ModelContainer(for: Gym.self, Exercise.self, Plan.self, PlanItem.self, Workout.self,
                                      WorkoutExercise.self, SetLog.self, BodyLog.self, MuscleFeedback.self, Measurement.self,
                                      Partner.self, PartnerSet.self, Soreness.self)
        } catch {
            fatalError("Could not open the Lifta database: \(error)")
        }
    }()
    static let timer = RestTimer()
    /// Rest for the partner logged on this phone, kept apart so one person's set doesn't reset the other's rest.
    static let partnerTimer = RestTimer(key: "rest.partner")

    static var active: Workout? {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.end == nil }, sortBy: [SortDescriptor(\.start, order: .reverse)])
        d.fetchLimit = 1
        return try? container.mainContext.fetch(d).first
    }
}

/// Things a notification tap asks the UI to open.
@Observable final class Router {
    static let shared = Router()
    var checkIn = false
    var quickLog = false
    var importing: ImportRequest?
}

/// Opens the import screen, with a file when another app shared one to Lifta.
struct ImportRequest: Identifiable {
    let id = UUID()
    var url: URL?
}

// MARK: - Places (GPS gyms + home)

final class Places: NSObject, CLLocationManagerDelegate {
    static let shared = Places()
    private let mgr = CLLocationManager()
    private var once: ((CLLocation?) -> Void)?

    var status: CLAuthorizationStatus { mgr.authorizationStatus }

    func start() {
        mgr.delegate = self
        Task { @MainActor in self.refresh() }
    }

    func requestAlways() { mgr.requestAlwaysAuthorization() }

    /// One-shot current location.
    func here(_ done: @escaping (CLLocation?) -> Void) {
        once = done
        if mgr.authorizationStatus == .notDetermined { mgr.requestAlwaysAuthorization() }
        mgr.requestLocation()
    }

    /// Re-register geofences for every gym with a location, plus home.
    @MainActor func refresh() {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        for r in mgr.monitoredRegions { mgr.stopMonitoring(for: r) }
        for g in Store.all(Gym.self, AppState.container.mainContext) {
            if let la = g.latitude, let lo = g.longitude { watch("gym:" + g.name, la, lo) }
        }
        let d = UserDefaults.standard
        if d.object(forKey: Prefs.homeLat) != nil { watch("home", d.double(forKey: Prefs.homeLat), d.double(forKey: Prefs.homeLon)) }
    }

    private func watch(_ id: String, _ lat: Double, _ lon: Double) {
        let r = CLCircularRegion(center: CLLocationCoordinate2D(latitude: lat, longitude: lon), radius: 150, identifier: id)
        r.notifyOnEntry = true
        r.notifyOnExit = false
        mgr.startMonitoring(for: r)
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let l = locations.last
        DispatchQueue.main.async { self.once?(l); self.once = nil }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        print("Places: location failed: \(error)")
        DispatchQueue.main.async { self.once?(nil); self.once = nil }
    }

    func locationManager(_ m: CLLocationManager, didEnterRegion region: CLRegion) {
        let id = region.identifier
        Task { @MainActor in Places.entered(id) }
    }

    @MainActor static func entered(_ id: String) {
        let ctx = AppState.container.mainContext
        let recent = Store.all(Workout.self, ctx).filter { $0.end != nil }.max { $0.start < $1.start }
        if id.hasPrefix("gym:") {
            let name = String(id.dropFirst(4))
            UserDefaults.standard.set(name, forKey: Prefs.gym)
            guard AppState.active == nil, (recent?.end).map({ Date.now.timeIntervalSince($0) > 3 * 3600 }) ?? true else { return }
            notify("gym", "You're at \(name)", "Lifta switched to \(name) and its machine weights.")
        } else if id == "home", let w = recent, let end = w.end, Date.now.timeIntervalSince(end) < 5 * 3600, w.pump.isEmpty {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["checkin"])
            notify("home-checkin", "You're home. How was the pump?", "Rate today's pump and add your weight and photos.", checkIn: true)
        }
    }

    static func notify(_ id: String, _ title: String, _ body: String, checkIn: Bool = false, after: TimeInterval? = nil) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        if checkIn { c.userInfo = ["checkin": true] }
        let trigger = after.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
    }

    static var homeSet: Bool { UserDefaults.standard.object(forKey: Prefs.homeLat) != nil }
}

// MARK: - Apple Health

enum HealthSync {
    static let store = HKHealthStore()
    static var enabled: Bool { UserDefaults.standard.bool(forKey: Prefs.health) && HKHealthStore.isHealthDataAvailable() }
    private static let sentWorkoutsKey = "health.sentWorkouts", sentWeightsKey = "health.sentWeights", sentFatKey = "health.sentBodyFat"

    /// Returns an error message, or nil when access was granted.
    static func authorize() async -> String? {
        guard HKHealthStore.isHealthDataAvailable() else { return "Apple Health isn't available on this device." }
        do {
            try await store.requestAuthorization(toShare: shareTypes, read: Vitals.readTypes)
            return nil
        } catch {
            print("HealthSync: authorization failed: \(error)")
            // Only a missing entitlement is the install's fault; a timeout or a closed sheet can just be tried again.
            guard error.localizedDescription.localizedCaseInsensitiveContains("entitlement") else {
                return "Apple Health didn't connect (\(error.localizedDescription)). Try again."
            }
            return "This install can't use Apple Health (\(error.localizedDescription)). Install the Lifta-health build from SideStore to enable it."
        }
    }

    /// Strength training burns about 5 METs: 5 kcal per kg per hour.
    static func calories(minutes: Int, pounds: Double) -> Double { 5 * pounds * 0.4536 * Double(minutes) / 60 }

    private static func sent(_ key: String) -> Set<Int> { Set(UserDefaults.standard.array(forKey: key) as? [Int] ?? []) }
    private static func markSent(_ key: String, _ id: Int) {
        var s = sent(key)
        s.insert(id)
        UserDefaults.standard.set(Array(s), forKey: key)
    }

    /// Workouts and weigh-ins that came from another app are usually in Health already; don't send them twice.
    static func skip(workouts: [Date] = [], weights: [Date] = []) {
        for (key, dates) in [(sentWorkoutsKey, workouts), (sentWeightsKey, weights)] where !dates.isEmpty {
            UserDefaults.standard.set(Array(sent(key).union(dates.map { Int($0.timeIntervalSince1970) })), forKey: key)
        }
    }

    /// Weigh-ins Health has (smart scales, other apps) for days Lifta has none. Returns a message.
    @MainActor static func importWeights(_ ctx: ModelContext) async -> String {
        if let err = await authorize() { return err }
        do {
            let d = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.bodyMass))], sortDescriptors: [SortDescriptor(\.startDate)])
            let cal = Calendar.current
            var days = Set(Store.all(BodyLog.self, ctx).filter { $0.weight != nil }.map { cal.startOfDay(for: $0.date) })
            var added: [Date] = []
            for s in try await d.result(for: store) where days.insert(cal.startOfDay(for: s.startDate)).inserted {
                let l = BodyLog(weight: (s.quantity.doubleValue(for: .pound()) * 10).rounded() / 10, photo: nil)
                l.date = s.startDate
                ctx.insert(l)
                added.append(s.startDate)
            }
            skip(weights: added)
            try ctx.save()
            return added.isEmpty ? "No new weigh-ins in Apple Health. If there should be some, check that Lifta may read your weight there."
                                 : "Added \(added.count) weigh-ins from Apple Health."
        } catch {
            print("HealthSync: weight import failed: \(error)")
            return "Couldn't read Apple Health: \(error.localizedDescription)"
        }
    }

    @MainActor private static var running = false
    @MainActor private static var again = false
    static let shareTypes: Set<HKSampleType> = [HKObjectType.workoutType(), HKQuantityType(.bodyMass), HKQuantityType(.activeEnergyBurned),
                                                HKQuantityType(.bodyFatPercentage)]
    static func allowed(_ t: HKObjectType) -> Bool { store.authorizationStatus(for: t) == .sharingAuthorized }

    /// Sends every finished workout, weigh-in and body-fat number Health doesn't have yet, one at a time. Safe to call often.
    @MainActor static func syncAll(_ ctx: ModelContext) {
        guard enabled else { return }
        guard !running else { again = true; return } // finish the current batch, then pick this up
        let logs = Store.all(BodyLog.self, ctx).filter { $0.weight != nil }.sorted { $0.date < $1.date }
        var jobs: [(key: String, id: Int, run: () async throws -> Void)] = []
        let doneW = sent(sentWorkoutsKey)
        for w in Store.all(Workout.self, ctx) where w.end != nil && w.doneSets > 0 {
            let id = Int(w.start.timeIntervalSince1970)
            guard !doneW.contains(id) else { continue }
            let first = w.allSets.compactMap(\.doneAt).min() ?? w.start
            let last = max(w.allSets.compactMap(\.doneAt).max() ?? w.end ?? first, first.addingTimeInterval(60))
            let lbs = logs.last { $0.date <= last }?.weight ?? logs.first?.weight ?? 170
            let name = w.name, sets = w.doneSets, kcal = calories(minutes: w.minutes, pounds: lbs)
            jobs.append((sentWorkoutsKey, id, { try await saveWorkout(name, from: first, to: last, sets: sets, kcal: kcal) }))
        }
        let doneLbs = sent(sentWeightsKey)
        for l in logs {
            let id = Int(l.date.timeIntervalSince1970)
            guard !doneLbs.contains(id), let lbs = l.weight else { continue }
            let s = HKQuantitySample(type: HKQuantityType(.bodyMass), quantity: HKQuantity(unit: .pound(), doubleValue: lbs), start: l.date, end: l.date)
            jobs.append((sentWeightsKey, id, { try await store.save(s) }))
        }
        let fat = UserDefaults.standard.double(forKey: Prefs.bodyFat)
        if fat > 0, UserDefaults.standard.double(forKey: sentFatKey) != fat, allowed(HKQuantityType(.bodyFatPercentage)) {
            let s = HKQuantitySample(type: HKQuantityType(.bodyFatPercentage), quantity: HKQuantity(unit: .percent(), doubleValue: fat / 100), start: .now, end: .now)
            jobs.append((sentFatKey, 0, { try await store.save(s); UserDefaults.standard.set(fat, forKey: sentFatKey) }))
        }
        guard !jobs.isEmpty else { return }
        running = true
        Task { @MainActor in
            // People who turned Health on before calories and body fat were added get asked for those once.
            do { try await store.requestAuthorization(toShare: shareTypes, read: Vitals.readTypes) } catch { print("HealthSync: re-authorize failed: \(error)") }
            for j in jobs {
                do {
                    try await j.run()
                    if j.key != sentFatKey { markSent(j.key, j.id) }
                } catch { print("HealthSync: \(j.key) \(j.id) failed: \(error)") }
            }
            running = false
            if again { again = false; syncAll(ctx) }
        }
    }

    private static func saveWorkout(_ name: String, from start: Date, to end: Date, sets: Int, kcal: Double) async throws {
        let config = HKWorkoutConfiguration()
        config.activityType = .traditionalStrengthTraining
        config.locationType = .indoor
        let b = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
        try await b.beginCollection(at: start)
        if allowed(HKQuantityType(.activeEnergyBurned)) {
            let energy = HKQuantitySample(type: HKQuantityType(.activeEnergyBurned), quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal),
                                          start: start, end: end)
            try await b.addSamples([energy])
        }
        try await b.addMetadata([HKMetadataKeyIndoorWorkout: true, "LiftaWorkout": name, "LiftaSets": sets])
        try await b.endCollection(at: end)
        _ = try await b.finishWorkout()
    }
}

// MARK: - Live Activity

@MainActor enum LiveRest {
    static func sync(_ w: Workout?, timer: RestTimer) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let acts = Activity<RestAttributes>.activities
        guard let w else {
            for a in acts { Task { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let e = w.currentEntry
        let detail: String
        if let e, let s = e.currentSet {
            let n = (e.sortedSets.firstIndex { $0 === s } ?? 0) + 1
            detail = "Set \(n) of \(e.sets.count) · \(fmtWeight(s.weight)) × \(s.reps)"
        } else { detail = "All sets done" }
        let state = RestAttributes.ContentState(restStart: timer.start, restEnd: timer.start?.addingTimeInterval(Double(timer.target)),
                                                exercise: e?.exerciseName ?? w.name, detail: detail, done: w.doneSets, total: w.totalSets)
        let content = ActivityContent(state: state, staleDate: nil)
        if let a = acts.first {
            Task { await a.update(content) }
        } else {
            do { _ = try Activity.request(attributes: RestAttributes(workout: w.name), content: content) }
            catch { print("LiveRest: couldn't start Live Activity: \(error)") }
        }
    }
}

// MARK: - Home Screen widget

@MainActor enum WidgetSync {
    private static var last: WidgetData?

    /// Cheap to call often: the widget only reloads when something it shows changed.
    static func push(_ ctx: ModelContext) {
        guard WidgetData.file != nil else { return } // this install has no App Group; the widget shows its plain version
        let workouts = Store.all(Workout.self, ctx), plans = Store.all(Plan.self, ctx).sorted { $0.created < $1.created }
        let finished = workouts.filter { $0.end != nil }.sorted { $0.start > $1.start }
        let active = workouts.first { $0.end == nil }
        let tired = RecoveryData.states(finished, soreness: Store.all(Soreness.self, ctx)).filter { !$0.isReady }
        let data = WidgetData(next: Store.nextPlan(plans: plans, finished: finished)?.name, active: active?.name,
                              done: active?.doneSets ?? 0, total: active?.totalSets ?? 0,
                              streak: Streak.weeks(finished.map(\.start), freezes: true),
                              days: finished.map(\.start).filter { $0.timeIntervalSinceNow > -8 * 86_400 },
                              target: min(max(plans.count, 3), 6), recovering: tired.map { .init(name: $0.muscle, readyAt: $0.readyAt) })
        guard data != last else { return }
        do {
            try data.save()
            last = data
            WidgetCenter.shared.reloadAllTimelines()
        } catch { print("WidgetSync: couldn't save: \(error)") }
    }
}

// MARK: - Siri

@MainActor enum SiriLog {
    static func log(weight: Double?, reps: Int?) -> String {
        let ctx = AppState.container.mainContext
        guard let w = AppState.active else { return "You don't have a workout going." }
        guard let e = w.currentEntry, let s = e.currentSet else { return "Every set in \(w.name) is already logged." }
        if let weight { s.weight = weight }
        if let reps { s.reps = reps }
        _ = Store.toggle(s, in: e, workout: w, timer: AppState.timer, ctx)
        try? ctx.save()
        let rest = AppState.timer.isRunning ? " Rest \(fmtTime(AppState.timer.target))." : ""
        return "Logged \(fmtWeight(s.weight)) for \(s.reps) on \(e.exerciseName).\(rest)"
    }
}

struct LogSetIntent: AppIntent {
    static var title: LocalizedStringResource = "Log a set"
    static var description = IntentDescription("Logs the weight and reps of your current set in Lifta.")
    @Parameter(title: "Weight", description: "Pounds", requestValueDialog: "What weight?") var weight: Double
    @Parameter(title: "Reps", requestValueDialog: "How many reps?") var reps: Int

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(SiriLog.log(weight: weight, reps: reps))")
    }
}

struct CompleteSetIntent: AppIntent {
    static var title: LocalizedStringResource = "Complete set"
    static var description = IntentDescription("Logs your current set with the weight and reps already filled in.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(SiriLog.log(weight: nil, reps: nil))")
    }
}

struct LiftLogShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LogSetIntent(), phrases: ["Log a set in \(.applicationName)", "Log my set in \(.applicationName)"],
                    shortTitle: "Log a set", systemImageName: "dumbbell")
        AppShortcut(intent: CompleteSetIntent(), phrases: ["Complete set in \(.applicationName)", "Done with my set in \(.applicationName)"],
                    shortTitle: "Complete set", systemImageName: "checkmark.circle")
    }
}

// MARK: - Backup

enum Backup {
    struct SetRow: Codable { let order: Int, weight: Double, reps: Int, rir: Int, kind: String, done: Bool, doneAt: Date?, rest: Int? }
    struct ExerciseRow: Codable { let name: String, muscle: String, equipment: String, sets: [SetRow] }
    struct WorkoutRow: Codable { let name: String, start: Date, end: Date?, gym: String, plan: String?, pump: [String: Int], exercises: [ExerciseRow] }
    struct BodyRow: Codable { let date: Date, weight: Double?, tag: String, hasPhoto: Bool }
    struct MeasureRow: Codable { let date: Date, name: String, value: Double }
    struct PlanRow: Codable { let name: String, items: [String] }
    struct File: Codable { let exported: Date, workouts: [WorkoutRow], body: [BodyRow], measurements: [MeasureRow], plans: [PlanRow], customExercises: [String] }

    /// One workout as a backup row; `sets` gives each exercise's sets, nil leaves the exercise out.
    @MainActor static func row(_ w: Workout, pump: [String: Int], sets: (WorkoutExercise) -> [SetRow]?) -> WorkoutRow {
        WorkoutRow(name: w.name, start: w.start, end: w.end, gym: w.gymName, plan: w.planName, pump: pump,
                   exercises: w.sortedEntries.compactMap { e in
                       sets(e).map { ExerciseRow(name: e.exerciseName, muscle: e.muscle, equipment: e.equipment, sets: $0) }
                   })
    }

    /// Writes everything except photo pixels to a JSON file and returns its URL.
    @MainActor static func write(_ ctx: ModelContext) throws -> URL {
        let f = File(
            exported: .now,
            workouts: Store.all(Workout.self, ctx).sorted { $0.start < $1.start }.map { w in
                row(w, pump: w.pump) { e in
                    e.sortedSets.map { SetRow(order: $0.order, weight: $0.weight, reps: $0.reps, rir: $0.rir, kind: $0.kind, done: $0.done, doneAt: $0.doneAt, rest: $0.restTaken) }
                }
            },
            body: Store.all(BodyLog.self, ctx).sorted { $0.date < $1.date }.map { BodyRow(date: $0.date, weight: $0.weight, tag: $0.tag, hasPhoto: $0.hasPhoto) },
            measurements: Store.all(Measurement.self, ctx).sorted { $0.date < $1.date }.map { MeasureRow(date: $0.date, name: $0.name, value: $0.value) },
            plans: Store.all(Plan.self, ctx).map { p in PlanRow(name: p.name, items: p.sortedItems.map { "\($0.exerciseName) × \($0.sets)" }) },
            customExercises: Store.all(Exercise.self, ctx).filter(\.isCustom).map(\.name))
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Lifta-backup-\(Date.now.formatted(.iso8601.year().month().day())).json")
        try enc.encode(f).write(to: url)
        return url
    }

    /// Adds what's in a backup file and isn't on this phone yet. Never deletes or overwrites. Returns a summary.
    @MainActor static func restore(_ url: URL, _ ctx: ModelContext) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try merge(dec.decode(File.self, from: Data(contentsOf: url)), ctx)
    }

    /// The same for data already in memory. Other apps' weigh-ins often have no time, so those go in `oneWeightPerDay`.
    @MainActor static func merge(_ f: File, oneWeightPerDay: Bool = false, _ ctx: ModelContext) throws -> String {
        func key(_ d: Date) -> Int { Int(d.timeIntervalSince1970.rounded()) }

        var lib = Store.library(ctx)
        let pattern = ["Chest": "bench", "Back": "pull", "Shoulders": "raise", "Quads": "squat", "Hamstrings": "hinge", "Triceps": "push", "Biceps": "curl"]
        let haveWorkouts = Set(Store.all(Workout.self, ctx).map { key($0.start) })
        var workouts = 0
        for w in f.workouts where !haveWorkouts.contains(key(w.start)) {
            let wk = Workout(name: w.name, gymName: w.gym, planName: w.plan)
            wk.start = w.start
            wk.end = w.end
            wk.pump = w.pump
            ctx.insert(wk)
            for (i, e) in w.exercises.enumerated() {
                let ex: Exercise
                if let have = lib[e.name] { ex = have } else {
                    ex = Exercise(e.name, e.muscle, e.equipment, rest: 90, compound: false, pattern: pattern[e.muscle] ?? "curl")
                    ex.isCustom = true
                    ctx.insert(ex)
                    lib[e.name] = ex
                }
                let we = WorkoutExercise(ex, order: i)
                ctx.insert(we)
                wk.entries.append(we)
                for s in e.sets {
                    let l = SetLog(order: s.order, weight: s.weight, reps: s.reps, rir: s.rir)
                    l.kind = s.kind
                    l.done = s.done
                    l.doneAt = s.doneAt
                    l.restTaken = s.rest
                    ctx.insert(l)
                    we.sets.append(l)
                }
            }
            workouts += 1
        }

        func slot(_ d: Date) -> Int { key(oneWeightPerDay ? Calendar.current.startOfDay(for: d) : d) }
        var haveWeights = Set(Store.all(BodyLog.self, ctx).filter { $0.weight != nil }.map { slot($0.date) })
        var weights = 0
        for b in f.body where b.weight != nil && haveWeights.insert(slot(b.date)).inserted {
            let l = BodyLog(weight: b.weight, photo: nil, tag: b.tag)
            l.date = b.date
            ctx.insert(l)
            weights += 1
        }

        let haveMeasures = Set(Store.all(Measurement.self, ctx).map { "\($0.name)\(key($0.date))" })
        var measures = 0
        for m in f.measurements where !haveMeasures.contains("\(m.name)\(key(m.date))") {
            ctx.insert(Measurement(name: m.name, value: m.value, date: m.date))
            measures += 1
        }

        let havePlans = Set(Store.all(Plan.self, ctx).map(\.name))
        var plans = 0
        for p in f.plans where !havePlans.contains(p.name) {
            let plan = Plan(name: p.name, isCustom: true)
            ctx.insert(plan)
            for (i, item) in p.items.enumerated() {
                let parts = item.components(separatedBy: " × ")
                plan.items.append(PlanItem(exerciseName: parts[0], sets: Int(parts.last ?? "") ?? 3, order: i))
            }
            plans += 1
        }
        try ctx.save()
        return "Added \(workouts) workouts, \(weights) weigh-ins, \(measures) measurements and \(plans) plans. Anything already on this phone was skipped."
    }
}
