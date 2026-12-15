import Foundation
import Observation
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
    /// Your own setup note ("seat 4, pin 7", tempo…), shown while you log.
    var note: String = ""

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
    /// Pinned workouts sit at the top of My workouts.
    var pinned: Bool = false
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
    /// Partner logged on this phone (their sets are PartnerSets on each entry).
    var partnerUID: String?
    /// Trained with someone (on this phone or a linked one); rests here run long, so they don't shape rest suggestions.
    var duo: Bool = false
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
    var currentEntry: WorkoutExercise? { current(done: { $0.sets.compactMap(\.doneAt) }, left: { $0.currentSet != nil }) }
    /// The same for the partner logged on this phone.
    var partnerEntry: WorkoutExercise? { current(done: { $0.partnerSets.compactMap(\.doneAt) }, left: { $0.partnerCurrent != nil }) }

    private func current(done: (WorkoutExercise) -> [Date], left: (WorkoutExercise) -> Bool) -> WorkoutExercise? {
        let list = sortedEntries
        func lastDone(_ e: WorkoutExercise) -> Date { done(e).max() ?? .distantPast }
        guard let last = list.max(by: { lastDone($0) < lastDone($1) }), lastDone(last) > .distantPast else {
            return list.first(where: left)
        }
        if last.superset != 0 {
            let group = list.filter { $0.superset == last.superset }
            if let i = group.firstIndex(where: { $0 === last }) {
                for k in 1...group.count where left(group[(i + k) % group.count]) { return group[(i + k) % group.count] }
            }
        }
        return left(last) ? last : list.first(where: left)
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
    @Relationship(deleteRule: .cascade, inverse: \PartnerSet.entry) var partnerSets: [PartnerSet] = []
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
    var sortedPartnerSets: [PartnerSet] { partnerSets.sorted { $0.order < $1.order } }
    var partnerCurrent: PartnerSet? { sortedPartnerSets.first { !$0.done } }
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
    /// A video of the set (a PR, say): file name in LiftVideo's folder.
    var video: String?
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

/// What the big set controls edit: your sets and a partner's.
protocol LoggableSet: AnyObject, Observable {
    var weight: Double { get set }
    var reps: Int { get set }
    var rir: Int { get set }
    var prevText: String { get }
}
extension SetLog: LoggableSet {}
extension PartnerSet: LoggableSet {}

/// Someone you train with. Guests live only on this phone; scanned ones carry their own Lifta profile id.
@Model final class Partner {
    var name: String
    var uid: String = UUID().uuidString
    /// Their Lifta profile id, from scanning the code on their phone.
    var linkedID: String?
    var created: Date = Date.now

    init(name: String, linkedID: String? = nil) {
        self.name = name
        self.linkedID = linkedID
    }
}

/// A partner's set, attached to the same exercise in your workout.
@Model final class PartnerSet {
    var partnerUID: String
    var exerciseName: String
    var order: Int
    var weight: Double
    var reps: Int
    var rir: Int
    var done: Bool = false
    var doneAt: Date?
    /// Seconds the partner rested before this set.
    var restTaken: Int?
    var prevText: String = "—"
    var uid: String = UUID().uuidString
    var entry: WorkoutExercise?

    init(partnerUID: String, exerciseName: String, order: Int, weight: Double, reps: Int, rir: Int, prevText: String = "—") {
        self.partnerUID = partnerUID
        self.exerciseName = exerciseName
        self.order = order
        self.weight = weight
        self.reps = reps
        self.rir = rir
        self.prevText = prevText
    }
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
    /// Set when `photo` is saved, so lists never have to load full photos to know one is there.
    var hasPhoto: Bool = false
    /// Small JPEG for grids (Thumbs.make). Older photos get one at launch.
    @Attribute(.externalStorage) var thumb: Data?
    /// Your note on this photo ("3 weeks off", "first cut week"…).
    var note: String = ""
    /// Hidden from your photos until you decide: "notYou" (someone else) or "notGym" (clothed, not a physique shot).
    var flag: String?
    /// PhotoCheck version this photo was last checked with (date, pose, tags, who).
    var checked: Int = 0
    /// Face fingerprint (archived VNFeaturePrintObservation) used to tell you from other people.
    @Attribute(.externalStorage) var facePrint: Data?
    /// Body shape from the pose read (PoseKNN.features), so your corrections can teach Lifta your poses.
    var poseFeatures: [Double] = []
    /// You picked this pose yourself: it's never changed automatically and teaches the others.
    var poseByHand: Bool = false

    var allTags: [String] { tags.isEmpty ? [tag] : tags }

    init(weight: Double?, photo: Data?, tag: String = "Front") {
        self.date = .now
        self.weight = weight
        self.photo = photo
        self.tag = tag
        self.hasPhoto = photo != nil
    }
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

/// How sore one muscle is after a workout. Level 0 = not sore any more (older rows use muscle "" for "nothing is sore").
@Model final class Soreness {
    var date: Date
    var muscle: String
    /// 0 recovered, 1 mild, 2 sore, 3 very sore.
    var level: Int
    var workoutStart: Date?

    init(muscle: String, level: Int, workoutStart: Date?) {
        self.date = .now
        self.muscle = muscle
        self.level = level
        self.workoutStart = workoutStart
    }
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
    static let profileID = "profileID"     // this phone's Lifta profile, shown as a QR code to partners
    static let profileName = "profileName"
    static let startMonth = "startMonth"   // estimated month you started lifting, 1–12; 0 = not set
    static let startYear = "startYear"     // estimated year you started lifting; 0 = not set
    static let firstOpened = "firstOpened" // seconds since 1970, when Lifta was first opened
    static let experience = "experience"   // "new" or "pro": how much the app explains
}

extension Array where Element == Gym {
    func current(_ name: String) -> Gym? { first { $0.name == name } ?? first { $0.isBase } ?? first }
    func named(_ name: String) -> Gym? { first { $0.name == name } }
}
