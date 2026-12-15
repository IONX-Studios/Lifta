import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// Import from other apps: any spreadsheet export with exercise, date, weight and reps columns (Strong, Hevy, FitNotes,
// Jefit…), weigh-in exports, typed notes, and Lifta backups. Everything becomes a Backup.File, which already knows how to
// add only what's missing.

enum CSV {
    /// Rows of a comma, semicolon or tab separated file. Handles quotes, and commas and line breaks inside them.
    static func rows(_ text: String) -> [[String]] {
        let clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{feff}", with: "")
        let head = clean.prefix { $0 != "\n" }
        func count(_ c: Character) -> Int { head.filter { $0 == c }.count }
        var sep: Unicode.Scalar = ","
        if count(";") > count(",") { sep = ";" }
        if count("\t") > max(count(","), count(";")) { sep = "\t" }
        var rows: [[String]] = [], row: [String] = [], cell = String.UnicodeScalarView(), quoted = false
        let all = Array(clean.unicodeScalars)
        var i = 0
        func endCell() { row.append(String(cell).trimmingCharacters(in: .whitespacesAndNewlines)); cell = String.UnicodeScalarView() }
        func endRow() { endCell(); if row.contains(where: { !$0.isEmpty }) { rows.append(row) }; row = [] }
        while i < all.count {
            let c = all[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < all.count, all[i + 1] == "\"" { cell.append(c); i += 1 } else { quoted = false }
                } else { cell.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == sep { endCell() }
            else if c == "\n" { endRow() }
            else { cell.append(c) }
            i += 1
        }
        endRow()
        return rows
    }
}

enum WorkoutImport {
    struct Found {
        var file: Backup.File
        /// The file doesn't say kilos or pounds, so ask.
        var asksUnit = false
        /// Exercises Lifta doesn't have, with a guessed muscle.
        var new: [String: String] = [:]
        /// Rows without reps (cardio, rest timers, notes).
        var skipped = 0
        var sets: Int { file.workouts.reduce(0) { $0 + $1.exercises.reduce(0) { $0 + $1.sets.count } } }
    }

    enum Problem: LocalizedError {
        case unreadable, nothing
        var errorDescription: String? {
            switch self {
            case .unreadable: return "That isn't a text or spreadsheet export. Choose the CSV option when you export."
            case .nothing: return "No workouts found. Lifta needs a date, an exercise, a weight and reps. In notes, put the date on its own line above each workout."
            }
        }
    }

    static func text(_ data: Data) throws -> String {
        guard data.count < 50_000_000, let t = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { throw Problem.unreadable }
        return t
    }

    /// `kilos` is used only when the file doesn't name its unit.
    static func read(_ text: String, library: [ExerciseMatch.Item], gym: String, kilos: Bool, monthFirst: Bool = Dates.localeMonthFirst, now: Date = .now) throws -> Found {
        let rows = CSV.rows(text)
        let found: Found
        if let t = Table(rows) {
            found = t.exercise == nil ? weighIns(rows, t, kilos: kilos, monthFirst: monthFirst, now: now)
                                      : workouts(rows, t, library: library, gym: gym, kilos: kilos, monthFirst: monthFirst, now: now)
        } else {
            found = notes(text, library: library, gym: gym, monthFirst: monthFirst, now: now)
        }
        guard !found.file.workouts.isEmpty || !found.file.body.isEmpty else { throw Problem.nothing }
        return found
    }

    // MARK: Spreadsheets

    /// Which column holds what, from the header row.
    private struct Table {
        var date = 0
        var exercise, workout, end, duration, weight, reps, kind, rpe, rir, unit, seconds, category: Int?
        var weightName = ""

