import Foundation

// Ranked: strength relative to bodyweight per muscle group, plus an overall rank. Free for everyone.
// Pure rules here (tested in LogicTests); the screen is RanksView.

enum RankTier: Int, CaseIterable, Comparable {
    case iron, bronze, silver, gold, platinum, diamond, champion, titan
    static func < (a: RankTier, b: RankTier) -> Bool { a.rawValue < b.rawValue }

    var name: String { String(describing: self).capitalized }
    /// Lower bound, as a fraction of the "advanced" standard for your sex and bodyweight.
    var floor: Double { [0, 0.40, 0.55, 0.70, 0.85, 1.00, 1.15, 1.30][rawValue] }
    /// RGB hex for the badge.
    var hex: UInt32 { [0x8B8F98, 0xD08A4E, 0xC9CED6, 0xF5C542, 0x5EEAD4, 0x7DB8FF, 0xC084FC, 0xFF6B4A][rawValue] }
}

struct Rank: Equatable {
    let tier: RankTier
    /// 3, 2 or 1 (1 is the top of the tier). Titan has none (0).
    let division: Int
    /// 0–1 progress to the next division.
    let progress: Double
    let score: Double

    var title: String { division == 0 ? tier.name : "\(tier.name) \(["", "I", "II", "III"][division])" }

    init(score: Double) {
        self.score = score
        let tier = RankTier.allCases.last { score >= $0.floor } ?? .iron
        self.tier = tier
        guard tier != .titan else { division = 0; progress = 1; return }
        let lo = tier.floor, hi = RankTier(rawValue: tier.rawValue + 1)!.floor
        let step = (hi - lo) / 3
        let into = max(0, score - lo) / step + 1e-9   // 0..<3 (nudged so 0.75 lands in division II, not 0.9999…)
        let d = min(Int(into), 2)
        division = 3 - d
        progress = min(max(into - Double(d), 0), 1)
    }

    /// Score needed for the next division (nil at Titan).
    static func nextScore(after r: Rank) -> Double? {
        guard r.tier != .titan else { return nil }
        let lo = r.tier.floor, hi = RankTier(rawValue: r.tier.rawValue + 1)!.floor
        return lo + (hi - lo) / 3 * Double(4 - r.division)
    }
}

enum RankGroup: String, CaseIterable, Identifiable {
    case chest = "Chest", back = "Back", shoulders = "Shoulders", arms = "Arms", legs = "Legs", core = "Core"
    var id: String { rawValue }
}

enum Ranking {
    /// A standard lift: its "advanced" strength (× bodyweight, men) and the exercises that count toward it.
    /// Each member's multiplier turns its estimated max into the standard lift's. Bodyweight members carry
    /// a `bodyweightShare`: the fraction of your bodyweight you move, added to any weight you log.
    struct Standard {
        let name: String
        let advanced: Double
        let lower: Bool
        let members: [String: Double]
    }

    static let bench = Standard(name: "Bench press", advanced: 1.5, lower: false, members: [
        "Barbell Bench Press": 1, "Dumbbell Bench Press": 2.5, "Incline Barbell Bench": 1.18, "Incline Dumbbell Press": 2.85,
        "Smith Incline Press": 1.1, "Machine Chest Press": 0.9, "Dumbbell Floor Press": 2.6, "Dips": 0.8, "Push-up": 1, "Knee Push-up": 1,
        "Incline Push-up": 1, "Decline Push-up": 1])
    static let row = Standard(name: "Row", advanced: 1.2, lower: false, members: [
        "Barbell Row": 1, "T-Bar Row": 1, "Chest-Supported Row": 2.2, "Seated Cable Row": 0.9, "Lat Pulldown": 1, "Dumbbell Row": 2.1,
        "Pull-up": 1, "Chin-up": 0.95, "Inverted Row": 1])
    static let press = Standard(name: "Overhead press", advanced: 0.9, lower: false, members: [
        "Overhead Press": 1, "Seated Dumbbell Press": 2.35, "Machine Shoulder Press": 0.85, "Arnold Press": 2.5, "Pike Push-up": 1])
    static let curl = Standard(name: "Curl", advanced: 0.7, lower: false, members: [
        "EZ Bar Curl": 1, "Preacher Curl": 1.15, "Hammer Curl": 2.2, "Incline Dumbbell Curl": 2.4, "Cable Curl": 1])
    static let closeGrip = Standard(name: "Close-grip bench", advanced: 1.2, lower: false, members: [
        "Close-Grip Bench": 1, "Skull Crusher": 2, "JM Press": 1.2, "Diamond Push-up": 1])
    static let squat = Standard(name: "Squat", advanced: 2.0, lower: true, members: [
        "Back Squat": 1, "Front Squat": 1.18, "Hack Squat": 0.8, "Leg Press": 0.5, "Smith Squat": 0.9, "Box Squat": 1.05,
        "Goblet Squat": 1.6, "Bulgarian Split Squat": 2.6])
    static let deadlift = Standard(name: "Deadlift", advanced: 2.25, lower: true, members: [
        "Deadlift": 1, "Sumo Deadlift": 1, "Trap Bar Deadlift": 0.95, "Romanian Deadlift": 1.25])

