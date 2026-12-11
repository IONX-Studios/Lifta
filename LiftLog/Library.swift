import Foundation

// Bodyweight, beginner and core exercises, and the easier → harder ladders that link them.
// Pure data and lookups: no UI, no storage. Covered by LogicTests.

extension Seed {
    // name, muscle, equipment, rest, compound, pattern
    static let more: [(String, String, String, Int, Bool, String)] = [
        // Push-up ladder and other bodyweight pressing
        ("Wall Push-up", "Chest", "", 45, false, "pushup"),
        ("Incline Push-up", "Chest", "Flat bench", 60, false, "pushup"),
        ("Knee Push-up", "Chest", "", 60, false, "pushup"),
        ("Decline Push-up", "Chest", "Flat bench", 75, false, "pushup"),
        ("Diamond Push-up", "Triceps", "", 75, false, "pushup"),
        ("Bench Dip", "Triceps", "Flat bench", 75, false, "dip"),
        ("Assisted Dip", "Chest", "Bands", 90, true, "dip"),
        ("Pike Push-up", "Shoulders", "", 90, true, "press"),
        ("Dumbbell Floor Press", "Chest", "Dumbbells", 120, true, "bench"),
        ("Arnold Press", "Shoulders", "Dumbbells", 120, true, "press"),
        ("Band Pull-Apart", "Shoulders", "Bands", 45, false, "rearfly"),
        // Pull-up ladder and rows
        ("Inverted Row", "Back", "Squat rack", 90, true, "row"),
        ("Band-Assisted Pull-up", "Back", "Bands", 120, true, "pull"),
        ("Negative Pull-up", "Back", "Pull-up bar", 120, true, "pull"),
        ("Chin-up", "Back", "Pull-up bar", 150, true, "pull"),
        ("Dumbbell Row", "Back", "Dumbbells", 90, true, "row"),
        ("Trap Bar Deadlift", "Back", "Barbell", 210, true, "hinge"),
        ("Sumo Deadlift", "Back", "Barbell", 240, true, "hinge"),
        // Legs
        ("Bodyweight Squat", "Quads", "", 60, true, "squat"),
        ("Box Squat", "Quads", "Squat rack", 180, true, "squat"),
        ("Split Squat", "Quads", "", 90, true, "lunge"),
        ("Reverse Lunge", "Quads", "Dumbbells", 90, true, "lunge"),
        ("Step-up", "Quads", "Dumbbells", 90, true, "lunge"),
        ("Glute Bridge", "Hamstrings", "", 60, false, "thrust"),
        ("Single-Leg Romanian Deadlift", "Hamstrings", "Dumbbells", 90, true, "hinge"),
        // Core
        ("Dead Bug", "Core", "", 45, false, "thrust"),
        ("Plank", "Core", "", 45, false, "pushup"),
        ("Side Plank", "Core", "", 45, false, "pushup"),
        ("Hollow Body Hold", "Core", "", 60, false, "thrust"),
        ("L-Sit", "Core", "", 75, false, "dip"),
        ("Hanging Knee Raise", "Core", "Pull-up bar", 60, false, "pull"),
        ("Hanging Leg Raise", "Core", "Pull-up bar", 75, false, "pull"),
        ("Cable Crunch", "Core", "Cables", 60, false, "hinge"),
        ("Ab Wheel Rollout", "Core", "", 75, false, "pushup"),
        ("Pallof Press", "Core", "Cables", 45, false, "press"),
    ]

    /// Logged in seconds instead of reps (the reps field holds seconds).
    static let holds: Set<String> = ["Plank", "Side Plank", "Hollow Body Hold", "L-Sit"]

    static let howTo: [String: String] = [
        "Knee Push-up": "Knees on the floor, hips in a straight line from knees to shoulders. Chest to the floor, then press.",
        "Incline Push-up": "Hands on a bench or box. The higher the hands, the easier it gets.",
        "Wall Push-up": "Hands on a wall at shoulder height, feet a step back. Keep your body straight.",
        "Negative Pull-up": "Jump or step to the top, then lower yourself as slowly as you can (3–5 seconds).",
        "Band-Assisted Pull-up": "Loop a band over the bar and put one knee or foot in it. Thicker band, more help.",
        "Inverted Row": "Bar in a rack at hip height. Hang under it, heels down, and row your chest to the bar.",
        "Plank": "Forearms down, body straight from head to heels. Squeeze glutes and brace. Log the seconds you hold.",
        "Hollow Body Hold": "Lie on your back, lower back pressed down, arms and legs straight and off the floor. Log seconds.",
        "L-Sit": "Hands on parallettes or a bench, lift your legs straight out in front. Tuck your knees to make it easier.",
        "Dead Bug": "On your back, arms up, knees over hips. Lower the opposite arm and leg slowly, keeping your back flat.",
    ]
}

