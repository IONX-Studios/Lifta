import Foundation
import SwiftData

enum Equipment {
    static let all = ["Barbell", "Dumbbells", "Cables", "Smith machine", "Squat rack", "Flat bench", "Incline bench", "Leg press",
                      "Hack squat", "Leg curl", "Leg extension", "Pec deck", "Lat pulldown", "Chest press", "Pull-up bar", "EZ bar",
                      "Kettlebells", "Bands"]
    /// Same weight everywhere, never calibrated.
    static let free: Set<String> = ["Barbell", "Dumbbells", "Squat rack", "Flat bench", "Incline bench", "Pull-up bar", "EZ bar", "Kettlebells", "Bands"]

    static func icon(_ e: String) -> String {
        switch e {
        case "Barbell", "EZ bar", "Dumbbells", "Kettlebells": return "dumbbell"
        case "Cables", "Lat pulldown", "Bands": return "cable.connector"
        case "Flat bench", "Incline bench": return "bed.double"
        case "Pull-up bar": return "figure.climbing"
        default: return "gearshape.2"
        }
    }
}

/// The big muscles every plan trains; weekly targets are shown for these.
let majorMuscles = ["Chest", "Back", "Shoulders", "Quads", "Hamstrings", "Triceps", "Biceps"]
let muscleOrder = majorMuscles + ["Abs", "Obliques", "Forearms", "Grip", "Calves", "Glutes", "Traps", "Adductors", "Neck"]

