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
    /// With `freezes`, every 4 straight weeks earn a streak freeze: one missed week (not two in a row) doesn't break it.
    static func weeks(_ dates: [Date], now: Date = .now, calendar cal: Calendar = .current, freezes: Bool = false) -> Int {
        let weeks = Set(dates.compactMap { cal.dateInterval(of: .weekOfYear, for: $0)?.start })
        guard var cursor = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        if !weeks.contains(cursor), let prev = cal.date(byAdding: .weekOfYear, value: -1, to: cursor) { cursor = prev }
        var n = 0, sinceFreeze = 0
        while true {
            guard let prev = cal.date(byAdding: .weekOfYear, value: -1, to: cursor) else { break }
            if weeks.contains(cursor) {
                n += 1
                sinceFreeze += 1
            } else if freezes, n > 0, sinceFreeze >= 4, weeks.contains(prev) {
                sinceFreeze = 0 // frozen: this missed week is forgiven
            } else {
                break
            }
            cursor = prev
        }
        return n
    }
}

/// How long you've been lifting: your own estimate of when you started (month + year), else your first Lifta workout.
enum LiftingSince {
    static func start(month: Int, year: Int, firstWorkout: Date?, legacyYears: Double = 0, now: Date = .now) -> Date? {
        if year > 0, let d = Calendar.current.date(from: DateComponents(year: year, month: max(1, min(12, month == 0 ? 1 : month)), day: 1)) {
            return min(d, firstWorkout ?? d)
        }
        if legacyYears > 0 { return now.addingTimeInterval(-legacyYears * 365.25 * 86_400) }
        return firstWorkout
    }

    /// "3 yr 4 mo", "5 mo", "2 wk", "3 days".
    static func text(from start: Date, to end: Date = .now) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: start, to: max(start, end))
        let y = c.year ?? 0, m = c.month ?? 0, d = c.day ?? 0
        if y > 0 { return m > 0 ? "\(y) yr \(m) mo" : "\(y) yr" }
        if m > 0 { return "\(m) mo" }
        return d >= 14 ? "\(d / 7) wk" : "\(d) day\(d == 1 ? "" : "s")"
    }

    static func years(from start: Date, to end: Date = .now) -> Double { max(0.1, end.timeIntervalSince(start) / (365.25 * 86_400)) }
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

// MARK: - Body composition

enum Sex: String, CaseIterable, Identifiable {
    case male, female
    var id: String { rawValue }
}

enum BodyMath {
    /// 5'11", 5' 11, 5 11, 71, 71 in, 180 cm, 1.8 m → inches.
    static func inches(_ s: String) -> Double? {
        let t = s.lowercased()
        let nums = t.split { !"0123456789.".contains($0) }.compactMap { Double($0) }
        guard let first = nums.first, first > 0 else { return nil }
        if t.contains("cm") || first >= 100 { return first / 2.54 }
        if t.contains("m") && !t.contains("in") && first < 3 { return first * 100 / 2.54 }
        if nums.count >= 2 && first <= 8 { return first * 12 + nums[1] }
        if first <= 8 { return first * 12 }
        return first
    }

    static func bmi(lbs: Double, inches: Double) -> Double { 703 * lbs / (inches * inches) }

    static func bmiLabel(_ b: Double) -> String {
        b < 18.5 ? "underweight" : b < 25 ? "normal" : b < 30 ? "overweight" : "obese"
    }

    /// US Navy circumference method, all in inches. nil when the numbers can't be right.
    static func navy(sex: Sex, height: Double, neck: Double, waist: Double, hips: Double?) -> Double? {
        let bf: Double
        switch sex {
        case .male:
            guard waist > neck else { return nil }
            bf = 86.010 * log10(waist - neck) - 70.041 * log10(height) + 36.76
        case .female:
            guard let hips, waist + hips > neck else { return nil }
            bf = 163.205 * log10(waist + hips - neck) - 97.684 * log10(height) - 78.387
        }
        return (2...60).contains(bf) ? bf : nil
    }

    /// Fat-free mass index and its height-normalized version (normal ~18–20 for men, 14–17 for women; 25 is near the natural ceiling).
    static func ffmi(lbs: Double, inches: Double, bodyFat: Double) -> (raw: Double, normalized: Double) {
        let m = inches * 0.0254
        let lean = lbs * 0.45359237 * (1 - bodyFat / 100)
        let raw = lean / (m * m)
        return (raw, raw + 6.1 * (1.8 - m))
    }

    static func ffmiLabel(_ n: Double, sex: Sex) -> String {
        let shift = sex == .male ? 0.0 : -3.5
        switch n - shift {
        case ..<18: return "below average"
        case ..<20: return "average"
        case ..<22: return "above average"
        case ..<23.5: return "excellent"
        default: return "elite"
        }
    }

    /// Inverse-variance blend of body-fat estimates. Widens the range when sources disagree.
    static func combine(_ es: [(value: Double, sd: Double)]) -> (value: Double, sd: Double)? {
        guard !es.isEmpty else { return nil }
        let w = es.map { 1 / ($0.sd * $0.sd) }
        let mean = zip(es, w).map { $0.value * $1 }.reduce(0, +) / w.reduce(0, +)
        var sd = (1 / w.reduce(0, +)).squareRoot()
        if let lo = es.map(\.value).min(), let hi = es.map(\.value).max() { sd = max(sd, (hi - lo) / 2) }
        return ((mean * 10).rounded() / 10, (sd * 10).rounded() / 10)
    }

    /// Resting burn: Katch-McArdle when body fat is known (more accurate for lifters), otherwise Mifflin-St Jeor.
    static func bmr(sex: Sex, lbs: Double, inches: Double, age: Int, bodyFat: Double?) -> Double {
        let kg = lbs * 0.45359237
        if let bf = bodyFat { return 370 + 21.6 * kg * (1 - bf / 100) }
        return 10 * kg + 6.25 * inches * 2.54 - 5 * Double(age) + (sex == .male ? 5 : -161)
    }

    static func activity(workoutsPerWeek w: Double) -> Double {
        w < 1 ? 1.2 : w < 3 ? 1.375 : w < 5 ? 1.55 : w < 6.5 ? 1.725 : 1.9
    }

    /// Weight trend in lbs per week (least squares). Needs 4+ weigh-ins over 10+ days.
    static func trend(_ pts: [(date: Date, lbs: Double)]) -> Double? {
        guard pts.count >= 4, let a = pts.map(\.date).min(), let b = pts.map(\.date).max(), b.timeIntervalSince(a) >= 10 * 86_400 else { return nil }
        let xs = pts.map { $0.date.timeIntervalSince(a) / (7 * 86_400) }, ys = pts.map(\.lbs)
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let num = zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +)
        let den = xs.map { ($0 - mx) * ($0 - mx) }.reduce(0, +)
        return den > 0 ? num / den : nil
    }
}

enum PlanMode: String, CaseIterable, Identifiable {
    case bulk = "Lean bulk", recomp = "Recomp", cut = "Cut"
    var id: String { rawValue }
}

struct BodyPlan: Equatable {
    var targetWeight: Double
    var targetBodyFat: Double
    var leanChange: Double
    /// lbs per week, negative when cutting.
    var weeklyRate: Double
    var weeks: Int?
    var maintenance: Int
    var calories: Int
    var protein: Int

