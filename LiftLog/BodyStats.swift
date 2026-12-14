import SwiftData
import SwiftUI

/// Everything known about your body right now, from settings, weigh-ins, tape measurements and workouts.
struct BodySnapshot {
    var sex: Sex
    var age: Int?
    var height: Double?
    var weight: Double?
    var years: Double
    var tape: Double?
    var photo: (mid: Double, spread: Double)?
    var manual: Double?
    var fromBMI: Double?

    /// Body-fat sources with their typical error (± one standard deviation).
    var sources: [(name: String, value: Double, sd: Double)] {
        var s: [(String, Double, Double)] = []
        if let tape { s.append(("Tape (US Navy)", tape, 3)) }
        if let photo { s.append(("Photo match", photo.mid, max(photo.spread, 3))) }
        if let manual { s.append(("Your number", manual, 2)) }
        if s.isEmpty, let fromBMI { s.append(("Rough, from BMI and age", fromBMI, 6)) }
        return s
    }
    var bodyFat: (value: Double, sd: Double)? { BodyMath.combine(sources.map { ($0.value, $0.sd) }) }

    init(measures: [Measurement], logs: [BodyLog], workouts: [Workout]) {
        let d = UserDefaults.standard
        sex = Sex(rawValue: d.string(forKey: Prefs.sex) ?? "") ?? .male
        let by = d.integer(forKey: Prefs.birthYear)
        age = by > 0 ? Calendar.current.component(.year, from: .now) - by : nil
        height = BodyMath.inches(d.string(forKey: Prefs.height) ?? "")
        weight = logs.filter { $0.weight != nil }.max { $0.date < $1.date }?.weight
        let first = workouts.filter { $0.end != nil }.map(\.start).min()
        years = LiftingSince.start(month: d.integer(forKey: Prefs.startMonth), year: d.integer(forKey: Prefs.startYear),
                                   firstWorkout: first, legacyYears: d.double(forKey: Prefs.trainingYears)).map { LiftingSince.years(from: $0) } ?? 0.5
        func latest(_ n: String) -> Double? { measures.filter { $0.name == n }.max { $0.date < $1.date }?.value }
        if let h = height, let neck = latest("Neck"), let waist = latest("Waist") {
            tape = BodyMath.navy(sex: sex, height: h, neck: neck, waist: waist, hips: latest("Hips"))
        }
        let pm = d.double(forKey: Prefs.photoBF)
        if pm > 0 { photo = (pm, d.double(forKey: Prefs.photoBFSpread)) }
        let m = d.double(forKey: Prefs.bodyFat)
        if m > 0 { manual = m }
        if let h = height, let w = weight, let a = age {
            // Deurenberg: rough, overestimates for muscular people. Only used when nothing better exists.
            fromBMI = 1.2 * BodyMath.bmi(lbs: w, inches: h) + 0.23 * Double(a) - 10.8 * (sex == .male ? 1 : 0) - 5.4
        }
    }
}

struct BodyStatsCard: View {
    @Query private var measures: [Measurement]
    @Query private var logs: [BodyLog]
    @Query private var workouts: [Workout]
    @AppStorage(Prefs.sex) private var sexRaw = Sex.male.rawValue   // re-render on change
    @AppStorage(Prefs.height) private var heightText = ""
    @State private var editing = false

