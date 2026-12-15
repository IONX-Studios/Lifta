import Charts
import HealthKit
import SwiftData
import SwiftUI

// Everything an Apple Watch (or any app) writes to Apple Health: live during a workout, afterwards on its summary, and
// as a daily overview. Read from Health on the iPhone, so it works without the Lifta watch app.

/// One thing Health tracks. `total` kinds add up over the day; the rest show the latest reading.
enum Vital: String, CaseIterable, Identifiable {
    case heartRate, steps, energy, exercise, distance, flights, stand, daylight
    case restingHR, walkingHR, hrv, recovery, vo2, oxygen, breathing, wristTemp
    var id: String { rawValue }

    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    /// Title, icon, Health type, unit, what the unit is called, adds up over a day.
    private var spec: (title: String, icon: String, type: HKQuantityTypeIdentifier, unit: HKUnit, label: String, total: Bool) {
        switch self {
        case .heartRate: return ("Heart rate", "heart.fill", .heartRate, Self.bpm, "bpm", false)
        case .steps: return ("Steps", "figure.walk", .stepCount, .count(), "steps", true)
        case .energy: return ("Active energy", "flame.fill", .activeEnergyBurned, .kilocalorie(), "kcal", true)
        case .exercise: return ("Exercise", "figure.run", .appleExerciseTime, .minute(), "min", true)
        case .distance: return ("Distance", "map", .distanceWalkingRunning, .mile(), "mi", true)
        case .flights: return ("Flights climbed", "figure.stairs", .flightsClimbed, .count(), "floors", true)
        case .stand: return ("Standing", "figure.stand", .appleStandTime, .minute(), "min", true)
        case .daylight: return ("Daylight", "sun.max", .timeInDaylight, .minute(), "min", true)
        case .restingHR: return ("Resting heart rate", "bed.double", .restingHeartRate, Self.bpm, "bpm", false)
        case .walkingHR: return ("Walking heart rate", "figure.walk.motion", .walkingHeartRateAverage, Self.bpm, "bpm", false)
        case .hrv: return ("Heart rate variability", "waveform.path.ecg", .heartRateVariabilitySDNN, .secondUnit(with: .milli), "ms", false)
        case .recovery: return ("Cardio recovery", "arrow.down.heart", .heartRateRecoveryOneMinute, Self.bpm, "bpm", false)
        case .vo2: return ("Cardio fitness", "lungs", .vo2Max, HKUnit(from: "ml/kg*min"), "VO₂ max", false)
        case .oxygen: return ("Blood oxygen", "drop", .oxygenSaturation, .percent(), "%", false)
        case .breathing: return ("Respiratory rate", "wind", .respiratoryRate, Self.bpm, "breaths/min", false)
        case .wristTemp: return ("Wrist temperature", "thermometer.medium", .appleSleepingWristTemperature, .degreeFahrenheit(), "°F", false)
        }
    }

    var title: String { spec.title }
    var icon: String { spec.icon }
    var label: String { spec.label }
    var isTotal: Bool { spec.total }
    var type: HKQuantityType { HKQuantityType(spec.type) }

    func value(_ q: HKQuantity) -> Double { q.doubleValue(for: spec.unit) * (self == .oxygen ? 100 : 1) }

    func text(_ v: Double) -> String {
        switch self {
        case .distance, .vo2, .wristTemp, .breathing: return String(format: "%.1f", v)
        default: return Int(v.rounded()).formatted()
        }
    }
}

/// Heart rate and totals between two times.
struct WorkoutVitals: Equatable {
    var heart: [Point] = []
    var energy = 0.0, steps = 0.0, miles = 0.0
    var average: Int? { heart.isEmpty ? nil : Int((heart.map(\.value).reduce(0, +) / Double(heart.count)).rounded()) }
    var peak: Int? { heart.map(\.value).max().map { Int($0.rounded()) } }
    var isEmpty: Bool { heart.isEmpty && energy < 1 && steps < 1 }
}

enum Vitals {
    static let sleep = HKCategoryType(.sleepAnalysis)
    static let readTypes: Set<HKObjectType> = Set(Vital.allCases.map { $0.type as HKObjectType }).union([sleep, HKQuantityType(.bodyMass)])

