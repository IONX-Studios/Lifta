import AVKit
import Charts
import PhotosUI
import SwiftData
import SwiftUI

struct ProgressTab: View {
    enum Seg: String, CaseIterable { case lifts = "Lifts", ranks = "Ranks", bodyStats = "Body", photos = "Photos", history = "History" }
    @State private var seg = Seg.lifts

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SummaryCard()
                    AdBanner()
                    Picker("", selection: $seg) { ForEach(Seg.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                    switch seg {
                    case .lifts: LiftsView()
                    case .ranks: RanksView()
                    case .bodyStats: BodyView()
                    case .photos: PhotosView()
                    case .history: HistoryView()
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .themedScreen()
            .navigationTitle("Progress")
            .keyboardDone()
        }
    }
}

struct LiftsView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Workout.start) private var workouts: [Workout]
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @State private var selected = ""
    @State private var split = "All"
    static let splits: [(String, [String])] = [("All", muscleOrder), ("Chest & Tris", ["Chest", "Triceps"]), ("Back & Bis", ["Back", "Biceps"]),
                                               ("Legs", ["Quads", "Hamstrings"]), ("Shoulders", ["Shoulders"])]
    private var muscles: [String] { Self.splits.first { $0.0 == split }?.1 ?? muscleOrder }

    var body: some View {
        let finished = workouts.filter { $0.end != nil }
        let names = Array(Set(finished.flatMap(\.entries).filter { muscles.contains($0.muscle) && $0.sets.contains(where: \.isHard) }.map(\.exerciseName))).sorted()
        let name = names.contains(selected) ? selected : Self.defaultLift(names, finished)
        let pts = Store.e1RMSeries(name, workouts: finished, gyms: gyms)
        let goal = Goal(rawValue: goalRaw) ?? .hypertrophy

        VStack(alignment: .leading, spacing: 12) {
            BigThreeCard(finished: finished, gyms: gyms) { selected = $0; split = "All" }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.splits.map { $0.0 }, id: \.self) { sp in
                        Button { split = sp } label: {
                            Text(sp).font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                                .foregroundStyle(split == sp ? Color.white : Color.primary)
                                .background(split == sp ? Color.accent : Color(.tertiarySystemFill), in: Capsule())
                        }
                    }
                }
            }
            if names.isEmpty {
                Text(split == "All" ? "Finish a workout to see your progress." : "No \(split) lifts logged yet.").foregroundStyle(.secondary).card()
            } else {
                Picker("Exercise", selection: Binding(get: { name }, set: { selected = $0 })) {
                    ForEach(names, id: \.self) { Text($0) }
                }
                .pickerStyle(.menu)
                VStack(alignment: .leading) {
                    Text("Estimated 1RM").font(.caption).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(fmtWeight(pts.last?.value ?? 0)) lbs").font(.title.bold())
                        if let c = Strength.change(pts.map(\.value)) {
                            Text(String(format: "%+.0f%%", c)).font(.subheadline.bold()).foregroundStyle(c >= 0 ? .green : .red)
                        }
                    }
                    Chart(pts) { p in
                        AreaMark(x: .value("Date", p.date), y: .value("e1RM", p.value)).foregroundStyle(Color.accent.opacity(0.15))
                        LineMark(x: .value("Date", p.date), y: .value("e1RM", p.value)).foregroundStyle(Color.accent)
                        PointMark(x: .value("Date", p.date), y: .value("e1RM", p.value)).foregroundStyle(Color.accent).symbolSize(20)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 180)
                }
                .card()
            }

            SectionHeader(title: "Strength by movement · 8 weeks").padding(.top, 8)
            VStack(spacing: 0) {
                let rows = patterns(finished.filter { w in w.entries.contains { muscles.contains($0.muscle) } })
                if rows.isEmpty { Text("Needs two sessions of a lift in the last 8 weeks").font(.subheadline).foregroundStyle(.secondary).padding() }
                ForEach(rows) { r in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(r.title).font(.subheadline.weight(.semibold))
                            Text(r.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(String(format: "%+.0f%%", r.change)).bold().foregroundStyle(r.change >= 0 ? Color.green : Color.red)
                    }
                    .padding(12)
                }
            }
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
            Text("Similar lifts count toward each other, and machine weights are adjusted per gym.").font(.caption).foregroundStyle(.secondary)

            SectionHeader(title: "Hard sets this week vs target").padding(.top, 8)
            let weekly = Store.weeklySets(finished)
            VStack(spacing: 10) {
                ForEach(muscles.filter { majorMuscles.contains($0) || weekly[$0] != nil }, id: \.self) { m in
                    HStack {
                        Text(m).font(.subheadline).frame(width: 96, alignment: .leading)
                        ProgressView(value: min(Double(weekly[m, default: 0]) / Double(goal.weeklySets), 1)).tint(Color.muscle(m))
                        Text("\(weekly[m, default: 0])/\(goal.weeklySets)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 40)
                    }
                }
            }
            .card()
        }
    }

    /// The chart opens on a big lift you've logged (bench, squat, deadlift), else the exercise you've logged most.
    static func defaultLift(_ names: [String], _ finished: [Workout]) -> String {
        if let big = ["Barbell Bench Press", "Back Squat", "Deadlift"].first(where: names.contains) { return big }
        let counts = Dictionary(finished.flatMap(\.entries).map { ($0.exerciseName, 1) }, uniquingKeysWith: +)
        return names.max { (counts[$0] ?? 0, $1) < (counts[$1] ?? 0, $0) } ?? ""
    }

    /// Movement pattern → average % change of estimated max across its exercises over 8 weeks.
    private func patterns(_ finished: [Workout]) -> [PatternRow] {
        let since = Date.now.addingTimeInterval(-56 * 86_400)
        let recent = finished.filter { $0.start >= since }
        let lib = Store.library(ctx)
        let titles = ["squat": "Squat pattern", "bench": "Horizontal press", "press": "Overhead press", "hinge": "Hinge",
                      "pull": "Vertical pull", "row": "Row", "raise": "Raises", "curl": "Curls", "push": "Triceps",
                      "fly": "Flys", "rearfly": "Rear delts", "legext": "Leg extension", "legcurl": "Leg curl", "seatcurl": "Leg curl",
                      "thrust": "Hip thrust", "lunge": "Lunges", "dip": "Dips", "skull": "Triceps", "overhead": "Triceps",
                      "facepull": "Rear delts", "seatrow": "Row", "shrug": "Traps", "uprow": "Upright row", "pushup": "Horizontal press", "nordic": "Leg curl"]
        var byPattern: [String: [(String, Double)]] = [:]
        for name in Set(recent.flatMap(\.entries).filter { muscles.contains($0.muscle) }.map(\.exerciseName)) {
            guard let ex = lib[name], let c = Strength.change(Store.e1RMSeries(name, workouts: recent, gyms: gyms).map(\.value)) else { continue }
            byPattern[ex.pattern, default: []].append((name, c))
        }
        return byPattern.map { k, v in
            PatternRow(title: titles[k] ?? k.capitalized, detail: v.map { $0.0 }.sorted().joined(separator: " · "),
                       change: v.map { $0.1 }.reduce(0, +) / Double(v.count))
        }
        .sorted { $0.title < $1.title }
    }
}

