import Foundation
import SwiftData

@Model final class Gym {
    var name: String
    var isBase: Bool
    var lastUsed: Date?
    var equipment: [String]
    /// equipment → factor; see Calibration.
    var calibration: [String: Double]
    /// Your own machines: name → the equipment type it counts as (e.g. "Dual pulley cable" → "Cables").
    var machines: [String: String] = [:]
    var latitude: Double?
    var longitude: Double?

    init(name: String, isBase: Bool = false, equipment: [String] = Equipment.all, calibration: [String: Double] = [:]) {
        self.name = name
        self.isBase = isBase
        self.equipment = equipment
        self.calibration = calibration
    }

    func has(_ e: String) -> Bool { e.isEmpty || equipment.contains(e) || machines[e] != nil || machines.values.contains(e) }
    func factor(_ e: String) -> Double? { isBase || Equipment.free.contains(e) ? nil : calibration[e] }
}

@Model final class Exercise {
    @Attribute(.unique) var name: String
    var muscle: String
    var equipment: String
    var restSeconds: Int
    var isCompound: Bool
    var pattern: String
    var liked: Bool = false
    var isCustom: Bool = false
    /// "Always use X instead": plans and new workouts use this exercise in its place.
    var replacedBy: String?
    /// "Left" or "Right" when one side is weaker.
    var weakSide: String?

    init(_ name: String, _ muscle: String, _ equipment: String, rest: Int, compound: Bool, pattern: String) {
        self.name = name
        self.muscle = muscle
        self.equipment = equipment
        self.restSeconds = rest
        self.isCompound = compound
        self.pattern = pattern
    }
}

@Model final class Plan {
    var name: String
    var isCustom: Bool
    var created: Date
    @Relationship(deleteRule: .cascade, inverse: \PlanItem.plan) var items: [PlanItem] = []

    init(name: String, isCustom: Bool) {
        self.name = name
        self.isCustom = isCustom
        self.created = .now
    }

    var sortedItems: [PlanItem] { items.sorted { $0.order < $1.order } }
}

@Model final class PlanItem {
    var exerciseName: String
    var sets: Int
    var order: Int
    var weight: Double
    var plan: Plan?

    init(exerciseName: String, sets: Int, order: Int, weight: Double = 0) {
        self.exerciseName = exerciseName
        self.sets = sets
        self.order = order
        self.weight = weight
    }
}

@Model final class Workout {
    var name: String
    var start: Date
    var end: Date?
    var gymName: String
    var planName: String?
    var feedbackGiven: [String] = []
    /// Post-workout pump rating per muscle, 1–5.
    var pump: [String: Int] = [:]
    @Relationship(deleteRule: .cascade, inverse: \WorkoutExercise.workout) var entries: [WorkoutExercise] = []

    init(name: String, gymName: String, planName: String?) {
        self.name = name
        self.start = .now
        self.gymName = gymName
        self.planName = planName
    }

    var sortedEntries: [WorkoutExercise] { entries.sorted { $0.order < $1.order } }
    var allSets: [SetLog] { entries.flatMap(\.sets) }
    /// The exercise you're on: the next superset partner, else the one you last logged, else the first with sets left.
    var currentEntry: WorkoutExercise? {
        let list = sortedEntries
        func lastDone(_ e: WorkoutExercise) -> Date { e.sets.compactMap(\.doneAt).max() ?? .distantPast }
        guard let last = list.max(by: { lastDone($0) < lastDone($1) }), lastDone(last) > .distantPast else {
            return list.first { $0.currentSet != nil }
        }
        if last.superset != 0 {
            let group = list.filter { $0.superset == last.superset }
            if let i = group.firstIndex(where: { $0 === last }) {
                for k in 1...group.count where group[(i + k) % group.count].currentSet != nil { return group[(i + k) % group.count] }
            }
        }
        return last.currentSet != nil ? last : list.first { $0.currentSet != nil }
    }
    var minutes: Int { activeMinutes(allSets.compactMap(\.doneAt), start: start, end: end) }
    var doneSets: Int { allSets.filter(\.done).count }
    var totalSets: Int { allSets.filter { !$0.skipped }.count }
}

@Model final class WorkoutExercise {
    var exerciseName: String
    var muscle: String
    var equipment: String
    var isCompound: Bool
    var restSeconds: Int
    var order: Int
    var hint: String = ""
    var swappedFrom: String?
    /// Exercises sharing a non-zero group are a superset.
    var superset: Int = 0
    var uid: String = UUID().uuidString
    @Relationship(deleteRule: .cascade, inverse: \SetLog.entry) var sets: [SetLog] = []
    var workout: Workout?