    /// 1 lb of body weight ≈ 3500 kcal, so each lb/week is ≈ 500 kcal/day.
    static func make(mode: PlanMode, sex: Sex, lbs: Double, bodyFat bf: Double, tdee: Double, trainingYears years: Double,
                     goalWeight: Double? = nil, actualRate: Double? = nil) -> BodyPlan {
        let lean0 = lbs * (1 - bf / 100), fat0 = lbs - lean0
        func r50(_ x: Double) -> Int { Int((x / 50).rounded()) * 50 }
        func r5(_ x: Double) -> Int { Int((x / 5).rounded()) * 5 }
        var target = lbs, targetBF = bf, rate = 0.0, protein = lbs * 0.8
        switch mode {
        case .bulk:
            // Newer lifters gain faster and more of it is muscle.
            rate = lbs * (years < 1 ? 0.005 : years < 3 ? 0.0035 : 0.0025)
            let leanShare = years < 1 ? 0.6 : years < 3 ? 0.45 : 0.3
            let cap = sex == .male ? 15.0 : 25.0
            targetBF = min(max(bf + 2, bf), cap)
            var gain = goalWeight.map { max(0, $0 - lbs) } ?? {
                let t = targetBF / 100, d = (1 - leanShare) - t
                return d > 0 ? max(0, (t * lbs - fat0) / d) : lbs * 0.1
            }()
            if gain < 1 { gain = lbs * 0.05 }
            gain = min(gain, lbs * 0.2)
            target = lbs + gain
            targetBF = (fat0 + gain * (1 - leanShare)) / target * 100
        case .cut:
            rate = -lbs * 0.0075
            protein = lbs * 1.0
            let floor = sex == .male ? 8.0 : 15.0
            targetBF = max(floor, min(bf - 3, sex == .male ? 10 : 18))
            target = goalWeight ?? lean0 / (1 - targetBF / 100)
            if target >= lbs { target = lbs; rate = 0 }
            targetBF = max(0, (target - lean0) / target * 100)
        case .recomp:
            protein = lbs * 1.0
            targetBF = max(sex == .male ? 8 : 15, bf - 2)
        }
        let weeks = rate == 0 ? nil : Int((abs(target - lbs) / abs(rate)).rounded(.up))
        // Correct toward the target rate using the real weigh-in trend (capped at ±300 kcal).
        let fix = actualRate.map { min(max((rate - $0) * 500, -300), 300) } ?? 0
        return BodyPlan(targetWeight: (target * 2).rounded() / 2, targetBodyFat: (targetBF * 10).rounded() / 10,
                        leanChange: ((target * (1 - targetBF / 100) - lean0) * 10).rounded() / 10, weeklyRate: (rate * 100).rounded() / 100,
                        weeks: weeks, maintenance: r50(tdee), calories: r50(tdee + rate * 500 + fix), protein: r5(protein))
    }
}

/// Body-fat reference descriptions to match against your own photos.
enum PhotoBF {
    static func ranges(_ sex: Sex) -> [(lo: Double, hi: Double, look: String)] {
        sex == .male ? [
            (5, 8, "Abs and obliques sharply cut, veins across the lower stomach, striations in shoulders and chest."),
            (9, 12, "Clear six-pack, veins on the arms and lower abs, shoulders and arms clearly separated."),
            (13, 15, "Upper abs visible, lower abs faint, a little vascularity on the arms."),
            (16, 19, "Abs not visible, waist soft but flat, some shape in shoulders and arms."),
            (20, 24, "Rounder waist, love handles starting, little muscle definition."),
            (25, 30, "Waist wider than chest from the side, soft all over."),
        ] : [
            (12, 15, "Abs visible, veins on arms and legs, very little curve on hips."),
            (16, 19, "Some ab outline, clear shoulder and leg definition."),
            (20, 24, "Flat stomach without abs, some definition in arms and legs."),
            (25, 29, "Soft, smooth look, more fat on hips and thighs."),
            (30, 34, "Rounder face, stomach and hips, little definition."),
            (35, 40, "Noticeable fat on arms, stomach, hips and thighs."),
        ]
    }
}

// MARK: - Physique feedback

enum Physique {
    struct Lift {
        let muscle: String
        /// Exercise → multiplier that turns its estimated max into the standard lift's (dumbbells are logged per hand).
        let exercises: [(String, Double)]
        let standard: String
        let beginner: Double, advanced: Double
        let lower: Bool
    }

    static let lifts: [Lift] = [
        Lift(muscle: "Chest", exercises: [("Barbell Bench Press", 1), ("Dumbbell Bench Press", 2.5), ("Incline Barbell Bench", 1.18),
                                          ("Incline Dumbbell Press", 2.85), ("Smith Incline Press", 1.1)],
             standard: "bench press", beginner: 0.75, advanced: 1.5, lower: false),
        Lift(muscle: "Shoulders", exercises: [("Overhead Press", 1), ("Seated Dumbbell Press", 2.35)],
             standard: "overhead press", beginner: 0.5, advanced: 0.9, lower: false),
        Lift(muscle: "Back", exercises: [("Barbell Row", 1), ("T-Bar Row", 1), ("Chest-Supported Row", 2.2), ("Seated Cable Row", 0.9), ("Lat Pulldown", 1)],
             standard: "row", beginner: 0.6, advanced: 1.2, lower: false),
        Lift(muscle: "Biceps", exercises: [("EZ Bar Curl", 1), ("Preacher Curl", 1.15), ("Hammer Curl", 2.2), ("Incline Dumbbell Curl", 2.4), ("Cable Curl", 1)],
             standard: "curl", beginner: 0.35, advanced: 0.7, lower: false),
        Lift(muscle: "Triceps", exercises: [("Close-Grip Bench", 1), ("Skull Crusher", 2), ("JM Press", 1.2)],
             standard: "close-grip bench", beginner: 0.6, advanced: 1.2, lower: false),
        Lift(muscle: "Quads", exercises: [("Back Squat", 1), ("Front Squat", 1.18), ("Hack Squat", 0.8), ("Leg Press", 0.5), ("Smith Squat", 0.9)],
             standard: "squat", beginner: 1.0, advanced: 2.0, lower: true),
        Lift(muscle: "Hamstrings", exercises: [("Romanian Deadlift", 1), ("Deadlift", 0.8), ("Good Morning", 1.6)],
             standard: "Romanian deadlift", beginner: 0.75, advanced: 1.6, lower: true),
    ]

    struct Note: Identifiable, Equatable {
        enum Level: Int { case strong, onTrack, behind, unknown }
        let muscle: String
        let level: Level
        let text: String
        var id: String { muscle }
    }

    /// Expected strength (× bodyweight) after `years` of training; most of the gain comes in the first ~5 years.
    static func expected(_ l: Lift, years: Double, sex: Sex) -> Double {
        let f = sex == .male ? 1 : (l.lower ? 0.75 : 0.6)
        return (l.beginner + (l.advanced - l.beginner) * min(years / 5, 1)) * f
    }

    /// best: exercise → best recent estimated max (lbs). sets: muscle → avg hard sets per week.
    static func review(best: [String: Double], bodyweight: Double, years: Double, sex: Sex,
                       shoulderToWaist: Double?, sets: [String: Double], targetSets: Int) -> [Note] {
        lifts.map { l in
            let options = l.exercises.compactMap { name, k in best[name].map { (name, $0 * k) } }
            let exp = expected(l, years: years, sex: sex)
            var parts: [String] = []
            var level = Note.Level.unknown
            if let (name, eq) = options.max(by: { $0.1 < $1.1 }), bodyweight > 0 {
                let ratio = eq / bodyweight, score = ratio / exp
                let numbers = "\(name) ≈ \(String(format: "%.2f", ratio))× bodyweight as \(l.standard) (typical \(String(format: "%.2f", exp))× for your training age)"
                if score >= 1.1 { level = .strong; parts.append("\(l.muscle) is a strength. \(numbers).") }
                else if score >= 0.9 { level = .onTrack; parts.append("\(l.muscle) is on track. \(numbers).") }
                else { level = .behind; parts.append("\(l.muscle) is behind. \(numbers).") }
            }
            if l.muscle == "Shoulders", let r = shoulderToWaist {
                let aim = sex == .male ? 1.5 : 1.35
                if r < aim { if level == .unknown || level == .onTrack { level = .behind }
                    parts.append("Shoulder-to-waist is \(String(format: "%.2f", r)) (aim \(String(format: "%.2f", aim))+).")
                } else { parts.append("Shoulder-to-waist \(String(format: "%.2f", r)) looks good.") }
            }
            let weekly = sets[l.muscle] ?? 0
            if level == .behind {
                parts.append(weekly < Double(targetSets) ? "Add about 4 sets a week (now \(Int(weekly.rounded())))." : "Volume is fine; push closer to failure and add weight.")
            } else if level != .unknown, weekly < Double(targetSets) * 0.6 {
                parts.append("Only \(Int(weekly.rounded())) sets a week; \(targetSets) is the target.")
            }
            if level == .unknown && parts.isEmpty {
                parts.append("Not enough data. Log \(l.exercises.prefix(2).map(\.0).joined(separator: " or ")) for 3+ weeks.")
            }
            return Note(muscle: l.muscle, level: level, text: parts.joined(separator: " "))
        }
    }
}