/// Easier and harder versions of a movement, so "too hard?" always has an answer.
enum Progressions {
    /// Each ladder runs easiest → hardest.
    static let ladders: [[String]] = [
        ["Wall Push-up", "Incline Push-up", "Knee Push-up", "Push-up", "Decline Push-up"],
        ["Inverted Row", "Band-Assisted Pull-up", "Negative Pull-up", "Chin-up", "Pull-up"],
        ["Bench Dip", "Assisted Dip", "Dips"],
        ["Bodyweight Squat", "Goblet Squat", "Box Squat", "Back Squat"],
        ["Split Squat", "Reverse Lunge", "Walking Lunge", "Bulgarian Split Squat"],
        ["Glute Bridge", "Hip Thrust"],
        ["Kettlebell Swing", "Trap Bar Deadlift", "Deadlift"],
        ["Single-Leg Romanian Deadlift", "Romanian Deadlift"],
        ["Machine Chest Press", "Dumbbell Bench Press", "Barbell Bench Press"],
        ["Pike Push-up", "Machine Shoulder Press", "Seated Dumbbell Press", "Overhead Press"],
        ["Lying Leg Curl", "Nordic Curl"],
        ["Dead Bug", "Plank", "Hollow Body Hold", "L-Sit"],
        ["Hanging Knee Raise", "Hanging Leg Raise"],
        ["Diamond Push-up", "Close-Grip Bench"],
    ]

    static func ladder(for name: String) -> [String]? { ladders.first { $0.contains(name) } }

    static func easier(than name: String) -> String? {
        guard let l = ladder(for: name), let i = l.firstIndex(of: name), i > 0 else { return nil }
        return l[i - 1]
    }

    static func harder(than name: String) -> String? {
        guard let l = ladder(for: name), let i = l.firstIndex(of: name), i < l.count - 1 else { return nil }
        return l[i + 1]
    }

    /// Hit the top of the rep range on every working set in the last two sessions: time to move up a step.
    static func readyToMoveUp(lastTwoSessions: [[Int]], topOfRange: Int) -> Bool {
        lastTwoSessions.count == 2 && lastTwoSessions.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0 >= topOfRange } }
    }
}

/// Start-from-a-split: build a workout from slots, each a list of exercises in order of preference.
/// The first one your gym has (and that fits "bodyweight only") fills the slot.
enum Splits {
    enum Kind: String, CaseIterable, Identifiable {
        case push = "Push", pull = "Pull", legs = "Legs", upper = "Upper", lower = "Lower", full = "Full body"
        var id: String { rawValue }
        var muscles: [String] {
            switch self {
            case .push: return ["Chest", "Shoulders", "Triceps"]
            case .pull: return ["Back", "Biceps", "Shoulders"]
            case .legs: return ["Quads", "Hamstrings", "Core"]
            case .upper: return ["Chest", "Back", "Shoulders"]
            case .lower: return ["Quads", "Hamstrings", "Core"]
            case .full: return ["Quads", "Chest", "Back"]
            }
        }
        var blurb: String {
            switch self {
            case .push: return "Chest · Shoulders · Tris"
            case .pull: return "Back · Biceps · Rear delts"
            case .legs: return "Quads · Hams · Glutes"
            case .upper: return "Push + pull, one day"
            case .lower: return "Squat + hinge day"
            case .full: return "Beginner friendly"
            }
        }
    }

    enum Length: Int, CaseIterable, Identifiable {
        case short = 35, normal = 55, long = 75
        var id: Int { rawValue }
        var slots: Int { self == .short ? 4 : self == .normal ? 5 : 7 }
    }

