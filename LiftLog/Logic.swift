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
