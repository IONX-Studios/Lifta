import Foundation

// Pure training rules. No UI, no storage — covered by LiftLogTests.

enum Goal: String, CaseIterable, Identifiable {
    case hypertrophy, strength, recomp, fitness
    var id: String { rawValue }

    var title: String {
        switch self {
        case .hypertrophy: return "Build muscle"
        case .strength: return "Get stronger"
        case .recomp: return "Muscle + lose fat"
        case .fitness: return "General fitness"
        }
    }

    func reps(compound: Bool) -> ClosedRange<Int> {
        switch self {
        case .strength: return compound ? 3...5 : 6...10
        case .fitness: return compound ? 8...12 : 12...15
        case .hypertrophy, .recomp: return compound ? 6...10 : 10...15
        }
    }

    var icon: String {
        switch self {
        case .hypertrophy: return "figure.strengthtraining.traditional"
        case .strength: return "scalemass.fill"
        case .recomp: return "flame.fill"
        case .fitness: return "heart.fill"
        }
    }

    var blurb: String {
        switch self {
        case .hypertrophy: return "More size. 6–15 reps, close to failure."
        case .strength: return "Heavier top sets. 3–6 reps, longer rest."
        case .recomp: return "Lift for size while tracking weight, measurements and photos."
        case .fitness: return "Balanced training, moderate reps, steady progress."
        }
    }

    var targetRIR: Int { self == .strength || self == .fitness ? 2 : 1 }
    /// Hard sets per muscle per week.
    var weeklySets: Int {
        switch self {
        case .strength: return 8
        case .fitness: return 6
        case .hypertrophy, .recomp: return 12
        }
    }
    var tracksBody: Bool { self == .recomp }
}

struct SetTarget: Equatable {
    var weight: Double
    var reps: Int
    var rir: Int
}

enum Progression {
    /// Next session's target from last session's set (double progression).
    static func next(after last: SetTarget, range: ClosedRange<Int>, targetRIR: Int, increment: Double) -> SetTarget {
        if last.reps >= range.upperBound && last.rir >= targetRIR {
            return SetTarget(weight: last.weight + increment, reps: range.lowerBound, rir: targetRIR)
        }
        if last.rir >= targetRIR {
            return SetTarget(weight: last.weight, reps: min(last.reps + 1, range.upperBound), rir: targetRIR)
        }
        return SetTarget(weight: last.weight, reps: last.reps, rir: targetRIR)
    }

    static func increment(equipment: String, compound: Bool) -> Double {
        compound || equipment == "Dumbbells" ? 5 : 2.5
    }
}

enum Rest {
    /// Exercise default blended with what you actually rest, clamped to 75–150% of the default.
    static func suggested(base: Int, history: [Int]) -> Int {
        guard history.count >= 3 else { return base }
        let median = history.sorted()[history.count / 2]
        let blended = Double(base + median) / 2
        let clamped = min(max(blended, Double(base) * 0.75), Double(base) * 1.5)
        return Int((clamped / 15).rounded()) * 15
    }
}

enum Strength {
    /// Epley estimated one-rep max.
    static func e1RM(weight: Double, reps: Int) -> Double {
        reps <= 1 ? weight : weight * (1 + Double(reps) / 30)
    }

    /// Percent change from the first to the last value.
    static func change(_ values: [Double]) -> Double? {
        guard let first = values.first, let last = values.last, values.count >= 2, first > 0 else { return nil }
        return (last - first) / first * 100
    }
}

/// Machines differ between gyms. A factor f means "1 lb here ≈ f lbs at the home-base gym".
enum Calibration {
    static func toBase(_ weight: Double, factor: Double?) -> Double { weight * (factor ?? 1) }
    static func fromBase(_ weight: Double, factor: Double?) -> Double { roundTo5(weight / (factor ?? 1)) }
    static func roundTo5(_ w: Double) -> Double { (w / 5).rounded() * 5 }

    /// Factor from estimated maxes on the same machine at both gyms (median ratio, nearest 5%).
    static func estimate(base: [Double], here: [Double]) -> Double? {
        guard !base.isEmpty, !here.isEmpty else { return nil }
        let mb = base.sorted()[base.count / 2], mh = here.sorted()[here.count / 2]
        guard mh > 0 else { return nil }
        return (mb / mh * 20).rounded() / 20
    }
}