// MARK: - Best photo

enum BestPhoto {
    /// Your newest ★ wins. Otherwise the newest photo scoring at least 85% of the best one, so a newer photo
    /// beats an older one unless the older one is clearly better.
    static func pick(_ items: [(date: Date, score: Double, starred: Bool)]) -> Int? {
        let idx = Array(items.indices)
        if let star = idx.filter({ items[$0].starred }).max(by: { items[$0].date < items[$1].date }) { return star }
        guard let top = items.map(\.score).max() else { return nil }
        return idx.filter { items[$0].score >= top * 0.85 }.max { items[$0].date < items[$1].date }
    }
}

// MARK: - Photo tags

enum PhotoTag {
    /// Views first, then muscles, then the broad groups older photos used.
    static let all = ["Front", "Side", "Back", "Chest", "Shoulders", "Traps", "Lats", "Biceps", "Triceps", "Forearms",
                      "Abs", "Obliques", "Glutes", "Quads", "Hamstrings", "Calves", "Arms", "Legs"]
    static let groups: [String: Set<String>] = ["Arms": ["Biceps", "Triceps", "Forearms"], "Legs": ["Quads", "Hamstrings", "Glutes", "Calves"],
                                                "Back": ["Lats", "Traps"]]
    /// Photo tag for a trained muscle.
    static func forMuscle(_ m: String) -> String { m }
    /// Does a photo with these tags belong under `filter`? Broad filters include their muscles.
    static func matches(_ tags: [String], _ filter: String) -> Bool {
        tags.contains(filter) || !(groups[filter] ?? []).isDisjoint(with: tags)
    }
}

// MARK: - Pose reading for progress photos

/// What a frame shows. Input: joint name → (x, y, confidence), Vision coordinates (0–1, y points up), visible joints only.
struct PoseRead: Equatable {
    var label: String          // a PhysiquePose id; "front-other" etc. for in-between moments; "" when rejected
    var tags: [String]
    var flex: Double           // 0 relaxed … 1 hard flex
    var quality: Double        // landmark confidence 0–1
    var framing: Double = 0    // whole body part in frame, head not cut off, big enough, centred, level
    var rejected: String?
    var points: [String: [Double]] = [:]

    /// A named pose worth suggesting (not an in-between moment).
    var isPose: Bool { rejected == nil && !label.isEmpty && !label.hasSuffix("-other") }
}

enum PoseScore {
    typealias Joint = (x: Double, y: Double, c: Double)