    /// Runs a Health query; "no data" is normal and returns nil, anything else is logged.
    private static func quiet<T>(_ what: String, _ run: () async throws -> T?) async -> T? {
        do { return try await run() } catch {
            if (error as? HKError)?.code != .errorNoData { print("Vitals: \(what) failed: \(error)") }
            return nil
        }
    }

    static func total(_ v: Vital, from: Date, to: Date? = nil, others: Bool = false) async -> Double? {
        var parts = [HKQuery.predicateForSamples(withStart: from, end: to, options: .strictStartDate)]
        // Lifta's own calorie estimate doesn't count as something your watch measured.
        if others { parts.append(NSCompoundPredicate(notPredicateWithSubpredicate: HKQuery.predicateForObjects(from: HKSource.default()))) }
        let p = NSCompoundPredicate(andPredicateWithSubpredicates: parts)
        return await quiet(v.title) {
            let d = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: v.type, predicate: p), options: .cumulativeSum)
            return try await d.result(for: HealthSync.store)?.sumQuantity().map(v.value)
        }
    }

    static func latest(_ v: Vital) async -> Point? {
        await quiet(v.title) {
            let d = HKSampleQueryDescriptor(predicates: [.quantitySample(type: v.type)], sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
            return try await d.result(for: HealthSync.store).first.map { Point(date: $0.endDate, value: v.value($0.quantity)) }
        }
    }

    static func workout(from: Date, to: Date? = nil) async -> WorkoutVitals {
        var out = WorkoutVitals()
        let p = HKQuery.predicateForSamples(withStart: from, end: to, options: .strictStartDate)
        out.heart = await quiet("Workout heart rate") {
            let d = HKSampleQueryDescriptor(predicates: [.quantitySample(type: Vital.heartRate.type, predicate: p)], sortDescriptors: [SortDescriptor(\.startDate)])
            return try await d.result(for: HealthSync.store).map { Point(date: $0.startDate, value: Vital.heartRate.value($0.quantity)) }
        } ?? []
        out.energy = await total(.energy, from: from, to: to, others: true) ?? 0
        out.steps = await total(.steps, from: from, to: to) ?? 0
        out.miles = await total(.distance, from: from, to: to) ?? 0
        return out
    }

    /// One value per day for the last two weeks: totals, or the day's average.
    static func days(_ v: Vital, count: Int = 14) async -> [Point] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        guard let start = cal.date(byAdding: .day, value: 1 - count, to: today) else { return [] }
        return await quiet("\(v.title) history") {
            let d = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(type: v.type, predicate: HKQuery.predicateForSamples(withStart: start, end: nil)),
                options: v.isTotal ? .cumulativeSum : .discreteAverage, anchorDate: start, intervalComponents: DateComponents(day: 1))
            let stats = try await d.result(for: HealthSync.store)
            var out: [Point] = []
            stats.enumerateStatistics(from: start, to: .now) { s, _ in
                if let q = v.isTotal ? s.sumQuantity() : s.averageQuantity() { out.append(Point(date: s.startDate, value: v.value(q))) }
            }
            return out
        } ?? []
    }

    /// Hours asleep since 6 PM yesterday. Overlapping stages from two sources count once.
    static func sleepHours() async -> Double? {
        let cal = Calendar.current
        let from = cal.startOfDay(for: .now).addingTimeInterval(-6 * 3600)
        return await quiet("Sleep") {
            let p = HKQuery.predicateForSamples(withStart: from, end: nil)
            let d = HKSampleQueryDescriptor(predicates: [.categorySample(type: sleep, predicate: p)], sortDescriptors: [SortDescriptor(\.startDate)])
            let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
            let spans = try await d.result(for: HealthSync.store).filter { asleep.contains($0.value) }.map { ($0.startDate, $0.endDate) }
            let h = covered(spans) / 3600
            return h > 0 ? h : nil
        }
    }

    /// How old a reading is: the watch syncs in bursts, so the newest one can be a while back.
    static func age(_ d: Date, now: Date = .now) -> String {
        let min = Int(now.timeIntervalSince(d) / 60)
        if min < 1 { return "just now" }
        if min < 60 { return "\(min) min ago" }
        return min < 1440 ? "\(min / 60) h ago" : "\(min / 1440) d ago"
    }

    /// Today's total for adding-up kinds, else the latest reading and when it was taken.
    static func current(_ v: Vital) async -> Point? {
        guard v.isTotal else { return await latest(v) }
        return await total(v, from: Calendar.current.startOfDay(for: .now)).map { Point(date: .now, value: $0) }
    }

    /// Seconds covered by spans sorted by start, counting overlaps once.
    static func covered(_ spans: [(Date, Date)]) -> TimeInterval {
        var sum = 0.0, end = Date.distantPast
        for (a, b) in spans where b > end {
            sum += b.timeIntervalSince(max(a, end))
            end = b
        }
        return sum
    }
}