    init(_ ex: Exercise, order: Int) {
        exerciseName = ex.name
        muscle = ex.muscle
        equipment = ex.equipment
        isCompound = ex.isCompound
        restSeconds = ex.restSeconds
        self.order = order
    }

    var sortedSets: [SetLog] { sets.sorted { $0.order < $1.order } }
    var currentSet: SetLog? { sortedSets.first { !$0.done && !$0.skipped } }
    var isComplete: Bool { !sets.isEmpty && currentSet == nil }
}

enum SetKind: String, CaseIterable, Identifiable {
    case regular = "R", warmup = "W", drop = "D", myorep = "M"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .regular: return "Regular"
        case .warmup: return "Warm-up"
        case .drop: return "Drop set"
        case .myorep: return "Myorep"
        }
    }
}

@Model final class SetLog {
    var order: Int
    var weight: Double
    var reps: Int
    var rir: Int
    var kind: String = SetKind.regular.rawValue
    var done: Bool = false
    var skipped: Bool = false
    var doneAt: Date?
    /// Seconds rested before this set.
    var restTaken: Int?
    var prevText: String
    var uid: String = UUID().uuidString
    var entry: WorkoutExercise?

    init(order: Int, weight: Double, reps: Int, rir: Int, prevText: String = "—") {
        self.order = order
        self.weight = weight
        self.reps = reps
        self.rir = rir
        self.prevText = prevText
    }

    var isHard: Bool { done && kind != SetKind.warmup.rawValue }
}

@Model final class BodyLog {
    var date: Date
    var weight: Double?
    @Attribute(.externalStorage) var photo: Data?
    /// Front, Side, Back, Chest, Arms, Shoulders, Legs
    var tag: String = "Front"
    /// Start time of the workout this photo belongs to, if any.
    var workoutStart: Date?
    /// Every pose/muscle the photo shows. Empty on older photos, which use `tag`.
    var tags: [String] = []
    var starred: Bool = false
    /// 0–1 pose/flex quality, used to pick the best-of set.
    var score: Double = 0
    /// Physique pose id (see PhysiquePose), when known.
    var pose: String?
    /// Photos-library item it came from, so a linked album isn't imported twice.
    var assetID: String?
    /// Imported automatically; tags are suggestions until you look at it.
    var needsReview: Bool = false

    var allTags: [String] { tags.isEmpty ? [tag] : tags }

    init(weight: Double?, photo: Data?, tag: String = "Front") {
        self.date = .now
        self.weight = weight
        self.photo = photo
        self.tag = tag
    }
}

enum PhotoTag {
    static let all = ["Front", "Side", "Back", "Chest", "Shoulders", "Biceps", "Triceps", "Arms", "Abs", "Legs"]
    /// Photo tag for a trained muscle.
    static func forMuscle(_ m: String) -> String { m == "Quads" || m == "Hamstrings" ? "Legs" : m }
}

/// Tape measurement in inches.
@Model final class Measurement {
    var date: Date
    var name: String
    var value: Double

    init(name: String, value: Double, date: Date = .now) {
        self.date = date
        self.name = name
        self.value = value
    }

    static let names = ["Neck", "Shoulders", "Chest", "Arms", "Waist", "Hips", "Thighs"]
}

@Model final class MuscleFeedback {
    var date: Date
    var muscle: String
    var joint: Int
    var sore: Int
    var pump: Int
    var volume: Int

    init(muscle: String, joint: Int, sore: Int, pump: Int, volume: Int) {
        self.date = .now
        self.muscle = muscle
        self.joint = joint
        self.sore = sore
        self.pump = pump
        self.volume = volume
    }
}

enum Prefs {
    static let goal = "goal"
    static let gym = "currentGym"
    static let height = "height"
    static let goalWeight = "goalWeight"
    static let onboarded = "onboarded"
    static let bodyFat = "bodyFat"
    static let homeLat = "homeLat"
    static let homeLon = "homeLon"
    static let health = "healthSync"
    static let mesoLength = "mesoLength"   // weeks per block incl. deload; 0 = off
    static let mesoStart = "mesoStart"     // seconds since 1970
    static let birthYear = "birthYear"
    static let sex = "sex"
    static let trainingYears = "trainingYears"   // 0 = count from the first logged workout
    static let photoBF = "photoBF"               // midpoint of the matched photo range
    static let photoBFSpread = "photoBFSpread"
    static let planMode = "planMode"
}

extension Array where Element == Gym {
    func current(_ name: String) -> Gym? { first { $0.name == name } ?? first { $0.isBase } ?? first }
    func named(_ name: String) -> Gym? { first { $0.name == name } }
}
