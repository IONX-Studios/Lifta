#if DEBUG
import Foundation
import SwiftData

/// Ad capture only (branch `ad/screenshots`, never merged). Launched with `-adDemoSeed`, a fresh install
/// gets a sample 10-week Push/Pull/Legs log entered through the app's own models, so Home, Progress and
/// Ranks show what a regular user sees after two months. Every number on screen is computed by Lifta.
@MainActor enum AdDemo {
    nonisolated static var requested: Bool { ProcessInfo.processInfo.arguments.contains("-adDemoSeed") }
    nonisolated static var pro: Bool { ProcessInfo.processInfo.arguments.contains("-adProMode") }

    static func seedIfRequested(_ ctx: ModelContext) {
        guard requested else { return }
        let d = UserDefaults.standard
        d.set(true, forKey: Prefs.onboarded)
        d.set(Sex.male.rawValue, forKey: Prefs.sex)
        d.set(1997, forKey: Prefs.birthYear)
        d.set("5'11\"", forKey: Prefs.height)
        d.set("Alex", forKey: Prefs.profileName)
        d.set(Goal.hypertrophy.rawValue, forKey: Prefs.goal)
        d.set("My gym", forKey: Prefs.gym)
        d.set(3, forKey: Prefs.startMonth)
        d.set(2023, forKey: Prefs.startYear)
        d.set("pro", forKey: Prefs.experience)
        d.set(185.0, forKey: Prefs.goalWeight)
        if let t = ProcessInfo.processInfo.arguments.firstIndex(of: "-adTheme"), t + 1 < ProcessInfo.processInfo.arguments.count {
            d.set(ProcessInfo.processInfo.arguments[t + 1], forKey: AppTheme.key)
        }
        guard ((try? ctx.fetchCount(FetchDescriptor<Workout>())) ?? 0) == 0 else { return }

        let lib = Store.library(ctx)
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        // start weight (lb), added per week, reps, step to round to
        let prog: [String: (Double, Double, Int, Double)] = [
            "Barbell Bench Press": (165, 2.5, 8, 5), "Incline Dumbbell Press": (55, 1.0, 10, 5),
            "Cable Lateral Raise": (15, 0.6, 14, 2.5), "Cable Pushdown": (50, 1.5, 12, 5),
            "Lat Pulldown": (140, 2.5, 10, 5), "Barbell Row": (155, 2.5, 8, 5), "EZ Bar Curl": (65, 1.2, 10, 5),
            "Back Squat": (225, 5, 6, 5), "Romanian Deadlift": (205, 4, 8, 5), "Deadlift": (295, 5, 5, 5),
            "Leg Extension": (120, 2.5, 12, 5), "Seated Leg Curl": (100, 2.5, 12, 5),
        ]
        let days: [(String, [(String, Int)], Int)] = [
            ("Push A", [("Barbell Bench Press", 3), ("Incline Dumbbell Press", 3), ("Cable Lateral Raise", 3), ("Cable Pushdown", 3)], 5),
            ("Pull A", [("Lat Pulldown", 3), ("Barbell Row", 3), ("EZ Bar Curl", 3)], 3),
            ("Legs A", [("Back Squat", 3), ("Deadlift", 2), ("Romanian Deadlift", 2), ("Leg Extension", 2), ("Seated Leg Curl", 2)], 1),
        ]
        var seed: UInt64 = 7
        func jitter() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % 3) - 1 }

        for week in 0..<10 {
            for (name, items, base) in days {
                let ago = (9 - week) * 7 + base + (week == 9 ? 0 : 0)
                guard let day = cal.date(byAdding: .day, value: -ago, to: today),
                      var t = cal.date(bySettingHour: 18, minute: 5 + 7 * (week % 3), second: 0, of: day) else { continue }
                let w = Workout(name: name, gymName: "My gym", planName: name)
                w.start = t
                ctx.insert(w)
                for (i, item) in items.enumerated() {
                    guard let ex = lib[item.0], let p = prog[item.0] else { continue }
                    let e = WorkoutExercise(ex, order: i)
                    ctx.insert(e)
                    w.entries.append(e)
                    // steady progress with one flat week, rounded to plate steps
                    let wk = Double(week < 5 ? week : week - 1)
                    let raw = p.0 + p.1 * wk
                    let weight = (raw / p.3).rounded() * p.3
                    for s in 0..<item.1 {
                        let reps = max(3, p.2 - s + jitter())
                        let set = SetLog(order: s, weight: weight, reps: reps, rir: s == item.1 - 1 ? 1 : 2,
                                         prevText: "\(Int(weight)) × \(p.2)")
                        set.done = true
                        t = t.addingTimeInterval(Double(ex.restSeconds) + 50)
                        set.doneAt = t
                        set.restTaken = ex.restSeconds
                        ctx.insert(set)
                        e.sets.append(set)
                    }
                }
                w.end = t.addingTimeInterval(300)
                w.pump = ["Chest": 4, "Back": 4, "Quads": 4]
            }
            // weekly morning weigh-in: 176 → ~181 lb
            if let day = cal.date(byAdding: .day, value: -((9 - week) * 7 + 6), to: today) {
                let b = BodyLog(weight: 176 + Double(week) * 0.55 + Double(jitter()) * 0.3, photo: nil, tag: "Front")
                b.date = cal.date(bySettingHour: 7, minute: 30, second: 0, of: day) ?? day
                ctx.insert(b)
            }
        }
        // plans remember the latest top weights, like finishing real workouts does
        for plan in Store.all(Plan.self, ctx) {
            for item in plan.items {
                if let p = prog[item.exerciseName] { item.weight = ((p.0 + p.1 * 8) / p.3).rounded() * p.3 }
            }
        }
        try? ctx.save()
    }
}
#endif