    static func read(_ j: [String: Joint]) -> PoseRead? {
        let ls = j["left_shoulder_1_joint"], rs = j["right_shoulder_1_joint"]
        guard let anyS = ls ?? rs else { return nil }
        let keys = ["left_shoulder_1_joint", "right_shoulder_1_joint", "left_forearm_joint", "right_forearm_joint",
                    "left_hand_joint", "right_hand_joint", "left_upLeg_joint", "right_upLeg_joint"]
        let quality = keys.compactMap { j[$0]?.c }.reduce(0, +) / Double(keys.count)
        let face = max(j["head_joint"]?.c ?? 0, j["left_eye_joint"]?.c ?? 0, j["right_eye_joint"]?.c ?? 0)
        let lh = j["left_upLeg_joint"], rh = j["right_upLeg_joint"]
        let lw = j["left_hand_joint"], rw = j["right_hand_joint"], le = j["left_forearm_joint"], re = j["right_forearm_joint"]
        let legs = (j["left_leg_joint"] != nil || j["right_leg_joint"] != nil)
        let ankles = j["left_foot_joint"] != nil || j["right_foot_joint"] != nil
        let neckY = ls.flatMap { a in rs.map { (a.y + $0.y) / 2 } } ?? anyS.y
        let midX = ls.flatMap { a in rs.map { (a.x + $0.x) / 2 } } ?? anyS.x
        let hipY = [lh, rh].compactMap { $0?.y }.min()
        let torso = hipY.map { max(neckY - $0, 0.05) } ?? 0.3
        let sw = ls.flatMap { a in rs.map { abs(a.x - $0.x) } } ?? 0
        let hipW = lh.flatMap { a in rh.map { abs(a.x - $0.x) } } ?? 0
        let wrists = [lw, rw].compactMap { $0 }
        let points = j.mapValues { [$0.x, $0.y] }

        // Framing: everything important inside the picture, head not cut off, body big enough and centred.
        let important = ["head_joint", "left_shoulder_1_joint", "right_shoulder_1_joint", "left_upLeg_joint", "right_upLeg_joint"].compactMap { j[$0] }
        let inside = important.allSatisfy { (0.03...0.97).contains($0.x) && (0.03...0.97).contains($0.y) }
        let headRoom = (j["head_joint"]?.y ?? (neckY + 0.12)) < 0.93
        let size = min(torso / 0.3, 1)
        let centred = 1 - min(abs(midX - 0.5) / 0.35, 1)
        let level = ls.flatMap { a in rs.map { 1 - min(abs(a.y - $0.y) / max(torso * 0.15, 0.01), 1) } } ?? 0.5
        let framing = (inside ? 0.3 : 0) + (headRoom ? 0.2 : 0) + 0.2 * size + 0.15 * centred + 0.15 * level

        // Torso clear: hips in frame and no hand over the stomach, so abs and obliques actually show.
        let torsoClear: Bool = {
            guard let hipY, let a = ls, let b = rs else { return false }
            let x0 = min(a.x, b.x) + sw * 0.15, x1 = max(a.x, b.x) - sw * 0.15
            return !wrists.contains { (x0...x1).contains($0.x) && $0.y > hipY && $0.y < neckY - torso * 0.1 }
        }()

        func make(_ label: String, _ tags: [String], _ flex: Double) -> PoseRead {
            var t = tags
            if label.hasPrefix("front") && torsoClear && label != "front-crab" { t += ["Abs", "Obliques"] }
            if legs { t += label.hasPrefix("back") ? ["Hamstrings", "Glutes"] : ["Quads"] }
            if ankles { t.append("Calves") }
            var seen = Set<String>()
            return PoseRead(label: label, tags: t.filter { seen.insert($0).inserted }, flex: flex, quality: quality,
                            framing: framing, rejected: nil, points: points)
        }
        func reject(_ why: String) -> PoseRead {
            PoseRead(label: "", tags: [], flex: 0, quality: quality, framing: framing, rejected: why, points: points)
        }
        func angle(_ a: Joint?, _ b: Joint?, _ c: Joint?) -> Double? {
            guard let a, let b, let c else { return nil }
            let v1 = (a.x - b.x, a.y - b.y), v2 = (c.x - b.x, c.y - b.y)
            let d = (v1.0 * v1.0 + v1.1 * v1.1).squareRoot() * (v2.0 * v2.0 + v2.1 * v2.1).squareRoot()
            return d > 0 ? acos(max(-1, min(1, (v1.0 * v2.0 + v1.1 * v2.1) / d))) * 180 / .pi : nil
        }

        let square = sw / torso >= 0.55
        // One shoulder hidden but hips still square to the camera: an arm is in the way, not a side pose.
        if (ls == nil || rs == nil) && hipW / torso >= 0.3 { return reject("arm blocking a shoulder") }

        if !square {
            let a = [angle(ls, le, lw), angle(rs, re, rw)].compactMap { $0 }
            let wristsLow = wrists.allSatisfy { $0.y < neckY - torso * 0.3 }
            // Which way you face (nose ahead of the shoulders), and whether a hand sits behind the hips.
            let facing: Double = j["head_joint"].map { $0.x < midX ? -1 : 1 } ?? 0
            let hipX = [lh, rh].compactMap { $0?.x }.reduce(0, +) / Double(max([lh, rh].compactMap { $0 }.count, 1))
            let behind = facing != 0 && [lh, rh].contains { $0 != nil } && wrists.contains { ($0.x - hipX) * facing < -torso * 0.06 }
            let clasped = wrists.count == 2 && abs(wrists[0].x - wrists[1].x) < torso * 0.2
            if let straight = a.max(), straight > 150, wristsLow, behind || clasped || wrists.count == 1 {
                // Front arm straight down and hands clasped behind: side triceps.
                return make("side-triceps", ["Side", "Triceps", "Shoulders", "Obliques"], 0.9)
            }
            if let bent = a.min(), bent < 120, wrists.contains(where: { $0.y < neckY && $0.y > neckY - torso * 0.8 }) {
                // Side chest only counts when your chest is turned toward the camera: face visible and both shoulders seen.
                // Turned away (back of the far shoulder to the lens), the chest doesn't show at all.
                guard face >= 0.3, ls != nil, rs != nil else { return make("side-other", ["Side"], 0.1) }
                return make("side-chest", ["Side", "Chest", "Shoulders", "Biceps", "Forearms"], 0.85)
            }
            // Relaxed side: both hands visible, hanging apart.
            if wristsLow, wrists.count == 2, !clasped, (a.min() ?? 180) > 140 { return make("side", ["Side", "Shoulders", "Chest"], 0.25) }
            return make("side-other", ["Side"], 0.1)
        }

        let up = wrists.count == 2 && wrists.allSatisfy { $0.y > neckY }
        let armsDown = wrists.count == 2 && wrists.allSatisfy { $0.y < (hipY ?? neckY - torso) + torso * 0.2 }
        let bends = [angle(ls, le, lw), angle(rs, re, rw)].compactMap { $0 }
        // Victory: arms up and out in a V. The forearms point outward, so each fist is above AND further out than its elbow.
        // (Double biceps differs: the forearms stand straight up, fists stacked over or inside the elbows.)
        let victory: Bool = {
            guard up else { return false }
            let arms = [(le, lw), (re, rw)].compactMap { e, w in e.flatMap { e in w.map { (e, $0) } } }
            guard !arms.isEmpty, wrists.allSatisfy({ $0.y > neckY + torso * 0.35 }) else { return false }
            return arms.allSatisfy { e, w in w.y > e.y + torso * 0.05 && abs(w.x - midX) > abs(e.x - midX) + torso * 0.06 }
        }()
        // Lat spread: elbows pushed out past the shoulders, bent, fists on the waist.
        let spread: Bool = {
            guard let a = le, let b = re, let sl = ls, let sr = rs, let hy = hipY, wrists.count == 2 else { return false }
            return abs(a.x - midX) > abs(sl.x - midX) * 1.15 && abs(b.x - midX) > abs(sr.x - midX) * 1.15
                && wrists.allSatisfy { abs($0.y - hy) < torso * 0.35 } && (bends.max() ?? 180) < 155
        }()
        if face < 0.3 {
            // No face: either a back pose, or a hand over the face.
            if victory { return make("back-victory", ["Back", "Lats", "Traps", "Shoulders"], 0.9) }
            if wrists.contains(where: { $0.y > neckY && abs($0.x - midX) < sw * 0.45 }) { return reject("hand over face") }
            if up, [le, re].compactMap({ $0 }).allSatisfy({ abs($0.y - neckY) < torso * 0.35 }) {
                return make("back-double", ["Back", "Lats", "Traps", "Shoulders", "Biceps"], 1)
            }
            if spread { return make("back-spread", ["Back", "Lats", "Traps"], 0.8) }
            if armsDown && level > 0.5 { return make("back", ["Back", "Lats", "Traps"], 0.35) }
            return make("back-other", ["Back"], 0.1)
        }
        if victory { return make("front-victory", ["Front", "Lats", "Shoulders"], 0.9) }
        // Hands behind the head with both elbows high and wide: abs and thigh, not a hand over the face.
        // (Double biceps differs: elbows sit at shoulder height and the fists are well above them.)
        if up, let a = le, let b = re, a.y > neckY + torso * 0.15, b.y > neckY + torso * 0.15,
           abs(a.x - midX) > sw * 0.5, abs(b.x - midX) > sw * 0.5,
           wrists.allSatisfy({ abs($0.x - midX) < sw * 0.5 && $0.y - min(a.y, b.y) < torso * 0.15 }) {
            return make("abs-thigh", ["Front", "Abs", "Obliques"], 0.9)
        }
        if wrists.contains(where: { $0.y > neckY + torso * 0.15 && abs($0.x - midX) < sw * 0.3 }) { return reject("hand over face") }
        // Turned three-quarters in a side triceps: one arm straight down, the other hand holding that wrist off to one side.
        // (Often the back arm is hidden completely; that counts as the hands meeting behind you.)
        let elbowAngles = [angle(ls, le, lw), angle(rs, re, rw)].compactMap { $0 }
        let oneArmHidden = (le != nil || lw != nil) != (re != nil || rw != nil)
        let together = wrists.count == 2 ? abs(wrists[0].x - wrists[1].x) < torso * 0.2 : oneArmHidden
        if !wrists.isEmpty, together, wrists.allSatisfy({ $0.y < neckY - torso * 0.5 }),
           abs(wrists.map(\.x).reduce(0, +) / Double(wrists.count) - midX) > sw * 0.25, (elbowAngles.max() ?? 0) > 150 {
            return make("side-triceps", ["Side", "Triceps", "Shoulders", "Obliques"], 0.9)
        }
        // An arm reaching across the body (but not hands meeting in the middle).
        for (w, s) in [(lw, ls), (rw, rs)] {
            if let w, let s, (w.x - midX) * (s.x - midX) < 0, abs(w.x - midX) > sw * 0.25 { return reject("arm across body") }
        }
        if up, let a = le, let b = re, abs(a.y - neckY) < torso * 0.3, abs(b.y - neckY) < torso * 0.3 {
            return make("front-double", ["Front", "Biceps", "Shoulders", "Forearms", "Lats"], 1)
        }
        // Most muscular: fists together low in front, elbows out. A fist cut off by the frame edge still counts.
        if !wrists.isEmpty, wrists.allSatisfy({ abs($0.x - midX) < sw * 0.35 && $0.y < neckY - torso * 0.25 }),
           le != nil || re != nil,
           [le, re].compactMap({ $0 }).allSatisfy({ e in wrists.allSatisfy { abs(e.x - midX) > abs($0.x - midX) } }),
           (elbowAngles.min() ?? 0) < 165 {
            return make("front-crab", ["Front", "Chest", "Shoulders", "Traps", "Triceps", "Forearms"], 0.9)
        }
        if let a = le, let b = re, let sl = ls, let sr = rs, abs(a.x - midX) > abs(sl.x - midX) * 1.15, abs(b.x - midX) > abs(sr.x - midX) * 1.15,
           let hy = hipY, wrists.count == 2, wrists.allSatisfy({ abs($0.y - hy) < torso * 0.35 }),
           (elbowAngles.max() ?? 180) < 155 {
            // Elbows must be bent (hands on the waist). Straight arms held out from the sides is a relaxed front, not a spread.
            return make("front-spread", ["Front", "Lats", "Shoulders", "Chest"], 0.8)
        }
        // Relaxed front: both hands hanging by your sides at the same height, not reaching.
        if armsDown && level > 0.5 && torsoClear, let a = ls, let b = rs, wrists.count == 2,
           abs(wrists[0].y - wrists[1].y) < torso * 0.12,
           [(lw, a), (rw, b)].allSatisfy({ w, s in w.map { abs($0.x - s.x) < sw * 0.3 } ?? false }) {
            return make("front", ["Front", "Chest", "Shoulders", "Traps"], 0.25)
        }
        return make("front-other", ["Front"], 0.1)
    }