    /// Fraction of bodyweight moved in bodyweight exercises (extra logged weight is added on top).
    static let bodyweightShare: [String: Double] = [
        "Push-up": 0.64, "Knee Push-up": 0.49, "Incline Push-up": 0.41, "Decline Push-up": 0.74, "Diamond Push-up": 0.64,
        "Pull-up": 1, "Chin-up": 1, "Inverted Row": 0.6, "Dips": 1, "Pike Push-up": 0.5]

    static let groups: [RankGroup: [Standard]] = [
        .chest: [bench], .back: [row], .shoulders: [press], .arms: [curl, closeGrip], .legs: [squat, deadlift]
    ]

    /// Core: seconds held (or reps) → hollow-body-seconds equivalent. 60 s hollow body = "advanced".
    static let coreEquivalent: [String: Double] = [
        "Plank": 0.33, "Side Plank": 0.5, "Hollow Body Hold": 1, "L-Sit": 2, "Hanging Leg Raise": 4, "Hanging Knee Raise": 2,
        "Ab Wheel Rollout": 4, "Dead Bug": 1]
    static let coreAdvanced = 60.0

    /// Estimated max for ranking: Epley, but reps past 12 don't count (high-rep sets overestimate a 1RM).
    static func e1RM(weight: Double, reps: Int) -> Double { Strength.e1RM(weight: weight, reps: min(reps, 12)) }

    /// Estimated one-rep load for a set, including bodyweight for bodyweight moves.
    static func load(exercise: String, weight: Double, bodyweight: Double) -> Double {
        weight + (bodyweightShare[exercise] ?? 0) * bodyweight
    }

    static func sexFactor(_ s: Standard, sex: Sex) -> Double { sex == .male ? 1 : (s.lower ? 0.75 : 0.6) }

    /// Score (fraction of advanced) for one standard from your best estimated max per exercise.
    static func score(_ s: Standard, best: [String: Double], bodyweight: Double, sex: Sex) -> Double? {
        guard bodyweight > 0 else { return nil }
        let eq = s.members.compactMap { name, k in best[name].map { $0 * k } }.max()
        return eq.map { $0 / bodyweight / (s.advanced * sexFactor(s, sex: sex)) }
    }

    /// best: exercise → best estimated max (lbs, bodyweight included). holds: exercise → best seconds or reps.
    static func ranks(best: [String: Double], holds: [String: Double], bodyweight: Double, sex: Sex) -> [RankGroup: Rank] {
        var out: [RankGroup: Rank] = [:]
        for (g, standards) in groups {
            let scores = standards.compactMap { score($0, best: best, bodyweight: bodyweight, sex: sex) }
            if !scores.isEmpty { out[g] = Rank(score: scores.reduce(0, +) / Double(scores.count)) }
        }
        let core = coreEquivalent.compactMap { name, k in holds[name].map { $0 * k } }.max()
        if let core { out[.core] = Rank(score: core / coreAdvanced) }
        return out
    }

    /// Overall: the average group score. Needs at least 3 groups so one lift can't carry it.
    static func overall(_ ranks: [RankGroup: Rank]) -> Rank? {
        guard ranks.count >= 3 else { return nil }
        return Rank(score: ranks.values.map(\.score).reduce(0, +) / Double(ranks.count))
    }

    /// Anti-cheat. Sessions in date order, each the session's best estimated max. A jump of more than 10% over your
    /// confirmed best is "pending" until another session within 14 days reaches 95% of it.
    static func confirmedBest(_ sessions: [(date: Date, value: Double)]) -> (best: Double, pending: Double?) {
        var best = 0.0
        var candidate: (date: Date, value: Double)?
        for s in sessions {
            if let c = candidate {
                let gap = s.date.timeIntervalSince(c.date)
                if gap > 14 * 86_400 {
                    candidate = nil                                   // never repeated: the jump doesn't count
                } else if s.value >= c.value * 0.95 {
                    best = max(best, min(s.value, c.value))           // repeated: confirmed
                    candidate = nil
                }
            }
            if best == 0 || s.value <= best * 1.10 {
                best = max(best, s.value)
            } else if candidate == nil || s.value > candidate!.value {
                candidate = s
            }
        }
        return (best, candidate?.value)
    }
}