/// Live numbers sent straight from the Lifta watch app, when it's installed.
@MainActor @Observable final class WatchVitals {
    static let shared = WatchVitals()
    private(set) var bpm = 0.0
    private(set) var energy = 0.0
    private(set) var at = Date.distantPast
    func update(bpm: Double, energy: Double) { self.bpm = bpm; self.energy = energy; at = .now }
    var isFresh: Bool { Date.now.timeIntervalSince(at) < 60 }
}

/// Top of a running workout: heart rate, calories, steps and distance so far.
struct LiveVitalsRow: View {
    let workout: Workout
    @AppStorage(Prefs.health) private var health = false
    @State private var vitals: WorkoutVitals?
    @State private var watch = WatchVitals.shared

    var body: some View {
        if health {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    item("heart.fill", bpm.map { "\(Int($0.rounded()))" } ?? "—", "bpm", .red)
                    item("flame.fill", "\(Int(max(vitals?.energy ?? 0, watch.isFresh ? watch.energy : 0).rounded()))", "kcal", .orange)
                    item("figure.walk", Int((vitals?.steps ?? 0).rounded()).formatted(), "steps", .green)
                    item("map", String(format: "%.2f", vitals?.miles ?? 0), "mi", .blue)
                }
                if let note { Text(note).font(.caption2).foregroundStyle(.secondary) }
            }
            // ponytail: polls Health every 5 s while this row is on screen; switch to an anchored query if battery use shows up.
            .task(id: workout.start) {
                while !Task.isCancelled {
                    vitals = await Vitals.workout(from: workout.start)
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
    }

    private var last: Point? { vitals?.heart.last }
    private var bpm: Double? { watch.isFresh && watch.bpm > 0 ? watch.bpm : last?.value }

    private var note: String? {
        guard vitals != nil, !(watch.isFresh && watch.bpm > 0) else { return nil }
        guard let last else { return "For live heart rate, start Strength Training in the Workout app on your Apple Watch." }
        let stale = Date.now.timeIntervalSince(last.date) > 120
        return "Heart rate from \(Vitals.age(last.date))." + (stale ? " A workout running on your watch keeps it live." : "")
    }

    private func item(_ icon: String, _ value: String, _ unit: String, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.caption).foregroundStyle(tint)
            Text(value).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 8)
        .background(Color.chip, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore).accessibilityLabel("\(value) \(unit)")
    }
}

/// On a finished workout: the heart-rate line and what you burned.
struct WorkoutVitalsSection: View {
    let vitals: WorkoutVitals

    var body: some View {
        let v = vitals
        Section("Heart rate and activity") {
            if v.heart.count > 1 {
                Chart(v.heart) { p in
                    LineMark(x: .value("Time", p.date), y: .value("bpm", p.value)).foregroundStyle(.red)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 140)
                .accessibilityLabel("Heart rate, average \(v.average ?? 0), peak \(v.peak ?? 0)")
            }
            if let a = v.average, let m = v.peak { LabeledContent("Heart rate", value: "avg \(a) · peak \(m) bpm") }
            if v.energy >= 1 { LabeledContent("Active energy", value: "\(Int(v.energy.rounded())) kcal") }
            if v.steps >= 1 { LabeledContent("Steps", value: Int(v.steps.rounded()).formatted()) }
            if v.miles >= 0.01 { LabeledContent("Distance", value: String(format: "%.2f mi", v.miles)) }
        }
    }
}

