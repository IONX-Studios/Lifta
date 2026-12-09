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
        }
    }
}

struct LiftsView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Workout.start) private var workouts: [Workout]
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @State private var selected = ""

    var body: some View {
        let finished = workouts.filter { $0.end != nil }
        let names = Array(Set(finished.flatMap(\.entries).filter { $0.sets.contains(where: \.isHard) }.map(\.exerciseName))).sorted()
        let name = names.contains(selected) ? selected : (names.first ?? "")
        let pts = Store.e1RMSeries(name, workouts: finished, gyms: gyms)
        let goal = Goal(rawValue: goalRaw) ?? .hypertrophy

        VStack(alignment: .leading, spacing: 12) {
            if names.isEmpty {
                Text("Finish a workout to see your progress.").foregroundStyle(.secondary).card()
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
                        AreaMark(x: .value("Date", p.date), y: .value("e1RM", p.value)).foregroundStyle(.blue.opacity(0.15))
                        LineMark(x: .value("Date", p.date), y: .value("e1RM", p.value)).foregroundStyle(.blue)
                        PointMark(x: .value("Date", p.date), y: .value("e1RM", p.value)).foregroundStyle(.blue).symbolSize(20)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 180)
                }
                .card()
            }

            SectionHeader(title: "Strength by movement · 8 weeks").padding(.top, 8)
            VStack(spacing: 0) {
                let rows = patterns(finished)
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
                ForEach(muscleOrder, id: \.self) { m in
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
                      "pull": "Vertical pull", "row": "Row", "raise": "Raises", "curl": "Curls", "push": "Triceps"]
        var byPattern: [String: [(String, Double)]] = [:]
        for name in Set(recent.flatMap(\.entries).map(\.exerciseName)) {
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
    @Query(sort: \BodyLog.date) private var logs: [BodyLog]
    @AppStorage(Prefs.goalWeight) private var goalWeight = 0.0
    @AppStorage(Prefs.height) private var height = ""
    @State private var checkIn = false

    var body: some View {
        let weights = logs.compactMap { l in l.weight.map { Point(date: l.date, value: $0) } }
        let photos = logs.filter { $0.photo != nil }.reversed()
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
                            LineMark(x: .value("Date", p.date), y: .value("lbs", p.value)).foregroundStyle(.blue)
                            PointMark(x: .value("Date", p.date), y: .value("lbs", p.value)).foregroundStyle(.blue).symbolSize(16)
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

            SectionHeader(title: "Progress photos").padding(.top, 8)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Array(photos)) { l in
                    if let d = l.photo, let img = UIImage(data: d) {
                        Image(uiImage: img).resizable().scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity).aspectRatio(3 / 4, contentMode: .fit).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(alignment: .bottomLeading) {
                                Text(l.date.formatted(.dateTime.month().day())).font(.caption2.bold()).shadow(radius: 2).padding(6)
                            }
                    }
                }
                Button { checkIn = true } label: {
                    Label("Add", systemImage: "plus").frame(maxWidth: .infinity).aspectRatio(3 / 4, contentMode: .fit)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(style: StrokeStyle(lineWidth: 2, dash: [6])).foregroundStyle(.tertiary))
                }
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
    }
}

struct HistoryView: View {
    @Query(sort: \Workout.start, order: .reverse) private var workouts: [Workout]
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
            SectionHeader(title: "Recent").padding(.top, 8)
            VStack(spacing: 0) {
                ForEach(finished.prefix(20)) { w in
                    NavigationLink { WorkoutSummary(workout: w) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(w.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                Text("\(w.start.formatted(date: .abbreviated, time: .omitted)) · \(w.gymName) · \(Int((w.end ?? w.start).timeIntervalSince(w.start) / 60)) min · \(w.allSets.filter(\.isHard).count) sets")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(12)
                    }
                }
            }
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        }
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
                        .background(days.contains(d) ? Color.blue : .clear, in: Circle())
                        .overlay(Circle().stroke(cal.isDateInToday(d) ? Color.blue : .clear, lineWidth: 2))
                        .foregroundStyle(d > .now ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.primary)
                }
            }
        }
        .card()
    }
}

struct WorkoutSummary: View {
    let workout: Workout
    var body: some View {
        List {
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
    }
}