    /// How much the body moved since the neighbouring frame (0 still … 1 a lot), relative to torso size.
    static func motion(_ a: PoseRead, _ b: PoseRead) -> Double {
        let keys = ["left_shoulder_1_joint", "right_shoulder_1_joint", "left_hand_joint", "right_hand_joint", "left_forearm_joint", "right_forearm_joint"]
        let ds = keys.compactMap { k -> Double? in
            guard let p = a.points[k], let q = b.points[k] else { return nil }
            return ((p[0] - q[0]) * (p[0] - q[0]) + (p[1] - q[1]) * (p[1] - q[1])).squareRoot()
        }
        guard !ds.isEmpty else { return 1 }
        return min(ds.reduce(0, +) / Double(ds.count) / 0.05, 1)
    }

    /// Final 0–1 score for picking the best frame of a pose. `sharp` and `light` are 0–1 image measures.
    static func frameScore(_ r: PoseRead, sharp: Double, light: Double, still: Double) -> Double {
        // Light counts for a fair share: a well-lit shot should beat a dim one of the same pose.
        0.23 * sharp + 0.17 * r.framing + 0.15 * still + 0.15 * r.quality + 0.15 * r.flex + 0.15 * light
    }
}

/// Standard physique poses: name, what they show, and how to hit them.
struct PhysiquePose: Identifiable, Equatable {
    let id: String
    let name: String
    let tags: [String]
    let cue: String

    static let all: [PhysiquePose] = [
        PhysiquePose(id: "front", name: "Front relaxed", tags: ["Front", "Chest", "Shoulders", "Abs", "Obliques"],
                     cue: "Face the camera, feet shoulder-width, arms slightly out. Stand tall and lightly spread your lats."),
        PhysiquePose(id: "front-double", name: "Front double biceps", tags: ["Front", "Biceps", "Shoulders", "Forearms", "Lats"],
                     cue: "Arms up, elbows at shoulder height, fists by your ears. Squeeze biceps and flare your lats."),
        PhysiquePose(id: "front-spread", name: "Front lat spread", tags: ["Front", "Lats", "Shoulders", "Chest"],
                     cue: "Fists on your hips. Push your elbows forward and out to widen your back."),
        PhysiquePose(id: "front-crab", name: "Most muscular", tags: ["Front", "Chest", "Shoulders", "Traps", "Triceps", "Forearms"],
                     cue: "Lean in a little, bring your fists together in front of your waist and crush your chest and arms."),
        PhysiquePose(id: "abs-thigh", name: "Abs and thigh", tags: ["Front", "Abs", "Obliques", "Quads"],
                     cue: "Hands behind your head, one leg forward. Breathe out and crunch your abs."),
        PhysiquePose(id: "side-chest", name: "Side chest", tags: ["Side", "Chest", "Shoulders", "Biceps", "Forearms"],
                     cue: "Turn sideways. Front arm bent at 90°, grab that wrist with your other hand, push your chest up."),
        PhysiquePose(id: "side-triceps", name: "Side triceps", tags: ["Side", "Triceps", "Shoulders", "Obliques"],
                     cue: "Turn sideways. Front arm straight down, clasp your hands behind your back, press the arm into your side."),
        PhysiquePose(id: "side", name: "Side relaxed", tags: ["Side", "Shoulders", "Chest"],
                     cue: "Turn 90° to the camera, arms relaxed, stand tall."),
        PhysiquePose(id: "back-double", name: "Back double biceps", tags: ["Back", "Lats", "Traps", "Shoulders", "Biceps"],
                     cue: "Face away. Arms up like the front double biceps and squeeze your shoulder blades together."),
        PhysiquePose(id: "back", name: "Back relaxed", tags: ["Back", "Lats", "Traps"],
                     cue: "Face away, arms slightly out, spread your lats."),
        PhysiquePose(id: "back-spread", name: "Back lat spread", tags: ["Back", "Lats", "Traps"],
                     cue: "Face away, fists on your hips. Push your elbows out and forward to widen your back."),
        PhysiquePose(id: "back-victory", name: "Back victory", tags: ["Back", "Lats", "Traps", "Shoulders"],
                     cue: "Face away, arms up and out in a V, fists high. Squeeze your back and flare your lats."),
        PhysiquePose(id: "front-victory", name: "Front victory", tags: ["Front", "Lats", "Shoulders", "Abs", "Obliques"],
                     cue: "Face the camera, arms up and out in a V, fists high. Flare your lats and tighten your abs."),
    ]

    static func named(_ id: String) -> PhysiquePose? { all.first { $0.id == id } }

    /// Poses to film for the muscles you trained: front relaxed, every pose showing one of them, then side and back. At most 6.
    static func plan(for muscles: [String]) -> [PhysiquePose] {
        let want = Set(muscles.map(PhotoTag.forMuscle))
        // Poses showing the most of what you trained come first.
        let flexes = all.filter { p in p.id.contains("-") && (want.isEmpty || !want.isDisjoint(with: p.tags)) }
            .enumerated().sorted { (-want.intersection($0.element.tags).count, $0.offset) < (-want.intersection($1.element.tags).count, $1.offset) }
            .prefix(4).map(\.element)
        let chosen = Set(flexes.map(\.id))
        var out = [all[0]] + all.filter { chosen.contains($0.id) }
        for id in ["side", "back"] where out.count < 6 { if let p = named(id) { out.append(p) } }
        return out
    }
}

// MARK: - Rep counting from a camera

/// Counts reps from joint angles (degrees) streamed from body pose, one stream per joint.
/// A rep is a full swing: down below 35% of the range seen so far, then back past 65% (counted on the way back).
/// The joint that moves the most (elbow for presses and curls, knee for squats) is the one that counts.
struct RepCounter {
    private struct Track { var lo = Double.infinity, hi = -Double.infinity, low = false, reps = 0 }
    private var tracks: [String: Track] = [:]
    /// Smallest swing that counts as movement, so breathing and wobble don't.
    static let minRange = 35.0

    mutating func add(_ angles: [String: Double]) {
        for (joint, a) in angles {
            var t = tracks[joint] ?? Track()
            t.lo = min(t.lo, a); t.hi = max(t.hi, a)
            let range = t.hi - t.lo
            if range >= Self.minRange {
                let pos = (a - t.lo) / range
                if pos < 0.35 { t.low = true } else if pos > 0.65 && t.low { t.low = false; t.reps += 1 }
            }
            tracks[joint] = t
        }
    }

    /// Swing of the joint being counted (degrees).
    var range: Double { tracks.values.map { $0.hi - $0.lo }.max() ?? 0 }