/// Home: today at a glance. Tap for everything.
struct HealthCard: View {
    @AppStorage(Prefs.health) private var health = false
    @Environment(\.modelContext) private var ctx
    @Environment(\.scenePhase) private var phase
    @State private var today: [Vital: Point] = [:]
    @State private var problem: String?
    @State private var showAll = false

    private static let shown: [Vital] = [.heartRate, .steps, .energy, .exercise]

    var body: some View {
        Group {
            if health {
                Button { showAll = true } label: {
                    HStack(spacing: 8) {
                        ForEach(Self.shown) { v in
                            VStack(alignment: .leading, spacing: 2) {
                                Image(systemName: v.icon).font(.caption).foregroundStyle(Color.accent)
                                Text(today[v].map { v.text($0.value) } ?? "—").font(.headline.monospacedDigit()).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.6)
                                Text(v.isTotal ? v.label : today[v].map { "\(v.label) \(Vitals.age($0.date))" } ?? v.label)
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .card()
                }
                .buttonStyle(.plain)
                .task(id: phase) { if phase == .active { await load() } }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("See your heart rate, steps, calories, sleep and more here, live while you lift.").font(.subheadline)
                    if let problem { Text(problem).font(.caption).foregroundStyle(.orange) }
                    Button("Connect Apple Health") {
                        Task {
                            problem = await HealthSync.authorize()
                            if problem == nil { health = true; HealthSync.syncAll(ctx) }
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 40))
                    Text("Works with Apple Watch and anything else that writes to Health. Lifta also saves your workouts and weigh-ins there.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .card()
            }
        }
        .sheet(isPresented: $showAll) { HealthOverview() }
    }

    private func load() async {
        // Asks only if something new was added since you connected; otherwise returns at once.
        if let err = await HealthSync.authorize() { print("HealthCard: \(err)"); return }
        for v in Self.shown { today[v] = await Vitals.current(v) }
    }
}

/// Every Health number Lifta can read, with two weeks of history for the one you tap.
struct HealthOverview: View {
    @Environment(\.dismiss) private var dismiss
    @State private var now: [Vital: Point] = [:]
    @State private var sleep: Double?
    @State private var picked = Vital.steps
    @State private var history: [Point] = []
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(picked.title) · last 14 days").font(.headline)
                        if history.isEmpty {
                            Text("No readings yet.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 150)
                        } else {
                            Chart(history) { p in
                                if picked.isTotal {
                                    BarMark(x: .value("Day", p.date, unit: .day), y: .value(picked.label, p.value)).foregroundStyle(Color.accent)
                                } else {
                                    LineMark(x: .value("Day", p.date, unit: .day), y: .value(picked.label, p.value)).foregroundStyle(Color.accent)
                                    PointMark(x: .value("Day", p.date, unit: .day), y: .value(picked.label, p.value)).foregroundStyle(Color.accent)
                                }
                            }
                            .chartYScale(domain: .automatic(includesZero: picked.isTotal))
                            .frame(height: 150)
                        }
                    }
                    .card()
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        if let sleep { tile("Sleep", "moon.zzz.fill", String(format: "%d h %02d m", Int(sleep), Int(sleep * 60) % 60), "last night", on: false) }
                        ForEach(Vital.allCases.filter { now[$0] != nil }) { v in
                            Button { picked = v } label: {
                                tile(v.title, v.icon, v.text(now[v]?.value ?? 0), "\(v.label) \(v.isTotal ? "today" : "· " + Vitals.age(now[v]?.date ?? .now))", on: picked == v)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if loaded && now.isEmpty {
                        Text("Health has nothing to show. If you have data there, allow Lifta in the Health app › your profile › Apps.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .themedScreen()
            .navigationTitle("Health")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                for v in Vital.allCases { now[v] = await Vitals.current(v) }
                sleep = await Vitals.sleepHours()
                loaded = true
            }
            .task(id: picked) { history = await Vitals.days(picked) }
        }
    }

    private func tile(_ title: String, _ icon: String, _ value: String, _ unit: String, on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.title3.bold().monospacedDigit())
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
        .card()
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(on ? Color.accent : .clear, lineWidth: 2))
    }
}