        init?(_ rows: [[String]]) {
            guard let head = rows.first?.map({ $0.lowercased() }), rows.count > 1 else { return nil }
            func col(_ names: [String]) -> Int? {
                for n in names { if let i = head.firstIndex(of: n) { return i } }
                return nil
            }
            guard let d = col(["start_time", "start time", "date", "workout date", "datetime", "date time", "time of measurement", "start", "timestamp"]) else { return nil }
            date = d
            exercise = col(["exercise_title", "exercise name", "exercise", "exercise_name", "exercisename", "movement", "lift"])
            workout = col(["title", "workout name", "workout_name", "workout", "routine", "session", "name"])
            end = col(["end_time", "end time"])
            duration = col(["duration", "duration (sec)", "workout duration"])
            weight = col(["weight", "weight_lbs", "weight_kg", "weight (lbs)", "weight (kg)", "weight (lb)", "weight (kgs)", "weight(lb)", "weight(kg)", "load"])
                ?? head.firstIndex { $0.hasPrefix("weight") && !$0.contains("unit") }
            weightName = weight.map { head[$0] } ?? ""
            reps = col(["reps", "repetitions", "rep"])
            kind = col(["set_type", "set type", "set order"])
            rpe = col(["rpe"])
            rir = col(["rir"])
            unit = col(["weight unit", "weight_unit", "unit"])
            seconds = col(["seconds", "duration_seconds"])
            category = col(["category", "muscle group", "muscle", "body part"])
            // Either workouts (exercise + reps) or weigh-ins (just a weight).
            guard (exercise != nil ? reps : weight) != nil else { return nil }
        }

        /// true = kilos, false = pounds, nil = the file doesn't say.
        func kilos(_ row: [String]) -> Bool? {
            for s in [weightName, unit.flatMap { row[safe: $0] }?.lowercased() ?? ""] {
                if s.contains("kg") || s.contains("kilo") { return true }
                if s.contains("lb") || s.contains("pound") { return false }
            }
            return nil
        }
    }

    /// "1,250.5", "82,5" and "82.5" all read right.
    static func number(_ s: String?) -> Double? {
        guard var t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        let comma = t.split(separator: ",", omittingEmptySubsequences: false)
        if !t.contains("."), comma.count == 2, comma[1].count < 3 { t = t.replacingOccurrences(of: ",", with: ".") }
        else { t = t.replacingOccurrences(of: ",", with: "") }
        return Double(t).flatMap { $0.isFinite ? $0 : nil }
    }

    private static func workouts(_ rows: [[String]], _ t: Table, library: [ExerciseMatch.Item], gym: String, kilos: Bool, monthFirst: Bool, now: Date) -> Found {
        let body = rows.dropFirst()
        let dates = Dates(body.compactMap { $0[safe: t.date] }, monthFirst: monthFirst, now: now)
        let ends = t.end.map { c in Dates(body.compactMap { $0[safe: c] }, monthFirst: monthFirst, now: now) }
        var book = Names(library: library)
        var asks = false, skipped = 0
        var order: [String] = []
        var groups: [String: (name: String, start: Date, end: Date?, exercises: [String], sets: [String: [Backup.SetRow]])] = [:]

        for row in body {
            func cell(_ c: Int?) -> String? { c.flatMap { row[safe: $0] }.flatMap { $0.isEmpty ? nil : $0 } }
            guard let when = cell(t.date), let start = dates.parse(when), let typed = cell(t.exercise) else { skipped += 1; continue }
            let ex = book.resolve(typed, category: cell(t.category))
            var reps = Int((number(cell(t.reps)) ?? 0).clamped(0, 1000))
            if reps == 0, Seed.holds.contains(ex.name) { reps = Int((number(cell(t.seconds)) ?? 0).clamped(0, 1000)) }   // holds log seconds
            guard reps > 0 else { skipped += 1; continue }
            var weight = max(0, number(cell(t.weight)) ?? 0)
            if weight > 0 {
                let kg = t.kilos(row)
                if kg == nil { asks = true }
                if kg ?? kilos { weight = Units.pounds(weight) }
            }
            guard weight <= 3000 else { skipped += 1; continue }
            let name = String((cell(t.workout) ?? "Workout").prefix(80))
            let key = when + "|" + name
            if groups[key] == nil {
                var end: Date?
                if let e = cell(t.end) { end = ends?.parse(e) } else if let d = cell(t.duration).flatMap(seconds) { end = start.addingTimeInterval(d) }
                if let e = end, e < start || e > start.addingTimeInterval(86_400) { end = nil }
                groups[key] = (name: name, start: start, end: end, exercises: [], sets: [:])
                order.append(key)
            }
            var rir = 1
            if let rpe = number(cell(t.rpe)) { rir = Int((10 - rpe).rounded().clamped(0, 5)) }
            else if let left = number(cell(t.rir)) { rir = Int(left.clamped(0, 5)) }
            if groups[key]?.sets[ex.name] == nil { groups[key]?.exercises.append(ex.name) }
            let n = groups[key]?.sets[ex.name]?.count ?? 0
            groups[key]?.sets[ex.name, default: []].append(
                Backup.SetRow(order: n, weight: weight, reps: reps, rir: rir, kind: kind(cell(t.kind)), done: true, doneAt: start, rest: nil))
        }
        // Two workouts can't share a start time: that's how re-imports are recognised.
        var taken = Set<Int>()
        let out = order.compactMap { k -> Backup.WorkoutRow? in
            guard let g = groups[k] else { return nil }
            var start = g.start
            while !taken.insert(Int(start.timeIntervalSince1970)).inserted { start.addTimeInterval(60) }
            let total = g.sets.values.reduce(0) { $0 + $1.count }
            let gap = (g.end?.timeIntervalSince(start) ?? 0) / Double(max(1, total))
            var i = 0
            let exercises = g.exercises.map { name -> Backup.ExerciseRow in
                let sets = (g.sets[name] ?? []).map { s -> Backup.SetRow in
                    i += 1
                    return Backup.SetRow(order: s.order, weight: s.weight, reps: s.reps, rir: s.rir, kind: s.kind, done: true,
                                         doneAt: start.addingTimeInterval(max(0, gap) * Double(i)), rest: nil)
                }
                return book.row(name, sets)
            }
            return Backup.WorkoutRow(name: g.name, start: start, end: g.end ?? start, gym: gym, plan: nil, pump: [:], exercises: exercises)
        }
        return Found(file: file(workouts: out), asksUnit: asks, new: book.new, skipped: skipped)
    }