    /// Reps on the joint with the biggest range of motion.
    var reps: Int { tracks.values.max { ($0.hi - $0.lo) < ($1.hi - $1.lo) }?.reps ?? 0 }
    /// The joint being counted, for the on-screen hint.
    var joint: String? { tracks.filter { $0.value.hi - $0.value.lo >= Self.minRange }.max { ($0.value.hi - $0.value.lo) < ($1.value.hi - $1.value.lo) }?.key }
}

// MARK: - Best progress shot

enum BestShot {
    struct Candidate { let index: Int; let score: Double; let date: Date; let starred: Bool }
    /// Bests older than this (counted back from your newest photo) drop out.
    static let window: TimeInterval = 42 * 86_400
    /// A shot from your latest session replaces the best if it scores at least this share of it.
    static let closeEnough = 0.8

    /// Your ★ wins; otherwise the latest session's best shot if it's close enough, else the best in the window.
    static func pick(_ c: [Candidate], newest: Date) -> Int? {
        if let s = c.filter(\.starred).max(by: { $0.date < $1.date }) { return s.index }
        let recent = c.filter { $0.date > newest.addingTimeInterval(-window) }
        guard let best = recent.max(by: { ($0.score, $0.date) < ($1.score, $1.date) }),
              let lastDate = recent.map(\.date).max() else { return nil }
        let lastDay = Calendar.current.startOfDay(for: lastDate)
        guard let latest = recent.filter({ $0.date >= lastDay }).max(by: { $0.score < $1.score }) else { return best.index }
        return latest.score >= best.score * closeEnough ? latest.index : best.index
    }
}

// MARK: - Exercise search

/// Gym shorthand in search: "RDL", "OHP", "DB press", "BB row", or the first letters of the name ("IDP").
enum ExerciseSearch {
    static let shorthand: [String: String] = [
        "rdl": "romanian deadlift", "sldl": "single-leg romanian deadlift", "slrdl": "single-leg romanian deadlift",
        "ohp": "overhead press", "bss": "bulgarian split squat", "cgbp": "close-grip bench", "cg": "close-grip",
        "bp": "bench press", "dl": "deadlift", "ht": "hip thrust", "lp": "leg press", "lpd": "lat pulldown", "pd": "pulldown",
        "pu": "pull-up", "cu": "chin-up", "fp": "face pull", "lr": "lateral raise", "lat raise": "lateral raise",
        "db": "dumbbell", "dbs": "dumbbell", "bb": "barbell", "kb": "kettlebell", "ez": "ez bar", "sm": "smith",
        "tbar": "t-bar", "pec fly": "fly", "skulls": "skull crusher", "abs": "crunch",
    ]

    /// "Incline Dumbbell Press" → "idp".
    static func initials(_ name: String) -> String {
        name.lowercased().split { $0 == " " || $0 == "-" }.compactMap(\.first).map(String.init).joined()
    }

    static func matches(_ name: String, _ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        let n = name.lowercased()
        if n.contains(q) || initials(name) == q.replacingOccurrences(of: " ", with: "") { return true }
        if let full = shorthand[q], n.contains(full) { return true }
        // Word by word, so "db incline" finds Incline Dumbbell Press.
        return q.split(separator: " ").allSatisfy { w in n.contains(shorthand[String(w)] ?? String(w)) }
    }
}

/// Bodyweight moves log reps only; any weight on the set is *added* load (weighted pull-up, dip belt…).
enum Bodyweight {
    static let equipment: Set<String> = ["Pull-up bar"]
    /// Bodyweight moves by name (machines like Seated Calf Raise have no equipment listed but are loaded, so equipment "" isn't enough).
    static let names: Set<String> = ["Bench Dip", "Inverted Row", "Incline Push-up", "Decline Push-up", "Assisted Dip",
                                     "Band-Assisted Pull-up", "Glute Bridge", "Dips", "Push-up", "Captain's Chair Knee Raise",
                                     "Decline Sit-up", "Copenhagen Plank", "Nordic Curl", "Wall Push-up", "Knee Push-up",
                                     "Diamond Push-up", "Pike Push-up", "Bodyweight Squat", "Split Squat", "Dead Bug", "Plank",
                                     "Side Plank", "Hollow Body Hold", "L-Sit", "Ab Wheel Rollout", "Reverse Crunch", "Russian Twist",
                                     "Neck Curl", "Neck Extension"]
    static func check(_ name: String, equipment: String) -> Bool { self.equipment.contains(equipment) || names.contains(name) }
    /// "BW", "BW + 25", or plain "185" for loaded lifts.
    static func label(_ weight: Double, bodyweight: Bool) -> String {
        guard bodyweight else { return fmtWeight(weight) }
        return weight > 0 ? "BW + \(fmtWeight(weight))" : "BW"
    }
}

/// What you can say while voice logging is on. Parsing only; WorkoutView applies it.
enum VoiceCommand: Equatable {
    case log(reps: Int?, weight: Double?)
    case skipRest, addSet, undo

    private static let words: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "to": 2, "too": 2, "three": 3, "four": 4, "for": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40,
        "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90, "hundred": 100,
    ]

    /// Splits speech into tokens, turning number words into digits ("one eighty five" → 185, "twenty five" → 25).
    static func tokens(_ text: String) -> [String] {
        let raw = text.lowercased().replacingOccurrences(of: "-", with: " ")
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".")).inverted).filter { !$0.isEmpty }
        var out: [String] = []
        var i = 0
        func isNum(_ s: String) -> Int? { Int(s) ?? words[s] }
        while i < raw.count {
            let w = raw[i]
            // "to"/"too"/"for" are only numbers right before "reps", or after "at"/"with".
            if ["to", "too", "for"].contains(w) {
                let next = i + 1 < raw.count ? raw[i + 1] : ""
                let prev = i > 0 ? raw[i - 1] : ""
                if !(next.hasPrefix("rep") || ["at", "with"].contains(prev)) { out.append(w); i += 1; continue }
            }
            if Double(w) != nil, Int(w) == nil { out.append(w); i += 1; continue }   // "182.5"
            guard var n = isNum(w) else { out.append(w); i += 1; continue }
            i += 1
            // "one eighty five" / "two twenty five": a single digit then a 2-digit number = hundreds.
            if n < 10, i < raw.count, let m = isNum(raw[i]), m >= 10, m < 100, words[raw[i]] != nil || raw[i].count == 2 {
                n = n * 100 + m; i += 1
                if m % 10 == 0, i < raw.count, let k = isNum(raw[i]), k < 10 { n += k; i += 1 }
            } else if n >= 20, n < 100, n % 10 == 0, i < raw.count, let k = words[raw[i]], k < 10 {
                n += k; i += 1   // "twenty five"
            } else if n < 10, i < raw.count, raw[i] == "hundred" {
                n *= 100; i += 1
            }
            out.append(String(n))
        }
        return out
    }

    static func parse(_ text: String) -> VoiceCommand? {
        let t = tokens(text)
        let s = " " + t.joined(separator: " ") + " "
        if s.contains(" undo ") || s.contains(" undo that ") { return .undo }
        if s.contains(" skip rest ") || s.contains(" end rest ") || s.contains(" stop rest ") || s.contains(" stop timer ") { return .skipRest }
        if s.contains(" add set ") || s.contains(" add a set ") || s.contains(" another set ") { return .addSet }
        let nums = t.indices.compactMap { i in Double(t[i]).map { (i, $0) } }
        func at(_ word: String) -> Int? { t.firstIndex(of: word) }
        // "8 at 185", "8 reps at 185", "8 with 185", "185 for 8"
        for link in ["at", "with", "times", "x"] {
            if let k = at(link), let a = nums.last(where: { $0.0 < k }), let b = nums.first(where: { $0.0 > k }) {
                // Reps first ("8 at 185"), unless it's clearly weight first ("185 x 8").
                let weightFirst = a.1 > 30 && b.1 <= 30
                return weightFirst ? .log(reps: Int(b.1), weight: a.1) : .log(reps: Int(a.1), weight: b.1)
            }
        }
        if let k = at("for"), let a = nums.last(where: { $0.0 < k }), let b = nums.first(where: { $0.0 > k }) {
            // "185 for 8" = weight for reps; "8 reps for 185" = the other way round.
            let repsFirst = t[..<k].contains { $0.hasPrefix("rep") }
            return repsFirst ? .log(reps: Int(a.1), weight: b.1) : .log(reps: Int(b.1), weight: a.1)
        }
        // "10 reps", "did 10"
        if let k = t.firstIndex(where: { $0.hasPrefix("rep") }), let r = nums.last(where: { $0.0 < k }) { return .log(reps: Int(r.1), weight: nil) }
        if let k = at("did"), let r = nums.first(where: { $0.0 > k }) { return .log(reps: Int(r.1), weight: nil) }
        // "set done", "done", "log it", "finished"
        let done = [" done ", " log it ", " log set ", " log the set ", " finished ", " got it ", " that s it "]
        if done.contains(where: { s.contains($0) }) || s.contains(" set dumb ") || s.contains(" set don ") { return .log(reps: nil, weight: nil) }
        return nil
    }
}