struct PatternRow: Identifiable {
    let title: String
    let detail: String
    let change: Double
    var id: String { title }
}

struct BodyView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \BodyLog.date) private var logs: [BodyLog]
    @Query(sort: \Measurement.date) private var measures: [Measurement]
    @AppStorage(Prefs.goalWeight) private var goalWeight = 0.0
    @State private var checkIn = false
    @State private var stats = false

    var body: some View {
        let weights = logs.compactMap { l in l.weight.map { Point(date: l.date, value: $0) } }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading) {
                        Text("Body weight").font(.caption).foregroundStyle(.secondary)
                        Text(weights.last.map { "\(fmtWeight($0.value)) lbs" } ?? "No weigh-ins").font(.title.bold())
                    }
                    Spacer()
                    Button("Weigh in") { checkIn = true }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
                if weights.count >= 2 {
                    Chart {
                        ForEach(weights) { p in
                            LineMark(x: .value("Date", p.date), y: .value("lbs", p.value)).foregroundStyle(Color.accent)
                            PointMark(x: .value("Date", p.date), y: .value("lbs", p.value)).foregroundStyle(Color.accent).symbolSize(16)
                        }
                        if goalWeight > 0 {
                            RuleMark(y: .value("Goal", goalWeight)).foregroundStyle(.green).lineStyle(StrokeStyle(dash: [4, 4]))
                                .annotation(position: .top, alignment: .trailing) { Text("Goal \(fmtWeight(goalWeight))").font(.caption2).foregroundStyle(.green) }
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 180)
                }
                if goalWeight > 0, let last = weights.last {
                    Text("\(fmtWeight(abs(last.value - goalWeight))) lbs to go").font(.caption).foregroundStyle(.secondary)
                }
            }
            .card()

            let tracked = Measurement.names.compactMap { n -> (String, Double, Double)? in
                let ms = measures.filter { $0.name == n }
                guard let a = ms.first, let b = ms.last else { return nil }
                return (n, a.value, b.value)
            }
            if !tracked.isEmpty {
                SectionHeader(title: "Measurements", action: ("Update", { stats = true })).padding(.top, 8)
                VStack(spacing: 10) {
                    ForEach(tracked.indices, id: \.self) { i in
                        let m = tracked[i]
                        HStack {
                            Text(m.0)
                            Spacer()
                            Text("\(fmtWeight(m.1)) → ").foregroundStyle(.secondary)
                            Text("\(fmtWeight(m.2)) in").bold()
                            let d = m.2 - m.1
                            Text(d == 0 ? "–" : String(format: "%+.1f", d)).font(.subheadline.bold()).frame(width: 50, alignment: .trailing)
                                .foregroundStyle(d == 0 ? Color.secondary : (m.0 == "Waist") == (d < 0) ? Color.green : Color.orange)
                        }
                        .monospacedDigit()
                    }
                }
                .card()
            }

            BodyStatsCard()
            PlanCard()
            PhysiqueCard()
        }
        .sheet(isPresented: $checkIn) { CheckInSheet() }
        .sheet(isPresented: $stats) { BodyStatsSheet() }
    }
}