    private static func weighIns(_ rows: [[String]], _ t: Table, kilos: Bool, monthFirst: Bool, now: Date) -> Found {
        let body = rows.dropFirst()
        let dates = Dates(body.compactMap { $0[safe: t.date] }, monthFirst: monthFirst, now: now)
        var asks = false, skipped = 0
        let logs = body.compactMap { row -> Backup.BodyRow? in
            guard let d = row[safe: t.date].flatMap(dates.parse), let c = t.weight, let w = number(row[safe: c]?.filter { $0.isNumber || ".,".contains($0) }), w > 0 else {
                skipped += 1
                return nil
            }
            let kg = t.kilos(row)
            if kg == nil { asks = true }
            let lbs = kg ?? kilos ? w * 2.20462 : w
            guard (40...1000).contains(lbs) else { skipped += 1; return nil }
            return Backup.BodyRow(date: d, weight: (lbs * 10).rounded() / 10, tag: "Front", hasPhoto: false)
        }
        return Found(file: file(body: logs), asksUnit: asks, skipped: skipped)
    }

    private static func kind(_ s: String?) -> String {
        switch s?.lowercased() ?? "" {
        case "w", "warmup", "warm-up", "warm up": return SetKind.warmup.rawValue
        case "d", "dropset", "drop set", "drop": return SetKind.drop.rawValue
        default: return SetKind.regular.rawValue
        }
    }

    /// "1h 5m", "45m", "3900", "01:05:00" → seconds.
    static func seconds(_ s: String) -> TimeInterval? {
        if let n = Double(s) { return n }
        let colon = s.split(separator: ":").map { Double($0) }
        if colon.count > 1, !colon.contains(where: { $0 == nil }) { return colon.compactMap { $0 }.reduce(0) { $0 * 60 + $1 } }
        var total = 0.0, digits = ""
        for c in s.lowercased() {
            if c.isNumber { digits.append(c); continue }
            if let n = Double(digits), let unit = ["h": 3600.0, "m": 60, "s": 1][c] { total += n * unit; digits = "" }
        }
        return total > 0 ? total : nil
    }

