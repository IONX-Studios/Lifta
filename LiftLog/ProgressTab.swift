import Charts
import SwiftData
import SwiftUI

struct ProgressTab: View {
    enum Seg: String, CaseIterable { case lifts = "Lifts", bodyStats = "Body", history = "History" }
    @State private var seg = Seg.lifts

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SummaryCard()
                    Picker("", selection: $seg) { ForEach(Seg.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                    switch seg {
                    case .lifts: LiftsView()
                    case .bodyStats: BodyView()
                    case .history: HistoryView()
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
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
        let name = names.contains(selected) ? selected : (names.first ?? "")
        let pts = Store.e1RMSeries(name, workouts: finished, gyms: gyms)
        let goal = Goal(rawValue: goalRaw) ?? .hypertrophy

        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.splits.map { $0.0 }, id: \.self) { sp in
                        Button { split = sp } label: {
                            Text(sp).font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                                .foregroundStyle(split == sp ? Color.white : Color.primary)
                                .background(split == sp ? Color.red : Color(.tertiarySystemFill), in: Capsule())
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
                        AreaMark(x: .value("Date", p.date), y: .value("e1RM", p.value)).foregroundStyle(.red.opacity(0.15))
                        LineMark(x: .value("Date", p.date), y: .value("e1RM", p.value)).foregroundStyle(.red)
                        PointMark(x: .value("Date", p.date), y: .value("e1RM", p.value)).foregroundStyle(.red).symbolSize(20)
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
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
            Text("Similar lifts count toward each other, and machine weights are adjusted per gym.").font(.caption).foregroundStyle(.secondary)

            SectionHeader(title: "Hard sets this week vs target").padding(.top, 8)
            let weekly = Store.weeklySets(finished)
            VStack(spacing: 10) {
                ForEach(muscles, id: \.self) { m in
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
    @AppStorage(Prefs.height) private var height = ""
    @State private var checkIn = false
    @State private var filter = "All"
    @State private var camera = false
    @State private var comparing = false

    var body: some View {
        let weights = logs.compactMap { l in l.weight.map { Point(date: l.date, value: $0) } }
        let photos = logs.filter { $0.photo != nil && (filter == "All" || $0.tag == filter) }.reversed()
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
                            LineMark(x: .value("Date", p.date), y: .value("lbs", p.value)).foregroundStyle(.red)
                            PointMark(x: .value("Date", p.date), y: .value("lbs", p.value)).foregroundStyle(.red).symbolSize(16)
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
                SectionHeader(title: "Measurements", action: ("Update", { checkIn = true })).padding(.top, 8)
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

            SectionHeader(title: "Progress photos", action: ("Compare", { comparing = true })).padding(.top, 8)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(["All"] + PhotoTag.all, id: \.self) { t in
                        Button { filter = t } label: {
                            Text(t).font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                                .foregroundStyle(filter == t ? Color.white : Color.primary)
                                .background(filter == t ? Color.red : Color(.tertiarySystemFill), in: Capsule())
                        }
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                Button { camera = true } label: {
                    VStack(spacing: 4) { Image(systemName: "camera.fill").font(.title2); Text("Camera").font(.caption.bold()) }
                        .foregroundStyle(.red).frame(maxWidth: .infinity).aspectRatio(3 / 4, contentMode: .fit)
                        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }
                ForEach(Array(photos)) { l in
                    if let d = l.photo, let img = UIImage(data: d) {
                        Image(uiImage: img).resizable().scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity).aspectRatio(3 / 4, contentMode: .fit).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(alignment: .bottomLeading) {
                                Text("\(l.date.formatted(.dateTime.month().day())) · \(l.tag)").font(.caption2.bold()).shadow(radius: 2).padding(6)
                            }
                    }
                }
            }
            if photos.isEmpty {
                Text(filter == "All" ? "No progress photos yet." : "No \(filter.lowercased()) photos yet.").font(.subheadline).foregroundStyle(.secondary)
            }

            SectionHeader(title: "Stats").padding(.top, 8)
            VStack(spacing: 10) {
                HStack { Text("Height"); Spacer(); TextField("5'11\"", text: $height).multilineTextAlignment(.trailing) }
                Divider()
                HStack {
                    Text("Goal weight"); Spacer()
                    TextField("lbs", value: $goalWeight, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                    Text("lbs").foregroundStyle(.secondary)
                }
            }
            .card()
        }
        .sheet(isPresented: $checkIn) { CheckInSheet() }
        .fullScreenCover(isPresented: $camera) {
            CameraView(tag: filter == "All" ? "Front" : filter) { data, tag in
                ctx.insert(BodyLog(weight: nil, photo: data, tag: tag))
                try? ctx.save()
            }
        }
        .sheet(isPresented: $comparing) { CompareSheet(tag: filter == "All" ? "Front" : filter) }
    }
}

struct HistoryView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Workout.start, order: .reverse) private var workouts: [Workout]
    @State private var deleting: Workout?
    @State private var unit = TrainingAge.weeks
    @State private var month = Date.now

    var body: some View {
        let finished = workouts.filter { $0.end != nil }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Training for").font(.caption).foregroundStyle(.secondary)
                Text(finished.last.map { unit.text(from: $0.start) } ?? "Not started").font(.title.bold())
                Picker("Unit", selection: $unit) { ForEach(TrainingAge.allCases) { Text($0.rawValue.capitalized).tag($0) } }.pickerStyle(.segmented)
            }
            .card()
            HStack(spacing: 8) {
                StatTile(value: "🔥 \(Streak.weeks(finished.map(\.start)))", label: "week streak")
                StatTile(value: "\(finished.filter { Calendar.current.isDate($0.start, equalTo: month, toGranularity: .month) }.count)", label: "this month")
                StatTile(value: "\(finished.count)", label: "total workouts")
            }
            MonthGrid(month: $month, days: Set(finished.map { Calendar.current.startOfDay(for: $0.start) }))
                .deleteWorkoutDialog($deleting) { Store.deleteWorkout($0, ctx) }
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
                }
            }
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
            if !finished.isEmpty { Text("Press and hold a workout to delete it.").font(.caption).foregroundStyle(.secondary) }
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
                    Text("\(i + 1)").font(.subheadline.monospacedDigit())
                        .frame(width: 34, height: 34)
                        .background(days.contains(d) ? Color.red : .clear, in: Circle())
                        .overlay(Circle().stroke(cal.isDateInToday(d) ? Color.red : .clear, lineWidth: 2))
                        .foregroundStyle(d > .now ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.primary)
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
    @State private var adding: [PendingPhoto] = []
    @State private var deleting: Workout?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let mine = logs.filter { $0.workoutStart == workout.start && $0.photo != nil }
        List {
            Section {
                if !mine.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(mine) { l in
                                if let d = l.photo, let img = UIImage(data: d) {
                                    Image(uiImage: img).resizable().scaledToFill().frame(width: 84, height: 112)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(alignment: .bottomLeading) { Text(l.tag).font(.caption2.bold()).padding(4).shadow(radius: 2) }
                                }
                            }
                        }
                    }
                }
                PhotoBatch(photos: $adding)
                if !adding.isEmpty {
                    Button("Save \(adding.count) photo\(adding.count == 1 ? "" : "s") to this workout") {
                        Store.savePhotos(adding, workoutStart: workout.start, ctx)
                        try? ctx.save()
                        adding = []
                    }
                    .bold()
                }
            } header: { Text("Photos") }
            if !workout.pump.isEmpty {
                Section("Pump") {
                    ForEach(workout.pump.keys.sorted(), id: \.self) { m in
                        let n = workout.pump[m] ?? 0
                        HStack {
                            Text(m)
                            Spacer()
                            Text(String(repeating: "●", count: n)).foregroundStyle(.red) + Text(String(repeating: "●", count: max(0, 5 - n))).foregroundStyle(.tertiary)
                            Text("\(n)/5").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(m) pump \(n) out of 5")
                    }
                }
            }
            ForEach(workout.sortedEntries) { e in
                Section(e.exerciseName) {
                    ForEach(e.sortedSets.filter(\.done)) { s in
                        HStack {
                            Text(s.kind == "R" ? "Set \(s.order + 1)" : SetKind(rawValue: s.kind)?.title ?? s.kind)
                            Spacer()
                            Text("\(fmtWeight(s.weight)) × \(s.reps) @ RIR \(s.rir)").monospacedDigit()
                            if let r = s.restTaken { Text(fmtTime(r)).font(.caption).foregroundStyle(.secondary).frame(width: 44) }
                        }
                    }
                }
            }
        }
        .navigationTitle(workout.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(role: .destructive) { deleting = workout } label: { Image(systemName: "trash") }.accessibilityLabel("Delete workout")
            }
        }
        .deleteWorkoutDialog($deleting) { w in dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { Store.deleteWorkout(w, ctx) } }
    }
}

/// First vs latest photo of one body part.
struct CompareSheet: View {
    @State var tag: String
    @Query(sort: \BodyLog.date) private var logs: [BodyLog]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ps = logs.filter { $0.tag == tag && $0.photo != nil }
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