struct HistoryView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Workout.start, order: .reverse) private var workouts: [Workout]
    @State private var deleting: Workout?
    @AppStorage(Prefs.startMonth) private var startMonth = 0
    @AppStorage(Prefs.startYear) private var startYear = 0
    @AppStorage(Prefs.trainingYears) private var legacyYears = 0.0
    @AppStorage(Prefs.firstOpened) private var firstOpened = 0.0
    @State private var editingStart = false
    @State private var month = Date.now
    @State private var opened: Workout?
    @State private var loggingPR = false

    var body: some View {
        let finished = workouts.filter { $0.end != nil }
        VStack(alignment: .leading, spacing: 12) {
            let since = LiftingSince.start(month: startMonth, year: startYear, firstWorkout: finished.last?.start, legacyYears: legacyYears)
            let inApp = min(firstOpened > 0 ? Date(timeIntervalSince1970: firstOpened) : .now, finished.last?.start ?? .now)
            Button { editingStart = true } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LIFTING FOR").font(.caption2.weight(.bold)).tracking(0.6).foregroundStyle(.secondary)
                    Text(since.map { LiftingSince.text(from: $0) } ?? "Not started").font(.title.bold()).foregroundStyle(.primary)
                    Text((startYear > 0 ? "Since about \(startMonth > 0 ? Calendar.current.shortMonthSymbols[startMonth - 1] + " " : "")\(String(startYear)) · " : "Tap to add when you started · ")
                         + "\(LiftingSince.text(from: inApp)) in Lifta")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .card()
            HStack(spacing: 8) {
                StatTile(value: "🔥 \(Streak.weeks(finished.map(\.start), freezes: true))", label: "week streak")
                StatTile(value: "\(finished.filter { Calendar.current.isDate($0.start, equalTo: month, toGranularity: .month) }.count)", label: "this month")
                StatTile(value: "\(finished.count)", label: "total workouts")
            }
            MonthGrid(month: $month, days: Set(finished.map { Calendar.current.startOfDay(for: $0.start) })) { day in
                opened = finished.first { Calendar.current.isDate($0.start, inSameDayAs: day) }
            }
            .deleteWorkoutDialog($deleting) { Store.deleteWorkout($0, ctx) }
            Button { loggingPR = true } label: {
                Label("Log a PR or past lift", systemImage: "trophy").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            SectionHeader(title: "Recent").padding(.top, 8)
            VStack(spacing: 0) {
                ForEach(finished.prefix(20)) { w in
                    NavigationLink { WorkoutSummary(workout: w) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(w.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                Text(w.allSets.contains(where: \.done)
                                     ? "\(w.start.formatted(date: .abbreviated, time: .omitted)) · \(w.gymName) · \(w.minutes) min · \(w.allSets.filter(\.isHard).count) sets"
                                     : "\(w.start.formatted(date: .abbreviated, time: .omitted)) · no sets logged")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(12)
                    }
                    .contextMenu {
                        Button(role: .destructive) { deleting = w } label: { Label("Delete workout", systemImage: "trash") }
                    }
                    .swipeToDelete { deleting = w }
                }
            }
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
            if !finished.isEmpty { Text("Tap a day or a workout to see and edit it. Swipe a workout left to delete it.").font(.caption).foregroundStyle(.secondary) }
        }
        .navigationDestination(item: $opened) { WorkoutSummary(workout: $0) }
        .sheet(isPresented: $loggingPR) { LogLiftSheet() }
        .sheet(isPresented: $editingStart) {
            NavigationStack {
                Form {
                    Section {
                        StartedLiftingPicker(month: $startMonth, year: $startYear)
                    } footer: { Text("A rough guess is fine. Lifta adds the time since then, so this is your real training age, not just time in the app.") }
                }
                .navigationTitle("When did you start?")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { if startYear > 0 { legacyYears = 0 }; editingStart = false } } }
            }
            .presentationDetents([.medium])
        }
    }
}