    // MARK: Notes

    /// Typed notes: a date on its own line, then lines like "bench 185 8 8 6".
    private static func notes(_ text: String, library: [ExerciseMatch.Item], gym: String, monthFirst: Bool, now: Date) -> Found {
        var book = Names(library: library)
        var days: [(Date, [String])] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if let d = Dates.line(line, monthFirst: monthFirst, now: now) { days.append((d, [])) }
            else if !days.isEmpty { days[days.count - 1].1.append(line) }
        }
        var taken = Set<Int>()
        let out = days.compactMap { day, lines -> Backup.WorkoutRow? in
            var order: [String] = [], sets: [String: [Backup.SetRow]] = [:]
            let parsed = QuickLog.lines(lines.joined(separator: "\n")) { typed in
                ExerciseMatch.loose(typed, in: library).map { Bodyweight.check($0.name, equipment: $0.equipment) } ?? false
            }
            for l in parsed {
                // People shorten names in their own notes, so take the best guess before making a new exercise.
                let name = ExerciseMatch.loose(l.name, in: library)?.name ?? book.resolve(l.name.capitalized, category: nil).name
                if sets[name] == nil { order.append(name) }
                for s in l.sets {
                    let n = sets[name]?.count ?? 0
                    let row = Backup.SetRow(order: n, weight: s.weight, reps: s.reps, rir: 1, kind: SetKind.regular.rawValue, done: true, doneAt: day, rest: nil)
                    sets[name, default: []].append(row)
                }
            }
            guard !order.isEmpty else { return nil }
            var start = day
            while !taken.insert(Int(start.timeIntervalSince1970)).inserted { start.addTimeInterval(60) }
            return Backup.WorkoutRow(name: "Workout", start: start, end: start, gym: gym, plan: nil, pump: [:], exercises: order.map { book.row($0, sets[$0] ?? []) })
        }
        return Found(file: file(workouts: out), new: book.new)
    }

    private static func file(workouts: [Backup.WorkoutRow] = [], body: [Backup.BodyRow] = []) -> Backup.File {
        Backup.File(exported: .now, workouts: workouts, body: body, measurements: [], plans: [], customExercises: [])
    }

    /// The other app's exercise names → Lifta's.
    private struct Names {
        let library: [ExerciseMatch.Item]
        private(set) var new: [String: String] = [:]
        private var known: [String: ExerciseMatch.Item] = [:]

        init(library: [ExerciseMatch.Item]) { self.library = library }

        mutating func resolve(_ typed: String, category: String?) -> ExerciseMatch.Item {
            if let k = known[typed] { return k }
            let item: ExerciseMatch.Item
            if let hit = library.first(where: { $0.name == typed }) ?? ExerciseMatch.strict(typed, in: library) { item = hit } else {
                let name = String(typed.prefix(80))
                item = (name, MuscleGuess.muscle(name, category: category), MuscleGuess.equipment(name))
                new[name] = item.muscle
            }
            known[typed] = item
            return item
        }

        func row(_ name: String, _ sets: [Backup.SetRow]) -> Backup.ExerciseRow {
            let item = known.values.first { $0.name == name } ?? library.first { $0.name == name }
            return Backup.ExerciseRow(name: name, muscle: item?.muscle ?? "Core", equipment: item?.equipment ?? "", sets: sets)
        }
    }

    /// The same file with the muscles you picked for new exercises.
    static func apply(_ muscles: [String: String], to f: Backup.File) -> Backup.File {
        let workouts = f.workouts.map { w in
            Backup.WorkoutRow(name: w.name, start: w.start, end: w.end, gym: w.gym, plan: w.plan, pump: w.pump, exercises: w.exercises.map { e in
                Backup.ExerciseRow(name: e.name, muscle: muscles[e.name] ?? e.muscle, equipment: e.equipment, sets: e.sets)
            })
        }
        return Backup.File(exported: f.exported, workouts: workouts, body: f.body, measurements: f.measurements, plans: f.plans, customExercises: f.customExercises)
    }
}

private extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, self)) }
}