    var body: some View {
        let b = BodySnapshot(measures: measures, logs: logs, workouts: workouts)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Body stats").font(.headline)
                Spacer()
                Button("Edit") { editing = true }.font(.subheadline.weight(.semibold))
            }
            if b.height == nil || b.weight == nil || b.age == nil {
                Text("Add your age, height and weight to get BMI, body fat and a plan.").font(.subheadline).foregroundStyle(.secondary)
                Button { editing = true } label: { Label("Add body stats", systemImage: "plus") }.buttonStyle(.borderedProminent)
            } else if let h = b.height, let w = b.weight {
                let bmi = BodyMath.bmi(lbs: w, inches: h)
                VStack(spacing: 0) {
                    ForEach(b.sources, id: \.name) { s in
                        HStack { Text(s.name); Spacer(); Text("\(fmtWeight(s.value.rounded()))% ±\(fmtWeight(s.sd))").monospacedDigit() }
                            .font(.subheadline).padding(.vertical, 6)
                    }
                    if let bf = b.bodyFat {
                        HStack { Text("Best estimate").bold(); Spacer(); Text("\(fmtWeight(bf.value))% ±\(fmtWeight(bf.sd))").bold().foregroundStyle(Color.accent) }
                            .padding(.vertical, 6)
                    }
                }
                HStack(spacing: 8) {
                    StatTile(value: String(format: "%.1f", bmi), label: "BMI · \(BodyMath.bmiLabel(bmi))")
                    if let bf = b.bodyFat?.value {
                        let f = BodyMath.ffmi(lbs: w, inches: h, bodyFat: bf)
                        StatTile(value: String(format: "%.1f", f.normalized), label: "FFMI · \(BodyMath.ffmiLabel(f.normalized, sex: b.sex))")
                        StatTile(value: fmtWeight((w * (1 - bf / 100)).rounded()), label: "lean lbs")
                    }
                }
                if b.sources.count == 1, b.sources.first?.name.hasPrefix("Rough") == true {
                    Text("This rough number assumes average muscle. Add tape measurements or a photo match for a real estimate.")
                        .font(.caption).foregroundStyle(.orange)
                }
                Text("BMI ignores muscle, so lifters often read as overweight. FFMI (muscle for your height) is the better gauge: about 25 is near the natural limit.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
        .sheet(isPresented: $editing) { BodyStatsSheet() }
    }
}

struct PlanCard: View {
    @Query private var measures: [Measurement]
    @Query(sort: \BodyLog.date) private var logs: [BodyLog]
    @Query private var workouts: [Workout]
    @AppStorage(Prefs.planMode) private var modeRaw = PlanMode.bulk.rawValue
    @AppStorage(Prefs.goalWeight) private var goalWeight = 0.0
    @AppStorage(Prefs.sex) private var sexRaw = Sex.male.rawValue