enum Streak {
    /// Consecutive weeks with at least one workout. The current week counts once it has one.
    static func weeks(_ dates: [Date], now: Date = .now, calendar cal: Calendar = .current) -> Int {
        let weeks = Set(dates.compactMap { cal.dateInterval(of: .weekOfYear, for: $0)?.start })
        guard var cursor = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        if !weeks.contains(cursor), let prev = cal.date(byAdding: .weekOfYear, value: -1, to: cursor) { cursor = prev }
        var n = 0
        while weeks.contains(cursor) {
            n += 1
            guard let prev = cal.date(byAdding: .weekOfYear, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return n
    }
}

enum TrainingAge: String, CaseIterable, Identifiable {
    case days, weeks, months, years
    var id: String { rawValue }
    func text(from start: Date, to end: Date = .now) -> String {
        let days = max(0, Int(end.timeIntervalSince(start) / 86_400))
        switch self {
        case .days: return "\(days) days"
        case .weeks: return "\(days / 7) weeks"
        case .months: return String(format: "%.1f months", Double(days) / 30.44)
        case .years: return String(format: "%.2f years", Double(days) / 365.25)
        }
    }
}

enum FeedbackRule {
    /// joint 0–3, sore 0–3 (never…still sore), pump 0–2, volume 0–3 (not enough…too much). Returns sets to add next time.
    static func setDelta(joint: Int, sore: Int, pump: Int, volume: Int) -> Int {
        if joint >= 2 || sore == 3 || volume == 3 { return -1 }
        if sore <= 1 && volume == 0 { return 1 }
        if sore <= 1 && volume == 1 && pump <= 1 { return 1 }
        return 0
    }
}

func fmtTime(_ s: Int) -> String {
    let a = abs(s)
    return (s < 0 ? "-" : "") + "\(a / 60):" + String(format: "%02d", a % 60)
}

func fmtWeight(_ w: Double) -> String {
    w.rounded() == w ? String(Int(w)) : String(format: "%.1f", w)
}

/// Keeps the same muscle from being trained twice in a row, otherwise keeps the original order.
enum Order {
    static func spread(_ muscles: [String]) -> [Int] {
        var left = Array(muscles.indices), out: [Int] = []
        while !left.isEmpty {
            let prev = out.last.map { muscles[$0] }
            let pick = left.firstIndex { muscles[$0] != prev } ?? 0
            out.append(left.remove(at: pick))
        }
        return out
    }
}

/// What to change after a set that was easier or harder than the target.
enum Coach {
    enum Advice: Equatable { case addWeight(Double), addReps(Int), dropWeight(Double) }

    static func advice(weight: Double, reps: Int, rir: Int, range: ClosedRange<Int>, targetRIR: Int, increment: Double) -> Advice? {
        guard weight > 0 else { return nil }
        if rir >= targetRIR + 2 && reps >= range.upperBound { return .addWeight(weight + increment) }
        if rir >= targetRIR + 2 { return .addReps(min(reps + rir - targetRIR, range.upperBound + 2)) }
        if rir == 0 && reps < range.lowerBound { return .dropWeight(max(0, weight - increment)) }
        return nil
    }

    static func text(_ a: Advice) -> String {
        switch a {
        case .addWeight(let w): return "That was easy for you. Try \(fmtWeight(w)) lbs next set."
        case .addReps(let r): return "You had reps left. Aim for \(r) reps next set."
        case .dropWeight(let w): return "Below your rep range. Drop to \(fmtWeight(w)) lbs next set."
        }
    }
}

enum Warmup {
    /// Ramp-up sets before the first working set of a muscle.
    static func sets(work: Double, equipment: String) -> [(weight: Double, reps: Int)] {
        let barbell = ["Barbell", "Squat rack", "Smith machine", "EZ bar"].contains(equipment)
        let steps: [(Double, Int)] = barbell ? [(0.4, 10), (0.6, 5), (0.8, 2)] : [(0.5, 8), (0.75, 3)]
        let floor: Double = barbell ? 45 : 5
        guard work >= floor * 1.5 else { return [] }
        var out: [(weight: Double, reps: Int)] = barbell ? [(45, 10)] : []
        for (p, r) in steps {
            let w = max(floor, Calibration.roundTo5(work * p))
            if w < work && w > (out.last?.weight ?? 0) { out.append((w, r)) }
        }
        return out
    }
}

enum Plates {
    static let sizes: [Double] = [45, 35, 25, 10, 5, 2.5]
    /// Plates for one side of the bar, heaviest first. nil when the weight can't be made exactly.
    static func perSide(_ total: Double, bar: Double = 45) -> [Double]? {
        var left = (total - bar) / 2
        guard left >= 0 else { return nil }
        var out: [Double] = []
        for p in sizes { while left >= p - 0.001 { out.append(p); left -= p } }
        return left < 0.01 ? out : nil
    }
    static let equipment: Set<String> = ["Barbell", "Squat rack", "Smith machine"]
}

/// Training blocks: several normal weeks, then a lighter deload week.
enum Meso {
    static func week(start: Date, now: Date = .now, length: Int) -> Int {
        guard length > 1 else { return 0 }
        let w = Int(now.timeIntervalSince(start) / (7 * 86_400))
        return ((w % length) + length) % length
    }
    static func isDeload(start: Date, now: Date = .now, length: Int) -> Bool { length > 1 && week(start: start, now: now, length: length) == length - 1 }
    static func deloadSets(_ n: Int) -> Int { max(1, (n + 1) / 2) }
    static func deloadWeight(_ w: Double) -> Double { Calibration.roundTo5(w * 0.85) }
}

/// Active time: first logged set to last, so starting the workout early doesn't count.
func activeMinutes(_ doneTimes: [Date], start: Date, end: Date?) -> Int {
    if let a = doneTimes.min(), let b = doneTimes.max() { return max(1, Int(b.timeIntervalSince(a) / 60) + 1) }
    return max(0, Int((end ?? .now).timeIntervalSince(start) / 60))
}

/// Classifies a body pose into photo tags. Input: Vision joint name → (x, y, confidence), y pointing up, only visible joints.
enum PoseScore {
    typealias Joint = (x: Double, y: Double, c: Double)

    static func scores(_ j: [String: Joint]) -> [String: Double] {
        let ls = j["left_shoulder_1_joint"], rs = j["right_shoulder_1_joint"]
        guard ls != nil || rs != nil else { return [:] }
        func avg(_ names: [String]) -> Double {
            let cs = names.compactMap { j[$0]?.c }
            return cs.isEmpty ? 0 : cs.reduce(0, +) / Double(names.count)
        }
        let face = max(j["head_joint"]?.c ?? 0, j["left_eye_joint"]?.c ?? 0, j["right_eye_joint"]?.c ?? 0)
        let hips = j["left_upLeg_joint"] != nil || j["right_upLeg_joint"] != nil
        let legs = (j["left_leg_joint"] != nil || j["right_leg_joint"] != nil) && (j["left_foot_joint"] != nil || j["right_foot_joint"] != nil)
        // Facing the camera (or away): both shoulders spread wide compared with the shoulder-to-nose distance.
        var spread = 0.0
        if let a = ls, let b = rs {
            let nose = j["head_joint"] ?? j["neck_1_joint"]
            let midY = (a.y + b.y) / 2
            let scale = nose.map { max(abs($0.y - midY), 0.02) } ?? 0.08
            spread = abs(a.x - b.x) / scale
        }
        let squareOn = spread >= 1.6
        let sideOn = ls == nil || rs == nil || spread < 1.1
        let upper = avg(["left_shoulder_1_joint", "right_shoulder_1_joint", "left_forearm_joint", "right_forearm_joint"])
        let arm = max(avg(["left_shoulder_1_joint", "left_forearm_joint", "left_hand_joint"]),
                      avg(["right_shoulder_1_joint", "right_forearm_joint", "right_hand_joint"]))
        var s: [String: Double] = [:]
        if squareOn && face > 0.3 {
            s["Chest"] = upper
            s["Shoulders"] = upper * min(spread / 3, 1)
            if hips && legs { s["Front"] = upper }
        }
        if squareOn && face <= 0.3 { s["Back"] = upper }
        if sideOn { s["Side"] = arm; s["Arms"] = arm * 0.9 }
        if let lw = j["left_hand_joint"], let a = ls, lw.y > a.y { s["Arms"] = max(s["Arms"] ?? 0, arm) }
        if let rw = j["right_hand_joint"], let b = rs, rw.y > b.y { s["Arms"] = max(s["Arms"] ?? 0, arm) }
        if legs { s["Legs"] = avg(["left_upLeg_joint", "right_upLeg_joint", "left_leg_joint", "right_leg_joint", "left_foot_joint", "right_foot_joint"]) }
        return s
    }
}