/// Live posing feedback: what to fix for the pose you're aiming for, from a body read. nil = looks right.
enum PoseCoach {
    static func fix(target: String, read: PoseRead?) -> String? {
        guard let read, read.quality > 0.2 else { return "Step back so your whole upper body is in frame" }
        if read.framing < 0.45 { return "Step back and centre yourself in the frame" }
        let p = read.points
        func j(_ k: String) -> (x: Double, y: Double)? { p[k].map { ($0[0], $0[1]) } }
        let ls = j("left_shoulder_1_joint"), rs = j("right_shoulder_1_joint")
        let le = j("left_forearm_joint"), re = j("right_forearm_joint")
        let lw = j("left_hand_joint"), rw = j("right_hand_joint")
        let lh = j("left_upLeg_joint"), rh = j("right_upLeg_joint")
        let head = j("head_joint")
        let shY = [ls?.y, rs?.y].compactMap { $0 }.max() ?? 0.7
        let hipY = [lh?.y, rh?.y].compactMap { $0 }.min()
        let torso = hipY.map { max(shY - $0, 0.05) } ?? 0.3
        let elbows = [le, re].compactMap { $0 }, wrists = [lw, rw].compactMap { $0 }
        let mid = [ls?.x, rs?.x].compactMap { $0 }.reduce(0, +) / Double(max(1, [ls, rs].compactMap { $0 }.count))
        let shW = ls.flatMap { a in rs.map { abs(a.x - $0.x) } } ?? 0.2

        switch target {
        case "front-double", "back-double":
            if elbows.contains(where: { $0.y < shY - torso * 0.15 }) { return "Raise your elbows up to shoulder height" }
            if zip([le, re], [lw, rw]).contains(where: { e, w in e != nil && w != nil && w!.y < e!.y }) { return "Bring your fists up by your ears" }
            if target == "front-double", let h = head, h.y < shY + torso * 0.08 { return "Chest up, chin up" }
        case "front-victory", "back-victory":
            if let h = head, wrists.contains(where: { $0.y < h.y }) { return "Reach your fists higher, above your head" }
            if zip([le, re], [lw, rw]).contains(where: { e, w in e != nil && w != nil && abs(w!.x - mid) < abs(e!.x - mid) }) {
                return "Open your arms out into a V"
            }
        case "front-spread", "back-spread":
            if let hy = hipY, wrists.contains(where: { $0.y > hy + torso * 0.45 }) { return "Fists down on your hips" }
            if elbows.count == 2, elbows.map({ abs($0.x - mid) }).min()! < shW * 0.6 { return "Push your elbows out wider" }
        case "front-crab":
            if wrists.contains(where: { abs($0.x - mid) > shW * 0.6 }) { return "Bring your fists together in front of your waist" }
            if wrists.contains(where: { $0.y > shY - torso * 0.2 }) { return "Drop your fists lower, in front of your belly" }
        case "side-chest":
            if wrists.count == 2, hypot(wrists[0].x - wrists[1].x, wrists[0].y - wrists[1].y) > shW * 0.8 { return "Grab your front wrist with your other hand" }
        case "abs-thigh":
            if let h = head, wrists.contains(where: { $0.y < h.y - torso * 0.1 }) { return "Hands behind your head" }
        case "front", "back":
            if let a = ls, let b = rs, abs(a.y - b.y) > torso * 0.1 { return "Level your shoulders" }
            if wrists.contains(where: { abs($0.x - mid) < shW * 0.45 }) { return "Arms slightly out from your sides" }
        default: break
        }
        // Reading a different named pose than the one asked for.
        if read.isPose, read.label != target, let want = PhysiquePose.named(target) {
            return "That looks like \(PhysiquePose.named(read.label)?.name.lowercased() ?? "another pose"). \(want.cue.components(separatedBy: ". ").first ?? "")"
        }
        return nil
    }
}

/// Exercise you didn't plan but probably want next: same muscles as today first, then the ones you like and use most.
enum QuickAdd {
    static func suggest(workoutMuscles: [String], inWorkout: Set<String>, liked: [String], recent: [String],
                        library: [(name: String, muscle: String)], limit: Int = 8) -> [String] {
        var out: [String] = []
        func add(_ n: String) { if !inWorkout.contains(n), !out.contains(n), out.count < limit { out.append(n) } }
        let muscles = Set(workoutMuscles)
        recent.filter { n in library.first { $0.name == n }.map { muscles.contains($0.muscle) } ?? false }.forEach(add)
        liked.filter { n in library.first { $0.name == n }.map { muscles.contains($0.muscle) } ?? false }.forEach(add)
        recent.forEach(add)
        library.filter { muscles.contains($0.muscle) }.map(\.name).forEach(add)
        return out
    }
}

/// Which saved workout to suggest: the one whose muscles have rested longest, so after a pull day you're pointed
/// at legs, not push you did the day before. Ties go to the normal rotation order.
enum NextWorkout {
    /// plans: each plan's name and the muscles its exercises train. last: when each muscle last did hard work.
    static func pick(_ plans: [(name: String, muscles: Set<String>)], last: [String: Date], rotationAfter: String?, now: Date = .now) -> String? {
        guard !plans.isEmpty else { return nil }
        // A plan is as ready as its least-rested muscle (capped at a week; never trained counts as a week).
        func ready(_ m: Set<String>) -> Double {
            let main = m.filter { majorMuscles.contains($0) || ["Glutes", "Calves"].contains($0) }
            let use = main.isEmpty ? m : main
            return use.map { min(7 * 86_400, last[$0].map { now.timeIntervalSince($0) } ?? 7 * 86_400) }.min() ?? 0
        }
        let order: [Int] = {
            guard let r = rotationAfter, let i = plans.firstIndex(where: { $0.name == r }) else { return Array(plans.indices) }
            return (1...plans.count).map { (i + $0) % plans.count }
        }()
        // Round to 6 h so "rested about the same" falls back to rotation order.
        return order.max { a, b in
            let ra = (ready(plans[a].muscles) / 21_600).rounded(), rb = (ready(plans[b].muscles) / 21_600).rounded()
            return ra != rb ? ra < rb : (order.firstIndex(of: a)! > order.firstIndex(of: b)!)
        }.map { plans[$0].name }
    }
}

/// An easier option for any exercise: the next step down a bodyweight ladder, else the same movement on more stable
/// equipment (barbell → dumbbells → machine or cable).
enum Easier {
    static func rank(_ equipment: String) -> Int {
        switch equipment {
        case "Barbell", "EZ bar", "Squat rack": return 3
        case "Dumbbells", "Kettlebells", "Pull-up bar", "": return 2
        default: return 1   // machines, cables, Smith, bands
        }
    }