    static let bench = ["Barbell Bench Press", "Dumbbell Bench Press", "Machine Chest Press", "Push-up", "Knee Push-up"]
    static let incline = ["Incline Dumbbell Press", "Incline Barbell Bench", "Smith Incline Press", "Decline Push-up"]
    static let ohp = ["Seated Dumbbell Press", "Overhead Press", "Machine Shoulder Press", "Pike Push-up"]
    static let lateral = ["Cable Lateral Raise", "Dumbbell Lateral Raise"]
    static let triceps = ["Cable Pushdown", "Skull Crusher", "Dumbbell Kickback", "Diamond Push-up", "Bench Dip"]
    static let fly = ["Cable Fly", "Pec Deck", "Low-to-High Cable Fly"]
    static let vertical = ["Pull-up", "Lat Pulldown", "Band-Assisted Pull-up", "Negative Pull-up"]
    static let row = ["Chest-Supported Row", "Barbell Row", "Seated Cable Row", "Dumbbell Row", "Inverted Row"]
    static let rearDelt = ["Face Pull", "Rear Delt Fly", "Band Pull-Apart"]
    static let biceps = ["EZ Bar Curl", "Incline Dumbbell Curl", "Cable Curl", "Hammer Curl"]
    static let biceps2 = ["Hammer Curl", "Preacher Curl", "Bayesian Curl"]
    static let squat = ["Back Squat", "Hack Squat", "Smith Squat", "Goblet Squat", "Bodyweight Squat"]
    static let hinge = ["Romanian Deadlift", "Single-Leg Romanian Deadlift", "Glute Bridge"]
    static let quad2 = ["Leg Press", "Bulgarian Split Squat", "Split Squat", "Walking Lunge"]
    static let legCurl = ["Seated Leg Curl", "Lying Leg Curl", "Nordic Curl"]
    static let legExt = ["Leg Extension", "Step-up"]
    static let glutes = ["Hip Thrust", "Glute Bridge"]
    static let core = ["Hanging Leg Raise", "Cable Crunch", "Hanging Knee Raise", "Plank"]

    static func slots(_ k: Kind) -> [[String]] {
        switch k {
        case .push: return [bench, incline, ohp, lateral, triceps, fly, ["Dips", "Bench Dip"]]
        case .pull: return [vertical, row, rearDelt, biceps, ["Single-Arm Pulldown", "Chin-up"], biceps2, ["Shrug"]]
        case .legs: return [squat, hinge, quad2, legCurl, legExt, glutes, core]
        case .upper: return [bench, row, ohp, vertical, biceps, triceps, lateral]
        case .lower: return [squat, hinge, quad2, legCurl, core, legExt, glutes]
        case .full: return [squat, bench, row, ohp, hinge, core, biceps]
        }
    }

    static let bodyweightEquipment: Set<String> = ["", "Pull-up bar", "Bands", "Flat bench"]

    /// available: exercise name → its equipment, for exercises your gym has. Returns (name, sets) in order.
    static func build(_ k: Kind, length: Length, bodyweightOnly: Bool, available: [String: String], compound: Set<String>) -> [(String, Int)] {
        var out: [(String, Int)] = []
        for slot in slots(k) {
            guard out.count < length.slots else { break }
            let pick = slot.first { name in
                guard let eq = available[name], !out.contains(where: { $0.0 == name }) else { return false }
                return !bodyweightOnly || bodyweightEquipment.contains(eq)
            }
            guard let pick else { continue }
            let isCompound = compound.contains(pick)
            var sets = isCompound ? 3 : (length == .short ? 2 : 3)
            if length == .long && isCompound && out.count < 2 { sets += 1 }
            out.append((pick, sets))
        }
        return out
    }
}

/// Send a workout to a friend as a link. Tapping it opens Spotter and saves the workout. No account needed.
enum PlanShare {
    struct Payload: Codable, Equatable {
        var name: String
        var from: String?
        var items: [Item]
        struct Item: Codable, Equatable { var exercise: String; var sets: Int }
    }

    static let scheme = "spotter"

    static func url(_ p: Payload) -> URL? {
        guard let data = try? JSONEncoder().encode(p) else { return nil }
        let b64 = data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var c = URLComponents()
        c.scheme = scheme
        c.host = "workout"
        c.queryItems = [URLQueryItem(name: "d", value: b64)]
        return c.url
    }

    /// Parses a shared link. Rejects anything malformed or oversized (it's untrusted input).
    static func parse(_ url: URL) -> Payload? {
        guard url.scheme == scheme, url.host == "workout",
              var b64 = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "d" })?.value,
              b64.count < 20_000 else { return nil }
        b64 = b64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64), var p = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
        p.name = String(p.name.prefix(60)).trimmingCharacters(in: .whitespacesAndNewlines)
        p.from = p.from.map { String($0.prefix(40)) }
        p.items = p.items.prefix(30).map { Payload.Item(exercise: String($0.exercise.prefix(80)), sets: min(max($0.sets, 1), 10)) }
        guard !p.name.isEmpty, !p.items.isEmpty else { return nil }
        return p
    }
}
