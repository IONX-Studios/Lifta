import SwiftData
import SwiftUI

enum HomeSheet: String, Identifiable {
    case checkIn, gym, goal, settings
    var id: String { rawValue }
}

struct Suggestion: Identifiable {
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    let action: () -> Void
    var id: String { title }
}

struct HomeView: View {
    @Binding var tab: Tab
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Workout.start, order: .reverse) private var workouts: [Workout]
    @Query(sort: \Plan.created) private var plans: [Plan]
    @Query(sort: \BodyLog.date, order: .reverse) private var logs: [BodyLog]
    @Query(sort: \Gym.name) private var gyms: [Gym]
    @Query private var measures: [Measurement]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.gym) private var gymName = ""
    @AppStorage(Prefs.goalWeight) private var goalWeight = 0.0
    @State private var sheet: HomeSheet?

    private var goal: Goal { Goal(rawValue: goalRaw) ?? .hypertrophy }
    private var gym: Gym? { gyms.current(gymName) }
    private var active: Workout? { workouts.first { $0.end == nil } }
    private var finished: [Workout] { workouts.filter { $0.end != nil } }
    private var nextPlan: Plan? { Store.nextPlan(plans: plans, finished: finished) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    today
                    SectionHeader(title: "Quick actions").padding(.top, 8)
                    quickActions
                    if !suggestions.isEmpty {
                        SectionHeader(title: "For you").padding(.top, 8)
                        suggestionList
                    }
                    if !finished.isEmpty {
                        SectionHeader(title: "This week", action: ("History", { tab = .progress })).padding(.top, 8)
                        WeekCard(workouts: finished)
                    }
                    if goal.tracksBody && logs.contains(where: { $0.weight != nil }) {
                        SectionHeader(title: "Goal", action: ("Edit", { sheet = .goal })).padding(.top, 8)
                        goalCard
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .navigationTitle(Date.now.formatted(.dateTime.weekday(.wide).month().day()))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { sheet = .settings } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { sheet = .gym } label: { Label(gym?.name ?? "Gym", systemImage: "mappin.and.ellipse") }
                        .labelStyle(.titleAndIcon).buttonStyle(.bordered).buttonBorderShape(.capsule).font(.footnote.weight(.semibold))
                }
            }
            .sheet(item: $sheet) { s in
                switch s {
                case .gym: GymSheet()
                case .goal: GoalSheet()
                case .checkIn: CheckInSheet()
                case .settings: SettingsView()
                }
            }
        }
    }

    @ViewBuilder private var today: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let w = active {
                Text("IN PROGRESS").font(.caption.bold()).opacity(0.7)
                Text(w.name).font(.title.bold())
                Text("\(w.doneSets)/\(w.totalSets) sets · \(w.gymName)").font(.subheadline).opacity(0.85)
                Button { tab = .workout } label: { Label("Continue", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 10)
            } else if let p = nextPlan {
                Text("NEXT UP").font(.caption.bold()).opacity(0.7)
                Text(p.name).font(.title.bold())
                Text("\(p.items.count) exercises · \(p.items.reduce(0) { $0 + $1.sets }) sets · \(goal.title)").font(.subheadline).opacity(0.85)
                let weighted = p.sortedItems.filter { $0.weight > 0 }.prefix(4)
                if !weighted.isEmpty {
                    Text(weighted.map { "\($0.exerciseName.components(separatedBy: " ").last ?? "") \(fmtWeight($0.weight))" }
                        .joined(separator: " · ")).font(.caption).opacity(0.85)
                }
                HStack {
                    Button { start(p) } label: { Label("Start", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                    Button("Change") { tab = .plans }.buttonStyle(.bordered).tint(.white)
                }
                .controlSize(.large).padding(.top, 10)
            } else {
                Text("No plans yet").font(.title2.bold())
                Button("Start empty workout") { start(nil) }.buttonStyle(.borderedProminent).padding(.top, 8)
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color(red: 0.42, green: 0.08, blue: 0.07), Color(red: 0.14, green: 0.05, blue: 0.05)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18))
    }

    private var quickActions: some View {
        HStack(spacing: 8) {
            action("Check-in", "scalemass") { sheet = .checkIn }
            action("Empty", "plus") { if active == nil { start(nil) } else { tab = .workout } }
            action("Gym", "mappin.and.ellipse") { sheet = .gym }
            action("Goal", "target") { sheet = .goal }
        }
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.headline).foregroundStyle(.red)
                    .frame(width: 36, height: 36).background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var suggestionList: some View {
        VStack(spacing: 0) {
            ForEach(suggestions) { s in
                Button(action: s.action) {
                    HStack(spacing: 12) {
                        Image(systemName: s.icon).foregroundStyle(s.tint).frame(width: 30, height: 30)
                            .background(s.tint.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Text(s.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(12)
                }
                if s.id != suggestions.last?.id { Divider().padding(.leading, 54) }
            }
        }
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var goalCard: some View {
        let weights = logs.compactMap(\.weight)
        let current = weights.first ?? 0, first = weights.last ?? current
        let progress = first == goalWeight ? 0 : (first - current) / (first - goalWeight)
        return Button { tab = .progress } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(goal.title).font(.headline).foregroundStyle(.primary)
                Text(weights.isEmpty ? "Log your first weigh-in" : "\(fmtWeight(current)) lbs → \(fmtWeight(goalWeight)) lbs")
                    .font(.caption).foregroundStyle(.secondary)
                ProgressView(value: min(max(progress, 0), 1)).tint(.green)
            }
            .card()
        }
    }

    private func start(_ p: Plan?) {
        Store.startWorkout(plan: p, gym: gym, goal: goal, ctx)
        tab = .workout
    }

    private func daysSince(_ d: Date?) -> Int { d.map { Int(Date.now.timeIntervalSince($0) / 86_400) } ?? Int.max }

    /// Deterministic nudges from your own data.
    private var suggestions: [Suggestion] {
        var r: [Suggestion] = []
        if let facts = Insights.facts(workouts: workouts, gyms: gyms, logs: logs, measures: measures) {
            r.append(Suggestion(icon: "sparkles", tint: .red, title: "Your progress summary is ready",
                                detail: facts.prefix(2).joined(separator: " · ")) { tab = .progress })
        }
        if let last = finished.first, last.pump.isEmpty, let end = last.end, Date.now.timeIntervalSince(end) < 12 * 3600 {
            r.append(Suggestion(icon: "drop.fill", tint: .pink, title: "How was the pump?",
                                detail: "Rate \(last.name) and add today's weight and photos") { Router.shared.checkIn = true })
        }
        let lastWeigh = logs.first { $0.weight != nil }?.date
        if goal.tracksBody || lastWeigh != nil, daysSince(lastWeigh) >= 3 {
            r.append(Suggestion(icon: "scalemass", tint: .green, title: "Log your weight",
                                detail: lastWeigh == nil ? "No weigh-ins yet" : "Last weigh-in \(daysSince(lastWeigh)) days ago") { sheet = .checkIn })
        }
        let lastPhoto = logs.first { $0.photo != nil }?.date
        if goal.tracksBody, daysSince(lastPhoto) >= 7 {
            r.append(Suggestion(icon: "camera", tint: .purple, title: "Add a progress photo",
                                detail: lastPhoto == nil ? "Take a starting photo" : "\(daysSince(lastPhoto)) days since the last one") { sheet = .checkIn })
        }
        if active == nil, let p = nextPlan, let item = p.sortedItems.first, let s = Store.lastSession(item.exerciseName, ctx)?.sets.first {
            r.append(Suggestion(icon: "arrow.up", tint: .red, title: "\(item.exerciseName): beat \(fmtWeight(s.weight)) × \(s.reps)",
                                detail: "Last time at RIR \(s.rir) · starts \(p.name)") { start(p) })
        }
        let weekly = Store.weeklySets(finished)
        let trained = Set(finished.prefix(12).flatMap(\.entries).map(\.muscle))
        if let low = majorMuscles.filter({ trained.contains($0) }).min(by: { weekly[$0, default: 0] < weekly[$1, default: 0] }),
           weekly[low, default: 0] < goal.weeklySets / 2 {
            r.append(Suggestion(icon: "exclamationmark.triangle", tint: .orange, title: "\(low) is behind this week",
                                detail: "\(weekly[low, default: 0]) of \(goal.weeklySets) hard sets") { tab = .plans })
        }
        if let last = finished.first {
            let worst = last.entries.flatMap { e in e.sets.compactMap { s in s.restTaken.map { ($0 - e.restSeconds, $0, e) } } }.max { $0.0 < $1.0 }
            if let w = worst, w.0 > 60 {
                r.append(Suggestion(icon: "timer", tint: .cyan, title: "You rested \(fmtTime(w.1)) on \(w.2.exerciseName)",
                                    detail: "Suggested \(fmtTime(w.2.restSeconds)) — the timer will nudge you") { tab = .workout })
            }
        }
        return r
    }
}

struct WeekCard: View {
    let workouts: [Workout]
    var body: some View {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        let trained = Set(workouts.map { cal.startOfDay(for: $0.start) })
        let count = days.filter { trained.contains($0) }.count
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("🔥 \(Streak.weeks(workouts.map(\.start)))-week streak").font(.headline)
                Spacer()
                Text("\(count) workout\(count == 1 ? "" : "s") this week").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                ForEach(days, id: \.self) { d in
                    VStack(spacing: 4) {
                        Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(.secondary)
                        Text(d.formatted(.dateTime.day())).font(.footnote.weight(.semibold))
                            .frame(width: 30, height: 30)
                            .background(trained.contains(d) ? Color.red : Color(.tertiarySystemFill), in: Circle())
                            .overlay(Circle().stroke(cal.isDateInToday(d) ? Color.red : .clear, lineWidth: 2).padding(-3))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .card()
    }
}