    typealias Option = (name: String, muscle: String, pattern: String, equipment: String)

    static func pick(_ ex: Option, from all: [Option], has: (String) -> Bool) -> String? {
        if let e = Progressions.easier(than: ex.name), all.contains(where: { $0.name == e }), has(all.first { $0.name == e }?.equipment ?? "") { return e }
        let r = rank(ex.equipment)
        let same = all.filter { $0.name != ex.name && $0.muscle == ex.muscle && has($0.equipment) && rank($0.equipment) < r }
        return (same.filter { $0.pattern == ex.pattern } + same).first?.name
    }
}

extension Equipment {
    /// Planet Fitness-style gyms: machines, Smith, cables and dumbbells, but no free barbells or racks.
    static let noBarbells = all.filter { !["Barbell", "Squat rack", "EZ bar"].contains($0) }

    /// A starting equipment list guessed from the gym's name, or nil when the name says nothing.
    static func preset(forGym name: String) -> [String]? {
        let n = name.lowercased()
        if n.contains("planet fitness") || n.hasPrefix("pf ") || n == "pf" || n.contains(" pf ") { return noBarbells }
        return nil
    }
}

/// Form feedback while the camera counts reps: what to fix on the rep just done, from joint angles over that rep.
enum FormCoach {
    /// Extremes over one rep (angles in degrees, positions in Vision 0–1 units, y up).
    struct Rep {
        var minKnee = 180.0, minHip = 180.0, minElbow = 180.0, maxElbow = 0.0
        var minBodyLine = 180.0          // shoulder–hip–ankle
        var minKneeGap = 9.0             // knee distance ÷ ankle distance (front view); < 0.8 = knees caving
        var maxElbowDrift = 0.0          // elbow ahead of shoulder ÷ upper-arm length
        var maxWristAboveShoulder = -9.0 // ÷ torso length
        var maxChinOverHands = -9.0      // nose above wrists ÷ torso length (pull-ups)
        var range = 0.0                  // swing of the counted joint
    }

    /// The first thing to fix, or nil for a good rep. `pattern` is the exercise's movement pattern.
    static func cue(pattern: String, rep r: Rep) -> String? {
        if r.range > 0 && r.range < 50 { return "Use your full range of motion" }
        switch pattern {
        case "squat", "lunge":
            if r.minKnee > 100 { return "Go deeper: hips down to knee height" }
            if r.minKneeGap < 0.8 { return "Push your knees out over your toes" }
        case "hinge":
            if r.minHip > 140 { return "Push your hips further back" }
            if r.minKnee < 110 { return "Less knee bend: hinge at the hips" }
        case "thrust":
            if r.minHip < 150 && r.range < 60 { return "Drive your hips all the way up" }
        case "pushup":
            if r.minBodyLine < 160 { return "Keep your hips in line with your shoulders" }
            if r.minElbow > 110 { return "Lower your chest closer to the floor" }
            if r.maxElbow < 155 { return "Lock your arms out at the top" }
        case "bench", "dip":
            if r.minElbow > 100 { return pattern == "dip" ? "Dip lower: upper arms to parallel" : "Bring the weight lower, to your chest" }
            if r.maxElbow < 155 { return "Lock out at the top" }
        case "press":
            if r.maxElbow < 155 { return "Press all the way up and lock out" }
            if r.minElbow > 100 { return "Lower to about chin height" }
        case "pull":
            if r.maxChinOverHands < 0 { return "Pull until your chin clears the bar" }
            if r.maxElbow < 150 { return "Straighten your arms at the bottom" }
        case "row", "seatrow":
            if r.minElbow > 100 { return "Pull further: elbows past your body" }
        case "curl":
            if r.maxElbowDrift > 0.5 { return "Pin your elbows to your sides" }
            if r.maxElbow < 140 { return "Lower all the way down" }
        case "raise":
            if r.maxWristAboveShoulder > 0.15 { return "Stop at shoulder height" }
            if r.maxWristAboveShoulder < -0.25 { return "Raise to shoulder height" }
        case "push", "overhead", "skull":
            if r.maxElbow < 150 { return "Straighten your arms fully" }
        default: break
        }
        return nil
    }
}

/// Learns your poses from your own corrections: each photo's body shape is a point; a photo Lifta labelled itself takes
/// the pose of the nearest photos you labelled by hand, when they're close and agree. Rules handle everything else.
enum PoseKNN {
    static let joints = ["head_joint", "left_eye_joint", "right_eye_joint", "left_shoulder_1_joint", "right_shoulder_1_joint",
                         "left_forearm_joint", "right_forearm_joint", "left_hand_joint", "right_hand_joint",
                         "left_upLeg_joint", "right_upLeg_joint", "left_leg_joint", "right_leg_joint", "left_foot_joint", "right_foot_joint"]

    /// Per joint: x, y relative to the shoulders' midpoint in torso lengths, and 1/0 for seen. Empty when no shoulders.
    static func features(_ points: [String: [Double]]) -> [Double] {
        let s = ["left_shoulder_1_joint", "right_shoulder_1_joint"].compactMap { points[$0] }
        guard !s.isEmpty else { return [] }
        let cx = s.map { $0[0] }.reduce(0, +) / Double(s.count), cy = s.map { $0[1] }.reduce(0, +) / Double(s.count)
        let hips = ["left_upLeg_joint", "right_upLeg_joint"].compactMap { points[$0] }
        let hy = hips.isEmpty ? cy - 0.3 : hips.map { $0[1] }.reduce(0, +) / Double(hips.count)
        let scale = max(cy - hy, 0.05)
        return joints.flatMap { j -> [Double] in
            guard let p = points[j] else { return [0, 0, 0] }
            return [(p[0] - cx) / scale, (p[1] - cy) / scale, 1]
        }
    }

    /// Mean distance over joints seen in both, plus a penalty for each joint seen in only one (front vs back shows here).
    static func distance(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var sum = 0.0, n = 0.0
        for i in stride(from: 0, to: a.count, by: 3) {
            let sa = a[i + 2] > 0, sb = b[i + 2] > 0
            if sa && sb { sum += hypot(a[i] - b[i], a[i + 1] - b[i + 1]); n += 1 }
            else if sa != sb { sum += i == 0 ? 4 : 1; n += 1 }   // face seen in one only = facing the other way: strong signal
        }
        return n == 0 ? .infinity : sum / n
    }

    /// The pose of the nearest hand-labelled examples, if they're close enough and agree.
    static func classify(_ f: [Double], examples: [(features: [Double], pose: String)], k: Int = 3, maxDistance: Double = 0.45) -> String? {
        guard !f.isEmpty else { return nil }
        let near = examples.map { (d: distance(f, $0.features), pose: $0.pose) }.filter { $0.d <= maxDistance }.sorted { $0.d < $1.d }.prefix(k)
        guard let first = near.first else { return nil }
        let votes = Dictionary(grouping: near, by: { $0.pose }).mapValues { $0.count }
        let best = votes.max { ($0.value, $0.key == first.pose ? 1 : 0) < ($1.value, $1.key == first.pose ? 1 : 0) }
        // One example must be very close; several must mostly agree.
        if near.count == 1 { return first.d <= maxDistance * 0.7 ? first.pose : nil }
        return (best?.value ?? 0) * 2 > near.count ? best?.key : nil
    }

    static let legTags: Set<String> = ["Quads", "Hamstrings", "Glutes", "Calves", "Legs"]

    /// A pose's tags, keeping leg tags only if the photo already had them (so pants don't turn into "Quads").
    static func tags(for p: PhysiquePose, keepingLegsFrom old: [String]) -> [String] {
        p.tags.filter { !legTags.contains($0) || old.contains($0) } + old.filter { legTags.contains($0) && !p.tags.contains($0) }
    }
}