/// A lift done outside the app (or a PR you forgot to log), saved on its own date.
struct LogLiftSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.gym) private var gymName = ""
    @State private var exercise: Exercise?
    @State private var picking = false
    @State private var weight: Double = 0
    @State private var reps = 1
    @State private var date = Date.now
    @State private var videoItem: PhotosPickerItem?
    @State private var video: String?
    @State private var videoNote: String?

    var body: some View {
        NavigationStack {
            Form {
                Button { picking = true } label: {
                    HStack { Text("Exercise").foregroundStyle(.primary); Spacer(); Text(exercise?.name ?? "Choose").foregroundStyle(.secondary) }
                }
                HStack { Text("Weight (lbs)"); Spacer(); TextField("0", value: $weight, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                Stepper("Reps: \(reps)", value: $reps, in: 1...50)
                DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                Section {
                    PhotosPicker(selection: $videoItem, matching: .videos) {
                        Label(video == nil ? "Add a video of the lift" : "Video added", systemImage: video == nil ? "video.badge.plus" : "checkmark.circle.fill")
                    }
                } footer: { Text(videoNote ?? "Optional. Proof for the PR; it's kept in Lifta.") }
            }
            .onChange(of: videoItem) { _, item in
                guard let item else { return }
                videoNote = "Adding video…"
                Task { video = await LiftVideo.save(item); videoNote = video == nil ? "Couldn't add that video." : nil }
            }
            .navigationTitle("Log a lift")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let exercise {
                            let s = Store.logPastLift(exercise, weight: weight, reps: reps, on: date, gym: gyms.current(gymName), ctx)
                            s.video = video
                            try? ctx.save()
                        }
                        dismiss()
                    }
                    .disabled(exercise == nil)
                }
            }
            .sheet(isPresented: $picking) { ExercisePicker { exercise = $0 } }
        }
    }
}

extension View {
    /// "Delete this workout?" confirmation shared by History and the workout summary.
    func deleteWorkoutDialog(_ w: Binding<Workout?>, onDelete: @escaping (Workout) -> Void) -> some View {
        confirmationDialog("Delete this workout?", isPresented: Binding(get: { w.wrappedValue != nil }, set: { if !$0 { w.wrappedValue = nil } }),
                           titleVisibility: .visible, presenting: w.wrappedValue) { x in
            Button("Delete \(x.name) from \(x.start.formatted(date: .abbreviated, time: .omitted))", role: .destructive) { onDelete(x) }
        } message: { _ in Text("Its sets are removed for good. Progress photos you took stay in Progress.") }
    }
}

struct MonthGrid: View {
    @Binding var month: Date
    let days: Set<Date>
    /// Tap a highlighted day to open what you did.
    var onTap: ((Date) -> Void)? = nil

    var body: some View {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .month, for: month)?.start ?? month
        let count = cal.range(of: .day, in: .month, for: start)?.count ?? 30
        let lead = (cal.component(.weekday, from: start) - cal.firstWeekday + 7) % 7
        let symbols = cal.veryShortWeekdaySymbols
        let ordered = Array(symbols[(cal.firstWeekday - 1)...] + symbols[..<(cal.firstWeekday - 1)])
        VStack(spacing: 8) {
            HStack {
                Button { month = cal.date(byAdding: .month, value: -1, to: month) ?? month } label: { Image(systemName: "chevron.left") }
                Spacer()
                Text(start.formatted(.dateTime.month(.wide).year())).font(.headline)
                Spacer()
                Button { month = cal.date(byAdding: .month, value: 1, to: month) ?? month } label: { Image(systemName: "chevron.right") }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 6) {
                ForEach(Array(ordered.enumerated()), id: \.offset) { Text($0.element).font(.caption2).foregroundStyle(.secondary) }
                ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 34) }
                ForEach(0..<count, id: \.self) { i in
                    let d = cal.date(byAdding: .day, value: i, to: start) ?? start
                    Button { onTap?(d) } label: {
                        Text("\(i + 1)").font(.subheadline.monospacedDigit())
                            .frame(width: 34, height: 34)
                            .background(days.contains(d) ? Color.accent : .clear, in: Circle())
                            .overlay(Circle().stroke(cal.isDateInToday(d) ? Color.accent : .clear, lineWidth: 2))
                            .foregroundStyle(d > .now ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.primary)
                    }
                    .buttonStyle(.plain)
                    .disabled(onTap == nil || !days.contains(d))
                }
            }
        }
        .card()
    }
}