/// Reads whatever date style a file uses. One format is chosen that fits every row, so 3/4 and 13/4 can't be mixed up.
struct Dates {
    static var localeMonthFirst: Bool { DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: .current)?.hasPrefix("M") ?? true }

    private let formatter: DateFormatter?
    private let hasTime: Bool

    private static let fixed = ["yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss Z", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm",
                                "d MMM yyyy, HH:mm", "d MMM yyyy HH:mm", "MMM d, yyyy, h:mm a", "MMM d, yyyy 'at' h:mm a", "MMM d, yyyy h:mm a", "MMM d, yyyy, HH:mm",
                                "yyyy.MM.dd HH:mm:ss", "dd.MM.yyyy HH:mm", "yyyy-MM-dd", "yyyy/MM/dd", "d MMM yyyy", "MMM d, yyyy", "MMM d yyyy", "dd.MM.yyyy"]
    private static func slashed(_ monthFirst: Bool) -> [String] {
        let both = monthFirst ? ["M/d", "d/M"] : ["d/M", "M/d"]
        return both.flatMap { d in ["yy", "yyyy"].flatMap { y in ["\(d)/\(y) HH:mm:ss", "\(d)/\(y) HH:mm", "\(d)/\(y), h:mm a", "\(d)/\(y) h:mm a", "\(d)/\(y)"] } }
    }

    private static func make(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    /// Narrow spaces (before "PM") come from newer iPhones.
    private static func clean(_ s: String) -> String { s.replacingOccurrences(of: "\u{202f}", with: " ").trimmingCharacters(in: .whitespaces) }
    private static func sane(_ d: Date, _ now: Date) -> Bool { d > Date(timeIntervalSince1970: 0) && d < now.addingTimeInterval(86_400) }

    init(_ samples: [String], monthFirst: Bool, now: Date) {
        let distinct = Array(Set(samples.filter { !$0.isEmpty }.map(Self.clean)))
        // Stray rows (totals, notes) shouldn't rule a format out, so take the one that reads the most.
        var best: (format: String, hits: Int)?
        for format in Self.fixed + Self.slashed(monthFirst) {
            let f = Self.make(format)
            let hits = distinct.filter { s in f.date(from: s).map { Self.sane($0, now) } ?? false }.count
            if hits > (best?.hits ?? 0) { best = (format, hits) }
            if hits == distinct.count { break }
        }
        formatter = best.map { Self.make($0.format) }
        hasTime = best.map { $0.format.lowercased().contains("h") } ?? false
    }

    /// Dates without a time land at noon, like lifts logged on a past day.
    func parse(_ s: String) -> Date? {
        guard let d = formatter?.date(from: Self.clean(s)) else { return nil }
        return hasTime ? d : Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: d) ?? d
    }

    /// A note line that is only a date: "Monday, Dec 1", "12/1", "2026-12-01". Without a year it's the most recent one.
    static func line(_ raw: String, monthFirst: Bool, now: Date) -> Date? {
        let s = clean(raw).replacingOccurrences(of: #"^(?i)(mon|tues?|wed(nes)?|thu(rs)?|fri|sat(ur)?|sun)(day)?[,.]?\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " :-–#"))
        guard s.count >= 3, s.count <= 24, s.contains(where: \.isNumber) else { return nil }
        let full = Dates([s], monthFirst: monthFirst, now: now)
        if let d = full.parse(s), sane(d, now) { return d }
        let cal = Calendar.current
        for f in [monthFirst ? "M/d" : "d/M", "MMM d", "d MMM"] {
            guard let d = make(f).date(from: s) else { continue }
            var c = cal.dateComponents([.month, .day], from: d)
            c.hour = 12
            c.year = cal.component(.year, from: now)
            guard let this = cal.date(from: c) else { continue }
            return this <= now ? this : cal.date(byAdding: .year, value: -1, to: this)
        }
        return nil
    }
}