enum Seed {
    // name, muscle, equipment, rest, compound, pattern
    static let library: [(String, String, String, Int, Bool, String)] = [
        ("Barbell Bench Press", "Chest", "Barbell", 180, true, "bench"),
        ("Incline Dumbbell Press", "Chest", "Dumbbells", 150, true, "bench"),
        ("Machine Chest Press", "Chest", "Chest press", 120, true, "bench"),
        ("Cable Fly", "Chest", "Cables", 90, false, "fly"),
        ("Pec Deck", "Chest", "Pec deck", 90, false, "fly"),
        ("Overhead Press", "Shoulders", "Barbell", 180, true, "press"),
        ("Cable Lateral Raise", "Shoulders", "Cables", 75, false, "raise"),
        ("Dumbbell Lateral Raise", "Shoulders", "Dumbbells", 75, false, "raise"),
        ("Cable Pushdown", "Triceps", "Cables", 75, false, "push"),
        ("Overhead Cable Extension", "Triceps", "Cables", 75, false, "overhead"),
        ("Skull Crusher", "Triceps", "EZ bar", 90, false, "skull"),
        ("Lat Pulldown", "Back", "Lat pulldown", 120, true, "pull"),
        ("Pull-up", "Back", "Pull-up bar", 150, true, "pull"),
        ("Barbell Row", "Back", "Barbell", 150, true, "row"),
        ("Seated Cable Row", "Back", "Cables", 120, true, "seatrow"),
        ("EZ Bar Curl", "Biceps", "EZ bar", 90, false, "curl"),
        ("Incline Dumbbell Curl", "Biceps", "Dumbbells", 75, false, "curl"),
        ("Back Squat", "Quads", "Squat rack", 210, true, "squat"),
        ("Hack Squat", "Quads", "Hack squat", 180, true, "squat"),
        ("Leg Press", "Quads", "Leg press", 150, true, "squat"),
        ("Leg Extension", "Quads", "Leg extension", 90, false, "legext"),
        ("Romanian Deadlift", "Hamstrings", "Barbell", 180, true, "hinge"),
        ("Seated Leg Curl", "Hamstrings", "Leg curl", 90, false, "seatcurl"),
        ("Incline Barbell Bench", "Chest", "Barbell", 180, true, "bench"),
        ("Dumbbell Bench Press", "Chest", "Dumbbells", 150, true, "bench"),
        ("Smith Incline Press", "Chest", "Smith machine", 150, true, "bench"),
        ("Dips", "Chest", "Pull-up bar", 120, true, "dip"),
        ("Low-to-High Cable Fly", "Chest", "Cables", 90, false, "fly"),
        ("Push-up", "Chest", "", 60, false, "pushup"),
        ("Seated Dumbbell Press", "Shoulders", "Dumbbells", 150, true, "press"),
        ("Machine Shoulder Press", "Shoulders", "Chest press", 120, true, "press"),
        ("Rear Delt Fly", "Shoulders", "Pec deck", 75, false, "rearfly"),
        ("Face Pull", "Shoulders", "Cables", 75, false, "facepull"),
        ("Cable Y-Raise", "Shoulders", "Cables", 75, false, "raise"),
        ("Upright Row", "Shoulders", "EZ bar", 90, false, "uprow"),
        ("Rope Overhead Extension", "Triceps", "Cables", 75, false, "overhead"),
        ("Close-Grip Bench", "Triceps", "Barbell", 150, true, "bench"),
        ("Dumbbell Kickback", "Triceps", "Dumbbells", 60, false, "push"),
        ("JM Press", "Triceps", "Smith machine", 120, true, "bench"),
        ("Chest-Supported Row", "Back", "Dumbbells", 120, true, "row"),
        ("T-Bar Row", "Back", "Barbell", 150, true, "row"),
        ("Single-Arm Pulldown", "Back", "Cables", 90, false, "pull"),
        ("Straight-Arm Pulldown", "Back", "Cables", 75, false, "pull"),
        ("Deadlift", "Back", "Barbell", 240, true, "hinge"),
        ("Shrug", "Back", "Dumbbells", 75, false, "shrug"),
        ("Preacher Curl", "Biceps", "EZ bar", 90, false, "curl"),
        ("Hammer Curl", "Biceps", "Dumbbells", 75, false, "curl"),
        ("Cable Curl", "Biceps", "Cables", 75, false, "curl"),
        ("Bayesian Curl", "Biceps", "Cables", 75, false, "curl"),
        ("Spider Curl", "Biceps", "Dumbbells", 75, false, "curl"),
        ("Front Squat", "Quads", "Squat rack", 210, true, "squat"),
        ("Bulgarian Split Squat", "Quads", "Dumbbells", 120, true, "lunge"),
        ("Smith Squat", "Quads", "Smith machine", 150, true, "squat"),
        ("Walking Lunge", "Quads", "Dumbbells", 120, true, "lunge"),
        ("Goblet Squat", "Quads", "Dumbbells", 90, true, "squat"),
        ("Lying Leg Curl", "Hamstrings", "Leg curl", 90, false, "legcurl"),
        ("Good Morning", "Hamstrings", "Barbell", 150, true, "hinge"),
        ("Hip Thrust", "Hamstrings", "Barbell", 150, true, "thrust"),
        ("Nordic Curl", "Hamstrings", "", 90, false, "nordic"),
        ("Kettlebell Swing", "Hamstrings", "Kettlebells", 90, true, "hinge"),
        // Smaller and niche muscles.
        ("Cable Crunch", "Abs", "Cables", 60, false, "hinge"),
        ("Hanging Leg Raise", "Abs", "Pull-up bar", 60, false, "legext"),
        ("Ab Wheel Rollout", "Abs", "", 60, false, "pushup"),
        ("Decline Sit-up", "Abs", "Flat bench", 60, false, "hinge"),
        ("Plank", "Abs", "", 45, false, "pushup"),
        ("Reverse Crunch", "Abs", "", 60, false, "legcurl"),
        ("Dead Bug", "Abs", "", 45, false, "legext"),
        ("Captain's Chair Knee Raise", "Abs", "Pull-up bar", 60, false, "dip"),
        ("Pallof Press", "Obliques", "Cables", 60, false, "press"),
        ("Cable Woodchopper", "Obliques", "Cables", 60, false, "row"),
        ("Russian Twist", "Obliques", "", 45, false, "row"),
        ("Side Plank", "Obliques", "", 45, false, "pushup"),
        ("Dumbbell Side Bend", "Obliques", "Dumbbells", 60, false, "shrug"),
        ("Wrist Curl", "Forearms", "Dumbbells", 60, false, "curl"),
        ("Reverse Wrist Curl", "Forearms", "Dumbbells", 60, false, "curl"),
        ("Reverse Curl", "Forearms", "EZ bar", 75, false, "curl"),
        ("Behind-the-Back Wrist Curl", "Forearms", "Barbell", 60, false, "curl"),
        ("Farmer's Carry", "Forearms", "Dumbbells", 90, true, "shrug"),
        ("Wrist Roller", "Forearms", "", 60, false, "raise"),
        ("Plate Pinch", "Grip", "", 60, false, "shrug"),
        ("Dead Hang", "Grip", "Pull-up bar", 60, false, "pull"),
        ("Hand Gripper", "Grip", "", 45, false, "curl"),
        ("Standing Calf Raise", "Calves", "Smith machine", 60, false, "squat"),
        ("Seated Calf Raise", "Calves", "", 60, false, "legext"),
        ("Leg Press Calf Raise", "Calves", "Leg press", 60, false, "legext"),
        ("Single-Leg Calf Raise", "Calves", "Dumbbells", 60, false, "squat"),
        ("Glute Bridge", "Glutes", "", 60, false, "thrust"),
        ("Cable Kickback", "Glutes", "Cables", 60, false, "thrust"),
        ("Hip Abduction", "Glutes", "", 60, false, "legext"),
        ("Step-up", "Glutes", "Dumbbells", 90, true, "lunge"),
        ("Barbell Shrug", "Traps", "Barbell", 75, false, "shrug"),
        ("Cable Shrug", "Traps", "Cables", 75, false, "shrug"),
        ("Rack Pull", "Traps", "Barbell", 180, true, "hinge"),
        ("Hip Adduction", "Adductors", "", 60, false, "legext"),
        ("Copenhagen Plank", "Adductors", "", 45, false, "pushup"),
        ("Sumo Squat", "Adductors", "Dumbbells", 90, true, "squat"),
        ("Neck Curl", "Neck", "", 45, false, "curl"),
        ("Neck Extension", "Neck", "", 45, false, "shrug"),
    ]