    var body: some View {
        let b = BodySnapshot(measures: measures, logs: logs, workouts: workouts)
        if let h = b.height, let w = b.weight, let age = b.age, let bf = b.bodyFat?.value {
            let mode = PlanMode(rawValue: modeRaw) ?? .bulk
            let month = workouts.filter { $0.end != nil && $0.start > Date.now.addingTimeInterval(-28 * 86_400) }.count
            let tdee = BodyMath.bmr(sex: b.sex, lbs: w, inches: h, age: age, bodyFat: bf) * BodyMath.activity(workoutsPerWeek: Double(month) / 4)
            let recent = logs.compactMap { l in l.weight.map { (date: l.date, lbs: $0) } }.filter { $0.date > Date.now.addingTimeInterval(-28 * 86_400) }
            let trend = BodyMath.trend(recent)
            let plan = BodyPlan.make(mode: mode, sex: b.sex, lbs: w, bodyFat: bf, tdee: tdee, trainingYears: b.years,
                                     goalWeight: goalWeight > 0 ? goalWeight : nil, actualRate: trend)
            VStack(alignment: .leading, spacing: 10) {
                Text("Your plan").font(.headline)
                Picker("Goal", selection: $modeRaw) { ForEach(PlanMode.allCases) { Text($0.rawValue).tag($0.rawValue) } }.pickerStyle(.segmented)
                VStack(spacing: 0) {
                    row("Target", "\(fmtWeight(plan.targetWeight)) lbs at \(fmtWeight(plan.targetBodyFat.rounded()))%")
                    row("Lean mass", String(format: "%+.1f lbs", plan.leanChange))
                    row("Rate", plan.weeklyRate == 0 ? "hold weight" : String(format: "%+.2f lbs / week", plan.weeklyRate))
                    if let weeks = plan.weeks {
                        row("Timeline", "\(weeks) weeks · \(Date.now.addingTimeInterval(Double(weeks) * 7 * 86_400).formatted(.dateTime.month(.abbreviated).year()))")
                    }
                }
                HStack(spacing: 8) {
                    StatTile(value: plan.calories.formatted(), label: "kcal / day")
                    StatTile(value: "\(plan.protein) g", label: "protein")
                    StatTile(value: plan.maintenance.formatted(), label: "maintenance")
                }
                if let trend {
                    let off = trend - plan.weeklyRate
                    Label(abs(off) < 0.25 ? String(format: "On pace: %+.2f lbs/week lately.", trend)
                          : String(format: "%+.2f lbs/week lately vs %+.2f planned. Calories adjusted.", trend, plan.weeklyRate),
                          systemImage: abs(off) < 0.25 ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                        .font(.subheadline).foregroundStyle(abs(off) < 0.25 ? Color.green : Color.orange)
                } else {
                    Text("Weigh in 4+ times over 2 weeks and calories adjust to your real trend.").font(.caption).foregroundStyle(.secondary)
                }
                Text("Maintenance from your lean mass and \(month) workouts in the last 4 weeks. Formulas are ±10%; your weigh-in trend fixes that.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .card()
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(.secondary); Spacer(); Text(v).bold().monospacedDigit() }.font(.subheadline).padding(.vertical, 5)
    }
}

struct PhysiqueCard: View {
    @Environment(\.modelContext) private var ctx
    @Query private var measures: [Measurement]
    @Query private var logs: [BodyLog]
    @Query private var workouts: [Workout]
    @Query private var plans: [Plan]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.sex) private var sexRaw = Sex.male.rawValue
    @State private var done: String?

    var body: some View {
        let b = BodySnapshot(measures: measures, logs: logs, workouts: workouts)
        if let w = b.weight {
            let notes = review(b, bodyweight: w)
            let behind = notes.filter { $0.level == .behind }.map(\.muscle)
            VStack(alignment: .leading, spacing: 10) {
                Text("Physique feedback").font(.headline)
                Text("\(b.age.map { "\($0) yr · " } ?? "")\(fmtWeight(w)) lbs · \(String(format: "%.1f", b.years)) yr training").font(.caption).foregroundStyle(.secondary)
                ForEach(notes) { n in
                    HStack(alignment: .top, spacing: 10) {
                        Circle().fill(n.level == .strong ? Color.green : n.level == .onTrack ? Color.blue : n.level == .behind ? Color.orange : Color.gray)
                            .frame(width: 9, height: 9).padding(.top, 5)
                        Text(n.text).font(.subheadline)
                    }
                }
                if !behind.isEmpty {
                    Button { addSets(behind) } label: { Label("Add a set for \(behind.joined(separator: ", ")) in my plans", systemImage: "plus") }
                        .buttonStyle(.bordered)
                }
                if let done { Label(done, systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(.green) }
                Text("Based on your lifts from the last 8 weeks, tape ratios and weekly sets compared with typical numbers for your training age. It doesn't judge photos.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .card()
        }
    }

    private func review(_ b: BodySnapshot, bodyweight w: Double) -> [Physique.Note] {
        let since = Date.now.addingTimeInterval(-56 * 86_400)
        let recent = workouts.filter { $0.end != nil && $0.start > since }
        var best: [String: Double] = [:]
        for e in recent.flatMap(\.entries) {
            for s in e.sets where s.isHard { best[e.exerciseName] = max(best[e.exerciseName] ?? 0, Strength.e1RM(weight: s.weight, reps: s.reps)) }
        }
        var sets: [String: Double] = [:]
        for w in recent where w.start > Date.now.addingTimeInterval(-28 * 86_400) {
            for e in w.entries { sets[e.muscle, default: 0] += Double(e.sets.filter(\.isHard).count) / 4 }
        }
        func latest(_ n: String) -> Double? { measures.filter { $0.name == n }.max { $0.date < $1.date }?.value }
        let ratio = latest("Shoulders").flatMap { s in latest("Waist").map { s / $0 } }
        return Physique.review(best: best, bodyweight: w, years: b.years, sex: b.sex, shoulderToWaist: ratio,
                               sets: sets, targetSets: (Goal(rawValue: goalRaw) ?? .hypertrophy).weeklySets)
            .sorted { $0.level.rawValue < $1.level.rawValue }
    }

    private func addSets(_ muscles: [String]) {
        let lib = Store.library(ctx)
        var changed = 0
        for p in plans {
            for m in muscles {
                if let item = p.sortedItems.first(where: { lib[$0.exerciseName]?.muscle == m }) { item.sets += 1; changed += 1 }
            }
        }
        try? ctx.save()
        done = changed == 0 ? "None of your plans train those muscles yet. Add an exercise in Plans." : "Added \(changed) set\(changed == 1 ? "" : "s") across your plans."
    }
}

/// Age, sex, height, weight, tape measurements, photo match and your own body-fat number.
struct BodyStatsSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Measurement.date) private var measures: [Measurement]
    @Query(sort: \BodyLog.date) private var logs: [BodyLog]
    @AppStorage(Prefs.birthYear) private var birthYear = 0
    @AppStorage(Prefs.sex) private var sexRaw = Sex.male.rawValue
    @AppStorage(Prefs.height) private var height = ""
    @AppStorage(Prefs.profileName) private var name = ""
    @AppStorage(Prefs.trainingYears) private var trainingYears = 0.0
    @AppStorage(Prefs.startMonth) private var startMonth = 0
    @AppStorage(Prefs.startYear) private var startYear = 0
    @AppStorage(Prefs.bodyFat) private var bodyFat = 0.0
    @AppStorage(Prefs.photoBF) private var photoBF = 0.0
    @State private var age: Int?
    @State private var weight: Double?
    @State private var tape: [String: Double] = [:]
    @State private var manual: Double?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Text("Name"); Spacer(); TextField("Your name", text: $name).multilineTextAlignment(.trailing).textInputAutocapitalization(.words) }
                    HStack { Text("Age"); Spacer(); TextField("—", value: $age, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 80) }
                    Picker("Sex", selection: $sexRaw) { Text("Male").tag(Sex.male.rawValue); Text("Female").tag(Sex.female.rawValue) }
                    HStack {
                        Text("Height"); Spacer()
                        TextField("5'10\"", text: $height).multilineTextAlignment(.trailing).frame(width: 110)
                    }
                    HStack {
                        Text("Weight"); Spacer()
                        TextField("—", value: $weight, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                        Text("lbs").foregroundStyle(.secondary)
                    }
                    StartedLiftingPicker(month: $startMonth, year: $startYear)
                        .onChange(of: startYear) { if startYear > 0 { trainingYears = 0 } }
                } header: { Text("You") } footer: {
                    let h = BodyMath.inches(height).map { "Height reads as \(fmtWeight(($0 * 10).rounded() / 10)) in. " } ?? "Height like 5'10\" or 178 cm. "
                    Text(h + "Started lifting: a rough month and year is fine. Leave it on Not sure to count from your first Lifta workout.")
                }
                Section {
                    NavigationLink { TapeGuideView(sex: Sex(rawValue: sexRaw) ?? .male) } label: { Label("How to measure, and what to use", systemImage: "ruler") }
                    ForEach(Measurement.names, id: \.self) { n in
                        HStack {
                            Text(n)
                            if ["Neck", "Waist"].contains(n) || (n == "Hips" && sexRaw == Sex.female.rawValue) {
                                Text("body fat").font(.caption2.bold()).foregroundStyle(Color.accent)
                            }
                            Spacer()
                            TextField("—", value: Binding(get: { tape[n] }, set: { tape[n] = $0 }), format: .number)
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                            Text("in").foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("Tape measurements") } footer: {
                    Text("Neck and waist\(sexRaw == Sex.female.rawValue ? " and hips" : "") give the body-fat estimate (±3%). The rest track growth and power your physique feedback.")
                }
                Section {
                    NavigationLink {
                        PhotoMatchView(sex: Sex(rawValue: sexRaw) ?? .male)
                    } label: {
                        HStack { Text("Match my photos"); Spacer(); Text(photoBF > 0 ? "about \(fmtWeight(photoBF))%" : "not set").foregroundStyle(.secondary) }
                    }
                } header: { Text("Photo match") } footer: { Text("Compare your latest photo with descriptions of each body-fat range. About ±4–5%.") }
                Section {
                    HStack {
                        Text("Body fat"); Spacer()
                        TextField("—", value: $manual, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                        Text("%").foregroundStyle(.secondary)
                    }
                } header: { Text("Your own number") } footer: { Text("From a DEXA scan, calipers or a smart scale. Leave empty if you don't have one. Any mix of the three works.") }
            }
            .keyboardDone()
            .navigationTitle("Body stats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .onAppear {
                if birthYear > 0 { age = Calendar.current.component(.year, from: .now) - birthYear }
                weight = logs.last { $0.weight != nil }?.weight
                for n in Measurement.names { tape[n] = measures.last { $0.name == n }?.value }
                manual = bodyFat > 0 ? bodyFat : nil
            }
        }
    }

    private func save() {
        if let age, (10...100).contains(age) { birthYear = Calendar.current.component(.year, from: .now) - age }
        if let weight, weight != logs.last(where: { $0.weight != nil })?.weight {
            ctx.insert(BodyLog(weight: weight, photo: nil))
        }
        for (n, v) in tape where v != measures.last(where: { $0.name == n })?.value { ctx.insert(Measurement(name: n, value: v)) }
        bodyFat = manual ?? 0
        try? ctx.save()
        HealthSync.syncAll(ctx)
        dismiss()
    }
}

struct PhotoMatchView: View {
    let sex: Sex
    @Query(sort: \BodyLog.date, order: .reverse) private var logs: [BodyLog]
    @AppStorage(Prefs.photoBF) private var photoBF = 0.0
    @AppStorage(Prefs.photoBFSpread) private var spread = 0.0

    var body: some View {
        let latest = logs.first { $0.hasPhoto && $0.flag == nil && ($0.allTags.contains("Front") || $0.allTags.contains("Chest")) } ?? logs.first { $0.hasPhoto && $0.flag == nil }
        List {
            if let l = latest, let d = l.photo, let img = UIImage(data: d) {
                Section {
                    Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 300).frame(maxWidth: .infinity)
                } footer: { Text("Your latest photo, \(l.date.formatted(date: .abbreviated, time: .omitted)). Pick the description that fits it best.") }
            } else {
                Section { Text("Take a front photo first for the best match. You can still pick from the descriptions.").foregroundStyle(.secondary) }
            }
            Section("Which looks most like you?") {
                ForEach(PhotoBF.ranges(sex), id: \.lo) { r in
                    Button {
                        photoBF = (r.lo + r.hi) / 2
                        spread = (r.hi - r.lo) / 2 + 2
                    } label: {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(fmtWeight(r.lo))–\(fmtWeight(r.hi))%").font(.headline).foregroundStyle(.primary)
                                Text(r.look).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if photoBF == (r.lo + r.hi) / 2 { Image(systemName: "checkmark").foregroundStyle(Color.accent) }
                        }
                    }
                }
                if photoBF > 0 { Button("Clear photo match", role: .destructive) { photoBF = 0; spread = 0 } }
            }
        }
        .navigationTitle("Photo match")
    }
}

/// How to take tape measurements, and what to buy.
struct TapeGuideView: View {
    let sex: Sex