/// A starting muscle and equipment for an exercise Lifta doesn't know, from its name. You can change it before importing.
enum MuscleGuess {
    /// First hit wins, so specific phrases come before the words they contain.
    private static let words: [(String, String)] = [
        ("calf", "Calves"), ("calves", "Calves"), ("wrist", "Forearms"), ("forearm", "Forearms"), ("grip strength", "Grip"), ("neck", "Neck"),
        ("adduct", "Adductors"), ("abduct", "Glutes"), ("glute", "Glutes"), ("hip thrust", "Glutes"),
        ("leg raise", "Core"), ("knee raise", "Core"), ("crunch", "Core"), ("plank", "Core"), ("sit up", "Core"), ("situp", "Core"), ("twist", "Core"), ("core", "Core"), ("abdominal", "Core"),
        ("leg curl", "Hamstrings"), ("hamstring", "Hamstrings"), ("romanian", "Hamstrings"), ("rdl", "Hamstrings"), ("stiff", "Hamstrings"), ("good morning", "Hamstrings"),
        ("squat", "Quads"), ("leg press", "Quads"), ("leg extension", "Quads"), ("lunge", "Quads"), ("quad", "Quads"), ("step up", "Quads"), ("legs", "Quads"),
        ("tricep", "Triceps"), ("skull", "Triceps"), ("pushdown", "Triceps"), ("kickback", "Triceps"), ("close grip bench", "Triceps"),
        ("curl", "Biceps"), ("bicep", "Biceps"), ("shrug", "Traps"), ("trap", "Traps"),
        ("lateral raise", "Shoulders"), ("front raise", "Shoulders"), ("delt", "Shoulders"), ("shoulder", "Shoulders"), ("overhead press", "Shoulders"), ("military", "Shoulders"),
        ("arnold", "Shoulders"), ("upright row", "Shoulders"), ("face pull", "Shoulders"),
        ("row", "Back"), ("pulldown", "Back"), ("pull", "Back"), ("lat ", "Back"), ("chin", "Back"), ("deadlift", "Back"), ("back", "Back"),
        ("bench", "Chest"), ("chest", "Chest"), ("fly", "Chest"), ("push up", "Chest"), ("pec", "Chest"), ("dip", "Chest"), ("press", "Chest"),
    ]

    private static func hit(_ s: String) -> String? {
        let n = s.lowercased().replacingOccurrences(of: "-", with: " ") + " "
        return words.first { n.contains($0.0) }?.1
    }

    static func muscle(_ name: String, category: String?) -> String {
        if let c = category { if let exact = muscleOrder.first(where: { $0.lowercased() == c.lowercased() }) { return exact } }
        return hit(name) ?? category.flatMap(hit) ?? "Core"
    }

    static func equipment(_ name: String) -> String {
        let n = name.lowercased()
        let list = [("smith", "Smith machine"), ("barbell", "Barbell"), ("dumbbell", "Dumbbells"), ("cable", "Cables"), ("kettlebell", "Kettlebells"), ("band", "Bands"), ("ez bar", "EZ bar")]
        return list.first { n.contains($0.0) }?.1 ?? ""
    }
}