struct WorkoutSummary: View {
    let workout: Workout
    @Environment(\.modelContext) private var ctx
    @Query(sort: \BodyLog.date) private var logs: [BodyLog]
    @Query(sort: \Workout.start, order: .reverse) private var workouts: [Workout]
    @State private var adding: [BodyLog] = []
    @State private var deleting: Workout?
    @State private var addingExercise = false
    @State private var viewer: PhotoOpen?
    @State private var folder: PhotoFolder?
    @State private var playing: PlayVideo?
    @State private var pickingVideo = false
    @State private var videoItem: PhotosPickerItem?
    @State private var videoFor: SetLog?
    @State private var reordering = false
    @State private var supersetting: WorkoutExercise?
    @State private var swappingPast: WorkoutExercise?
    @State private var formFor: WorkoutExercise?
    @State private var vitals: WorkoutVitals?
    @AppStorage(Prefs.health) private var health = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let mine = logs.filter { $0.hasPhoto && $0.flag == nil && ($0.workoutStart == workout.start || Calendar.current.isDate($0.date, inSameDayAs: workout.start)) }
        List {
            Section {
                if !mine.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(PhotosView.folders(mine), id: \.first!.persistentModelID) { g in
                                Button { if g.count == 1 { viewer = PhotoOpen(photos: mine, start: mine.firstIndex { $0 === g[0] } ?? 0) } else { folder = PhotoFolder(photos: g) } } label: {
                                    Thumb(log: g[0], label: g[0].pose.flatMap { PhysiquePose.named($0)?.name } ?? g[0].allTags.first ?? "")
                                        .frame(width: 84)
                                        .overlay(alignment: .topLeading) {
                                            if g.count > 1 {
                                                Label("\(g.count)", systemImage: "square.stack.fill").font(.system(size: 10, weight: .bold))
                                                    .padding(.horizontal, 4).padding(.vertical, 2).background(.black.opacity(0.6), in: Capsule()).padding(4)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                PhotoBatch(added: $adding, workoutStart: workout.start, muscles: workout.sortedEntries.map(\.muscle), showAdded: false)
            } header: { Text("Best shots that day") }
            let trained = Array(Set(workout.entries.map(\.muscle)).union(workout.pump.keys)).sorted()
            if !trained.isEmpty {
                Section {
                    ForEach(trained, id: \.self) { m in
                        let n = workout.pump[m] ?? 0
                        let guess = n == 0 ? RecoveryData.pump(workout, m, history: workouts) : 0
                        HStack {
                            Text(m)
                            Spacer()
                            ForEach(1...5, id: \.self) { k in
                                Button { workout.pump[m] = (n == k ? 0 : k) } label: {
                                    Image(systemName: k <= n ? "circle.fill" : "circle").foregroundStyle(k <= n ? Color.accent : k <= guess ? Color.accent.opacity(0.6) : Color.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(m) pump \(n) out of 5")
                        .accessibilityAdjustableAction { d in workout.pump[m] = max(0, min(5, n + (d == .increment ? 1 : -1))) }
                    }
                } header: { Text("Pump") } footer: { Text("Tap a dot to set how pumped each muscle got. Colored outlines are Lifta's guess.") }
            }
            if let vitals, !vitals.isEmpty { WorkoutVitalsSection(vitals: vitals) }
            let list = workout.sortedEntries
            ForEach(Array(list.enumerated()), id: \.element.id) { idx, e in
                Section {
                    ForEach(Array(e.sortedSets.filter(\.done).enumerated()), id: \.element.id) { i, s in
                        PastSetRow(set: s, number: i + 1, bodyweight: Bodyweight.check(e.exerciseName, equipment: e.equipment), onDelete: { Store.delete(s, ctx) }) {
                            playing = s.video.map { PlayVideo(url: LiftVideo.url($0)) }
                        }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { Store.delete(s, ctx) } label: { Label("Delete", systemImage: "trash") }
                            }
                            .swipeActions(edge: .leading) {
                                Button { videoFor = s; pickingVideo = true } label: { Label("Video", systemImage: "video.badge.plus") }.tint(.blue)
                            }
                    }
                    Button { Store.addPastSet(to: e, ctx) } label: { Label("Add set", systemImage: "plus") }.font(.subheadline)
                } header: {
                    HStack(spacing: 8) {
                        MiniBody(muscle: e.muscle, size: 26)
                        Text(e.exerciseName).textCase(nil).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        if e.superset != 0 { SupersetPill(group: e.superset) }
                        Spacer()
                        Menu {
                            if idx + 1 < list.count {
                                let next = list[idx + 1]
                                Button { Store.toggleSuperset(e, with: next) } label: {
                                    Label(e.superset != 0 && e.superset == next.superset ? "Undo superset" : "Superset with \(next.exerciseName)", systemImage: "link")
                                }
                            }
                            Button { supersetting = e } label: { Label("Add a superset exercise", systemImage: "plus.square.on.square") }
                            Button { swappingPast = e } label: { Label("Swap exercise", systemImage: "arrow.left.arrow.right") }
                            if let ex = Store.easier(e.exerciseName, gym: nil, Store.library(ctx)) {
                                Button { rename(e, to: ex) } label: { Label("Change to easier: \(ex.name)", systemImage: "arrow.down") }
                            }
                            Button { formFor = e } label: { Label("Form, setup & history", systemImage: "info.circle") }
                            Button { Store.addPastSet(to: e, ctx) } label: { Label("Add set", systemImage: "plus") }
                            Button { reordering = true } label: { Label("Reorder exercises", systemImage: "arrow.up.arrow.down") }
                            Button(role: .destructive) { Store.remove(e, ctx) } label: { Label("Remove exercise", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis.circle").font(.body) }
                        .accessibilityLabel("Options for \(e.exerciseName)")
                    }
                    // Hold and drag an exercise's header onto another to move it.
                    .draggable(e.uid) { Text(e.exerciseName).padding(8).background(Color.surface, in: Capsule()) }
                    .dropDestination(for: String.self) { ids, _ in
                        guard let id = ids.first, id != e.uid else { return false }
                        withAnimation { Store.moveEntry(workout, uid: id, to: e) }
                        return true
                    }
                }
            }
            Section {
                Button { addingExercise = true } label: { Label("Add exercise", systemImage: "plus") }
            } footer: {
                Text("Tap a weight or rep count to fix it, then Save. Swipe left on a set to delete it, right to add a video. ⋯ on an exercise to superset, reorder or remove it.")
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .keyboardDone()
        .navigationTitle(workout.name)
        .sheet(isPresented: $addingExercise) {
            ExercisePicker { ex in Store.addPastExercise(ex, to: workout, ctx) }
        }
        .sheet(item: $supersetting) { e in
            ExercisePicker { ex in
                Store.addPastExercise(ex, to: workout, ctx)
                // Put it right after `e` and pair them.
                if let added = workout.sortedEntries.last(where: { $0.exerciseName == ex.name }) {
                    var l = workout.sortedEntries.filter { $0 !== added }
                    if let i = l.firstIndex(where: { $0 === e }) { l.insert(added, at: i + 1) } else { l.append(added) }
                    for (n, x) in l.enumerated() { x.order = n }
                    if e.superset == 0 || added.superset != e.superset { Store.toggleSuperset(e, with: added) }
                }
            }
        }
        .sheet(isPresented: $reordering) { ReorderSheet(workout: workout) }
        .sheet(item: $swappingPast) { e in ExercisePicker { ex in rename(e, to: ex) } }
        .sheet(item: $formFor) { e in
            if let ex = Store.library(ctx)[e.exerciseName] { NavigationStack { HowToView(exercise: ex) } }
        }
        .sheet(item: $viewer) { v in PhotoPager(photos: v.photos, start: v.start) }
        .sheet(item: $folder) { PhotoFolderSheet(folder: $0) }
        .fullScreenCover(item: $playing) { v in VideoPlayer(player: AVPlayer(url: v.url)).ignoresSafeArea().overlay(alignment: .topLeading) {
            Button { playing = nil } label: { Image(systemName: "xmark.circle.fill").font(.title).padding() }.accessibilityLabel("Close video")
        } }
        .photosPicker(isPresented: $pickingVideo, selection: $videoItem, matching: .videos)
        .onChange(of: videoItem) { _, item in
            guard let item, let s = videoFor else { return }
            Task { if let name = await LiftVideo.save(item) { s.video = name; try? ctx.save() }; videoItem = nil }
        }
        .onDisappear { try? ctx.save() }
        .task {
            guard health, let end = workout.end, end > workout.start else { return }
            vitals = await Vitals.workout(from: workout.start, to: end)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(role: .destructive) { deleting = workout } label: { Image(systemName: "trash") }.accessibilityLabel("Delete workout")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { hideKeyboard(); try? ctx.save(); dismiss() }.bold()
            }
            ToolbarItem(placement: .secondaryAction) {
                Button { reordering = true } label: { Label("Reorder exercises", systemImage: "arrow.up.arrow.down") }
            }
        }
        .deleteWorkoutDialog($deleting) { w in dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { Store.deleteWorkout(w, ctx) } }
    }

    /// A past exercise was really something else: relabel it, keeping the logged sets.
    private func rename(_ e: WorkoutExercise, to ex: Exercise) {
        e.swappedFrom = e.swappedFrom ?? e.exerciseName
        e.exerciseName = ex.name
        e.muscle = ex.muscle
        e.equipment = ex.equipment
        e.isCompound = ex.isCompound
        try? ctx.save()
    }
}

/// First vs latest photo of one body part.
struct CompareSheet: View {
    @State var tag: String
    @Query(sort: \BodyLog.date) private var logs: [BodyLog]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ps = logs.filter { $0.allTags.contains(tag) && $0.hasPhoto && $0.flag == nil }
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Body part", selection: $tag) { ForEach(PhotoTag.all, id: \.self) { Text($0) } }.pickerStyle(.menu)
                if let a = ps.first, let b = ps.last, ps.count >= 2 {
                    HStack(spacing: 8) {
                        ForEach([a, b]) { l in
                            VStack(spacing: 4) {
                                if let d = l.photo, let img = UIImage(data: d) {
                                    Image(uiImage: img).resizable().scaledToFill()
                                        .frame(minWidth: 0, maxWidth: .infinity).aspectRatio(3 / 4, contentMode: .fit).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                Text(l.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } else {
                    Text("Take at least two \(tag.lowercased()) photos to compare.").foregroundStyle(.secondary).padding(.top, 40)
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Compare")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Squat, bench and deadlift up top: estimated 1RM, an 8-week sparkline and the total. Similar lifts count,
/// converted to the main lift (e.g. a hack squat counts toward squat).
struct BigThreeCard: View {
    let finished: [Workout]
    let gyms: [Gym]
    var onPick: (String) -> Void

    static let lifts: [(Ranking.Standard, String, Color)] = [
        (Ranking.squat, "Back Squat", .yellow), (Ranking.bench, "Barbell Bench Press", .pink), (Ranking.deadlift, "Deadlift", .teal)
    ]

    /// Best converted estimated max per session for a standard lift (weighted members only).
    static func series(_ s: Ranking.Standard, _ workouts: [Workout], _ gyms: [Gym]) -> [Point] {
        workouts.sorted { $0.start < $1.start }.compactMap { w in
            let vals = w.entries.compactMap { e -> Double? in
                guard let k = s.members[e.exerciseName], Ranking.bodyweightShare[e.exerciseName] == nil else { return nil }
                let f = gyms.named(w.gymName)?.factor(e.equipment)
                return e.sets.filter(\.isHard).map { Strength.e1RM(weight: Calibration.toBase($0.weight, factor: f), reps: $0.reps) * k }.max()
            }
            return vals.max().map { Point(date: w.start, value: $0.rounded()) }
        }
    }

    var body: some View {
        let since = Date.now.addingTimeInterval(-56 * 86_400)
        let data = Self.lifts.map { l in (l, Self.series(l.0, finished, gyms)) }
        let current = data.map { $0.1.last?.value ?? 0 }
        let total = current.reduce(0, +)
        let old = data.map { d in d.1.last(where: { $0.date < since })?.value ?? d.1.first?.value ?? 0 }.reduce(0, +)
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("BIG 3 TOTAL · ESTIMATED 1RM").font(.caption.bold()).tracking(1).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(total > 0 ? "\(fmtWeight(total)) lbs" : "—").font(.system(.largeTitle, design: .rounded).bold())
                    if total > 0, old > 0, total != old {
                        Text("\(total > old ? "+" : "−")\(fmtWeight(abs(total - old))) in 8 wk").font(.subheadline.bold())
                            .foregroundStyle(total > old ? Color.green : Color.orange)
                    }
                }
            }
            HStack(spacing: 8) {
                ForEach(Array(data.enumerated()), id: \.offset) { i, d in
                    Button { onPick(d.0.1) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(d.0.0.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                            Text(current[i] > 0 ? fmtWeight(current[i]) : "—").font(.system(.title3, design: .rounded).bold()).foregroundStyle(.primary)
                            Sparkline(values: d.1.filter { $0.date >= since }.map(\.value), color: d.0.2).frame(height: 26)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.chip, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(d.0.0.name), \(current[i] > 0 ? fmtWeight(current[i]) + " pounds" : "not logged")")
                }
            }
            if total == 0 {
                Text("Log a squat, bench or deadlift (or a similar lift) to fill these in.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct Sparkline: View {
    let values: [Double]
    let color: Color
    var body: some View {
        GeometryReader { g in
            if values.count >= 2, let lo = values.min(), let hi = values.max() {
                let span = max(hi - lo, 1)
                Path { p in
                    for (i, v) in values.enumerated() {
                        let pt = CGPoint(x: g.size.width * CGFloat(i) / CGFloat(values.count - 1),
                                         y: g.size.height * (1 - CGFloat((v - lo) / span)))
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            } else {
                Capsule().fill(color.opacity(0.3)).frame(height: 3).frame(maxHeight: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One logged set in a past workout, editable in place.
struct PastSetRow: View {
    @Bindable var set: SetLog
    let number: Int
    var bodyweight = false
    var onDelete: () -> Void = {}
    var onPlay: () -> Void = {}
    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Set type", selection: $set.kind) { ForEach(SetKind.allCases) { Text($0.title).tag($0.rawValue) } }
                Button(role: .destructive, action: onDelete) { Label("Delete set", systemImage: "trash") }
            } label: {
                Text(set.kind == SetKind.regular.rawValue ? "Set \(number)" : SetKind(rawValue: set.kind)?.title ?? set.kind).foregroundStyle(.primary)
            }
            Spacer()
            if bodyweight { Text(set.weight > 0 ? "BW +" : "BW").font(.caption).foregroundStyle(.secondary) }
            TextField(bodyweight ? "+0" : "lbs", value: $set.weight, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 64)
            Text("×").foregroundStyle(.secondary)
            TextField("reps", value: $set.reps, format: .number).keyboardType(.numberPad).frame(width: 40)
            Menu {
                Picker("Reps in reserve", selection: $set.rir) { ForEach(0..<5) { Text($0 == 4 ? "4+" : "\($0)").tag($0) } }
            } label: { Text("RIR \(set.rir)").font(.caption).foregroundStyle(.secondary) }
            if set.video != nil {
                Button(action: onPlay) { Image(systemName: "play.circle.fill").font(.title3) }.buttonStyle(.borderless).accessibilityLabel("Play video")
            }
        }
        .monospacedDigit()
        .contentShape(Rectangle())
        .onTapGesture { hideKeyboard() }   // tap beside the numbers to close the keyboard
        .contextMenu {
            Button { set.weight += 5 } label: { Label("+5 lbs", systemImage: "plus") }
            Button { set.weight = max(0, set.weight - 5) } label: { Label("−5 lbs", systemImage: "minus") }
            Button { set.reps += 1 } label: { Label("+1 rep", systemImage: "plus.circle") }
            Button { set.reps = max(0, set.reps - 1) } label: { Label("−1 rep", systemImage: "minus.circle") }
        }
    }
}

struct PlayVideo: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Videos of lifts (PR proof), copied into the app so they survive edits to your Photos library.
enum LiftVideo {
    static var folder: URL {
        let u = URL.documentsDirectory.appendingPathComponent("LiftVideos", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func url(_ name: String) -> URL { folder.appendingPathComponent(name) }

    /// Copies a picked video in and returns its file name.
    static func save(_ item: PhotosPickerItem) async -> String? {
        do {
            guard let m = try await item.loadTransferable(type: Movie.self) else { return nil }
            let name = UUID().uuidString + "." + (m.url.pathExtension.isEmpty ? "mov" : m.url.pathExtension)
            try FileManager.default.moveItem(at: m.url, to: url(name))
            return name
        } catch {
            print("LiftVideo: couldn't save: \(error)")
            return nil
        }
    }
}