    struct Template {
        let name: String, meta: String, goals: [Goal]
        let days: [(String, [(String, Int)])]
    }

    static let templates: [Template] = [
        Template(name: "Push / Pull / Legs", meta: "3–6 days · hypertrophy", goals: [.hypertrophy, .recomp], days: [
            ("Push A", [("Barbell Bench Press", 3), ("Incline Dumbbell Press", 2), ("Cable Lateral Raise", 3), ("Cable Pushdown", 2)]),
            ("Pull A", [("Lat Pulldown", 3), ("Barbell Row", 3), ("EZ Bar Curl", 3)]),
            ("Legs A", [("Back Squat", 3), ("Romanian Deadlift", 3), ("Leg Extension", 2), ("Seated Leg Curl", 2)]),
        ]),
        Template(name: "Upper / Lower", meta: "4 days · balanced", goals: [.hypertrophy, .recomp, .fitness], days: [
            ("Upper", [("Barbell Bench Press", 3), ("Seated Cable Row", 3), ("Overhead Press", 2), ("Lat Pulldown", 2), ("EZ Bar Curl", 2), ("Cable Pushdown", 2)]),
            ("Lower", [("Back Squat", 3), ("Romanian Deadlift", 3), ("Leg Press", 2), ("Seated Leg Curl", 2)]),
        ]),
        Template(name: "Strength 5×5", meta: "3 days · linear progression", goals: [.strength], days: [
            ("5×5 A", [("Back Squat", 5), ("Barbell Bench Press", 5), ("Barbell Row", 5)]),
            ("5×5 B", [("Back Squat", 5), ("Overhead Press", 5), ("Romanian Deadlift", 3)]),
        ]),
        Template(name: "Full body", meta: "3 days · beginner friendly", goals: [.fitness, .recomp], days: [
            ("Full body", [("Leg Press", 3), ("Machine Chest Press", 3), ("Lat Pulldown", 3), ("Dumbbell Lateral Raise", 2), ("Seated Leg Curl", 2)]),
        ]),
    ]

    @MainActor static func ifNeeded(_ ctx: ModelContext) {
        // Add any library exercises this install doesn't have yet (keeps custom ones and likes).
        let have = Set(((try? ctx.fetch(FetchDescriptor<Exercise>())) ?? []).map(\.name))
        for e in library where !have.contains(e.0) {
            ctx.insert(Exercise(e.0, e.1, e.2, rest: e.3, compound: e.4, pattern: e.5))
        }
        // Older versions dated a workout from when it was created, not from its first set. Repair those dates.
        let photos = (try? ctx.fetch(FetchDescriptor<BodyLog>())) ?? []
        for w in (try? ctx.fetch(FetchDescriptor<Workout>())) ?? [] where w.end != nil {
            guard let first = w.allSets.compactMap(\.doneAt).min(), first.timeIntervalSince(w.start) > 3600 else { continue }
            for p in photos where p.workoutStart == w.start { p.workoutStart = first }
            w.start = first
        }
        // Keep built-in exercises on the latest animation.
        let patterns = Dictionary(library.map { ($0.0, $0.5) }, uniquingKeysWith: { a, _ in a })
        for ex in (try? ctx.fetch(FetchDescriptor<Exercise>())) ?? [] where !ex.isCustom {
            if let p = patterns[ex.name], p != ex.pattern { ex.pattern = p }
        }
        if (try? ctx.fetchCount(FetchDescriptor<Gym>())) == 0 {
            ctx.insert(Gym(name: "My gym", isBase: true))
        }
        if (try? ctx.fetchCount(FetchDescriptor<Plan>())) == 0 {
            use(templates[0], ctx)
        }
        try? ctx.save()
    }

    @MainActor static func use(_ t: Template, _ ctx: ModelContext) {
        for (name, items) in t.days {
            let plan = Plan(name: name, isCustom: false)
            ctx.insert(plan)
            for (i, item) in items.enumerated() {
                plan.items.append(PlanItem(exerciseName: item.0, sets: item.1, order: i))
            }
        }
    }
}