/// Pick a file, paste notes, or pull weigh-ins from Apple Health, check what was found, then add it.
struct ImportSheet: View {
    var url: URL?
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @Query private var gyms: [Gym]
    @State private var picking = false
    @State private var text: String?
    @State private var found: WorkoutImport.Found?
    @State private var kilos = false
    @State private var muscles: [String: String] = [:]
    @State private var note: String?
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                if let note { Section { Label(note, systemImage: "checkmark.circle.fill").foregroundStyle(.green) } }
                if let problem { Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
                if let found { preview(found) } else { sources }
            }
            .navigationTitle("Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .text, .json]) { result in
                switch result {
                case .success(let u): open(u)
                case .failure(let e): problem = "Couldn't open that file: \(e.localizedDescription)"
                }
            }
            .onAppear { if let url, text == nil { open(url) } }
            .onChange(of: kilos) { parse() }
        }
    }

    @ViewBuilder private var sources: some View {
        Section {
            Button { picking = true } label: { Label("Choose an export file", systemImage: "doc") }
            PasteButton(payloadType: String.self) { strings in
                let pasted = strings.joined(separator: "\n")
                DispatchQueue.main.async { text = pasted; parse() }
            }
            Button {
                busy = true
                Task { let m = await HealthSync.importWeights(ctx); busy = false; problem = nil; note = m }
            } label: { Label(busy ? "Reading Apple Health…" : "Weigh-ins from Apple Health", systemImage: "heart") }
            .disabled(busy)
        } footer: {
            Text("Nothing you already have is changed, and importing the same file twice adds nothing.")
        }
        Section("Where to find it") {
            hint("Strong", "Settings › Export Data")
            hint("Hevy", "Settings › Export & Import Data › Export Workouts")
            hint("FitNotes", "Settings › Spreadsheet Export")
            hint("Any other app", "Export as CSV or spreadsheet. It needs date, exercise, weight and reps columns.")
            hint("Notes", "Copy them and tap Paste. Put the date on its own line, then lines like \u{201C}bench 185 8 8 6\u{201D}.")
        }
    }

    private func hint(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func preview(_ f: WorkoutImport.Found) -> some View {
        Section("Found") {
            if !f.file.workouts.isEmpty {
                LabeledContent("Workouts", value: "\(f.file.workouts.count)")
                LabeledContent("Sets", value: "\(f.sets)")
            }
            if !f.file.body.isEmpty { LabeledContent("Weigh-ins", value: "\(f.file.body.count)") }
            let dates = f.file.workouts.map(\.start) + f.file.body.map(\.date)
            if let a = dates.min(), let b = dates.max() {
                LabeledContent("Dates", value: "\(a.formatted(date: .abbreviated, time: .omitted)) – \(b.formatted(date: .abbreviated, time: .omitted))")
            }
            if f.skipped > 0 { Text("\(f.skipped) rows without reps (cardio, timers, notes) are left out.").font(.caption).foregroundStyle(.secondary) }
        }
        if f.asksUnit {
            Section {
                Picker("Weights are in", selection: $kilos) { Text("Pounds").tag(false); Text("Kilos").tag(true) }.pickerStyle(.segmented)
            } footer: { Text("This file doesn't say which unit it uses.") }
        }
        if !f.new.isEmpty {
            Section {
                ForEach(f.new.keys.sorted(), id: \.self) { n in
                    Picker(n, selection: Binding(get: { muscles[n] ?? f.new[n] ?? "Core" }, set: { muscles[n] = $0 })) {
                        ForEach(muscleOrder, id: \.self) { Text($0) }
                    }
                }
            } header: { Text("New exercises") } footer: { Text("Lifta doesn't have these yet. Check the muscle it guessed.") }
        }
        Section {
            Button { add(f) } label: { Text("Add to Lifta").bold().frame(maxWidth: .infinity) }
            Button("Choose something else", role: .cancel) { found = nil; text = nil; muscles = [:] }
        }
    }

    private func open(_ u: URL) {
        let scoped = u.startAccessingSecurityScopedResource()
        defer { if scoped { u.stopAccessingSecurityScopedResource() } }
        do {
            if u.pathExtension.lowercased() == "json" { note = try Backup.restore(u, ctx); problem = nil; return }
            text = try WorkoutImport.text(Data(contentsOf: u))
            parse()
        } catch {
            print("ImportSheet: \(error)")
            problem = "Couldn't read that file: \(error.localizedDescription)"
        }
    }

    private func parse() {
        guard let text else { return }
        let gym = (gyms.first(where: \.isBase) ?? gyms.first)?.name ?? ""
        do {
            found = try WorkoutImport.read(text, library: exercises.map { ($0.name, $0.muscle, $0.equipment) }, gym: gym, kilos: kilos)
            problem = nil
            note = nil
        } catch {
            found = nil
            problem = error.localizedDescription
        }
    }

    private func add(_ f: WorkoutImport.Found) {
        let file = WorkoutImport.apply(muscles, to: f.file)
        do {
            HealthSync.skip(workouts: file.workouts.map(\.start), weights: file.body.map(\.date))
            note = try Backup.merge(file, oneWeightPerDay: true, ctx)
            problem = nil
            found = nil
            text = nil
        } catch {
            print("ImportSheet: merge failed: \(error)")
            problem = "Couldn't add them: \(error.localizedDescription)"
        }
    }
}