    var body: some View {
        List {
            Section("What to use") {
                Label("A soft tape measure, the cloth or vinyl sewing kind. About $3 at any pharmacy or online.", systemImage: "ruler")
                Label("Measuring alone? A self-locking body tape (often sold as \"MyoTape\") clicks shut so you can read it one-handed.", systemImage: "lock")
                Label("Not a metal tape measure: it won't follow your body, and numbers come out wrong.", systemImage: "xmark.circle")
            }
            Section("Every time") {
                Label("Morning, after the bathroom, before eating or training.", systemImage: "sunrise")
                Label("Bare skin. Tape flat, level all the way around, snug but not pressing in.", systemImage: "hand.raised")
                Label("Breathe out normally and relax. Don't suck in or flex unless it says so.", systemImage: "wind")
                Label("Measure twice. If they differ by more than ¼ in, do a third and use the middle.", systemImage: "arrow.triangle.2.circlepath")
                Label("Use a mirror to keep the tape level, or have someone help.", systemImage: "person.2")
            }
            Section("Where") {
                spot("Neck", 0.17, "Just below the Adam's apple, tape sloping slightly down to the front. Look straight ahead.", needed: true)
                spot("Waist", 0.44, sex == .male ? "Level with your belly button, standing relaxed." : "At the narrowest point, usually just above the belly button.", needed: true)
                spot("Hips", 0.56, "Around the widest part of your glutes, feet together.", needed: sex == .female)
                spot("Shoulders", 0.24, "Around the widest part of both shoulders and the upper chest, arms relaxed at your sides.")
                spot("Chest", 0.31, "Across the nipples, under the armpits, after a normal breath out.")
                spot("Arms", 0.3, "Flex the biceps hard and measure around the peak. Same arm every time.", arm: true)
                spot("Thighs", 0.64, "Standing, around the thickest part just below the glutes. Same leg every time.")
            }
            Section {
                Text("Enter numbers in Body stats › Tape measurements, in inches. Re-measure every 2–4 weeks; daily changes are mostly water.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Tape measurements")
    }

    private func spot(_ name: String, _ y: CGFloat, _ how: String, needed: Bool = false, arm: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 14) {
            TapeFigure(y: y, arm: arm).frame(width: 44, height: 70)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(name).font(.headline)
                    if needed { Text("BODY FAT").font(.caption2.bold()).foregroundStyle(Color.accent) }
                }
                Text(how).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Body outline with a red tape line at height `y` (0 top … 1 feet).
struct TapeFigure: View {
    let y: CGFloat
    var arm = false
    var body: some View {
        Canvas { gc, size in
            let s = min(size.width / 60, size.height / 80), ox = (size.width - 60 * s) / 2
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rad: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: ox + x * s, y: y * s, width: w * s, height: h * s), cornerRadius: rad * s)
            }
            let base = GraphicsContext.Shading.color(.gray.opacity(0.4))
            gc.fill(Path(ellipseIn: CGRect(x: ox + 24 * s, y: 0, width: 12 * s, height: 12 * s)), with: base)
            gc.fill(r(27, 10, 6, 5, 2), with: base)
            gc.fill(r(16, 14, 28, 31, 6), with: base)
            gc.fill(r(6, 15, 8, 26, 4), with: base)
            gc.fill(r(46, 15, 8, 26, 4), with: base)
            gc.fill(r(18, 45, 11, 34, 5), with: base)
            gc.fill(r(31, 45, 11, 34, 5), with: base)
            let yy = y * 80 * s
            var p = Path()
            if arm { p.move(to: CGPoint(x: ox + 4 * s, y: yy)); p.addLine(to: CGPoint(x: ox + 16 * s, y: yy)) }
            else { p.move(to: CGPoint(x: ox + 4 * s, y: yy)); p.addLine(to: CGPoint(x: ox + 56 * s, y: yy)) }
            gc.stroke(p, with: .color(Color.accent), style: StrokeStyle(lineWidth: 2.5 * s, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

/// "When did you start lifting?" as a rough month and year.
struct StartedLiftingPicker: View {
    @Binding var month: Int
    @Binding var year: Int
    var body: some View {
        let now = Calendar.current.component(.year, from: .now)
        Picker("Started lifting", selection: $year) {
            Text("Not sure").tag(0)
            ForEach((1960...now).reversed(), id: \.self) { Text(String($0)).tag($0) }
        }
        if year > 0 {
            Picker("Month (rough)", selection: $month) {
                Text("Don't know").tag(0)
                ForEach(1...12, id: \.self) { Text(Calendar.current.monthSymbols[$0 - 1]).tag($0) }
            }
        }
    }
}
