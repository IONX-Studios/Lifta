import SwiftData
import SwiftUI

/// The Workout tab when no workout is running: start from a split, your workouts, the exercise library.
struct WorkoutHub: View {
    @Binding var tab: Tab
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Plan.created) private var plans: [Plan]
    @Query(filter: #Predicate<Workout> { $0.end != nil }, sort: \Workout.start, order: .reverse) private var finished: [Workout]
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.gym) private var gymName = ""
    @AppStorage(Prefs.mesoLength) private var meso = 0
    @AppStorage(Prefs.mesoStart) private var mesoStart = 0.0
    @State private var editing: Plan?
    @State private var building: Splits.Kind?
    @State private var showLibrary = false
    @State private var showPrograms = false
    @State private var ads = Ads.shared
    @State private var showAd = false
    /// A workout you tapped; it takes the big card (with Start) instead of the one due next.
    @State private var chosen: Plan?

    private var goal: Goal { Goal(rawValue: goalRaw) ?? .hypertrophy }
    private var next: Plan? { chosen.flatMap { c in plans.first { $0.persistentModelID == c.persistentModelID } } ?? Store.nextPlan(plans: plans, finished: finished) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                crewStrip
                splitGrid
                myWorkouts
                Button { showLibrary = true } label: {
                    HStack {
                        Label("Exercise library", systemImage: "books.vertical").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("Swap, learn, easier versions").font(.caption).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(14).background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                AdBanner()
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .themedScreen()
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $editing) { PlanEditor(plan: $0) }
        .navigationDestination(item: $building) { SplitBuilder(kind: $0, tab: $tab) }
        .sheet(isPresented: $showLibrary) { ExercisesView() }
        .sheet(isPresented: $showPrograms) { ProgramsSheet() }
        .fullScreenCover(isPresented: $showAd) { InterstitialAd() }
        .task(id: ads.interstitialPending) {
            guard ads.interstitialPending else { return }
            try? await Task.sleep(for: .milliseconds(700)) // let the finish sheet close first
            ads.interstitialPending = false
            showAd = true
        }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(eyebrow).font(.caption.weight(.semibold)).tracking(1.2).foregroundStyle(.secondary)
                Text("Workout").font(.system(size: 34, weight: .bold, design: .rounded))
            }
            Spacer()
            Button { start(nil) } label: {
                Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(Color.onAccent)
                    .frame(width: 44, height: 44).background(Color.accent, in: Circle())
            }
            .accessibilityLabel("Start an empty workout")
        }
        .padding(.top, 8)
    }

    private var eyebrow: String {
        let day = Date.now.formatted(.dateTime.weekday(.wide)).uppercased()
        guard meso > 1 else { return day }
        return "\(day) · WEEK \(Meso.week(start: Date(timeIntervalSince1970: mesoStart), length: meso) + 1)"
    }

    private var crewStrip: some View {
        Button { tab = .crew } label: {
            HStack(spacing: 10) {
                Image(systemName: "person.2.fill").foregroundStyle(Color.accent)
                    .frame(width: 32, height: 32).background(Color.chip, in: Circle())
                (Text("Train with friends").bold() + Text("  share machines, race volume").foregroundColor(.secondary)).font(.footnote)
                Spacer(minLength: 0)
                Text("Crew").font(.footnote.weight(.semibold)).foregroundStyle(Color.accent)
            }
            .padding(10).background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private var splitGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow(text: "Start from a split")
                Spacer()
                Button("All programs") { showPrograms = true }.font(.footnote.weight(.semibold))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Splits.Kind.allCases) { k in
                    Button { building = k } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 3) {
                                ForEach(k.muscles, id: \.self) { m in Capsule().fill(Color.muscle(m)).frame(height: 4) }
                            }
                            Text(k.rawValue).font(.system(.headline, design: .rounded)).foregroundStyle(.primary)
                            Text(k.blurb).font(.caption2).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var myWorkouts: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: "My workouts")
            if let p = next {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(chosen == nil ? "NEXT UP" : "SELECTED").font(.caption.weight(.bold)).tracking(1).foregroundStyle(Color.accent)
                            Text(p.name).font(.system(.title3, design: .rounded).bold())
                            Text("\(p.items.count) exercises · \(p.items.reduce(0) { $0 + $1.sets }) sets").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Start") { start(p) }.buttonStyle(PrimaryButtonStyle(height: 44))
                    }
                    MuscleChips(plan: p)
                }
                .padding(14)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.accent, lineWidth: 1.5))
                .contextMenu { planMenu(p) }
                .onTapGesture { editing = p }
            } else {
                Text("No workouts yet. Pick a split above to build one in seconds.").font(.subheadline).foregroundStyle(.secondary).card()
            }
            let others = plans.filter { $0.persistentModelID != next?.persistentModelID }
            if !others.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(others) { p in
                        Button { withAnimation(.snappy) { chosen = p } } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(p.name).font(.subheadline.weight(.bold)).foregroundStyle(.primary).lineLimit(1)
                                Text(lastDone(p)).font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        .contextMenu { planMenu(p) }
                    }
                }
                Text("Tap a workout to pick it, then Start. Tap the big card to edit; touch and hold to share or delete.").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func planMenu(_ p: Plan) -> some View {
        Button { start(p) } label: { Label("Start", systemImage: "play.fill") }
        Button { editing = p } label: { Label("Edit", systemImage: "pencil") }
        if let url = PlanShare.url(.init(name: p.name, from: nil, items: p.sortedItems.map { .init(exercise: $0.exerciseName, sets: $0.sets) })) {
            ShareLink(item: url, subject: Text(p.name), message: Text("Try my \(p.name) workout in Lifta")) {
                Label("Send to a friend", systemImage: "paperplane")
            }
        }
        Button(role: .destructive) { ctx.delete(p); try? ctx.save() } label: { Label("Delete", systemImage: "trash") }
    }

    private func lastDone(_ p: Plan) -> String {
        guard let w = finished.first(where: { $0.planName == p.name }) else { return "\(p.items.count) exercises" }
        return "Last: \(w.start.formatted(.dateTime.weekday(.abbreviated))) · \(w.minutes) min"
    }

    private func start(_ p: Plan?) {
        Store.startWorkout(plan: p, gym: gyms.current(gymName), goal: goal, ctx)
    }
}

struct MuscleChips: View {
    let plan: Plan
    @Query private var exercises: [Exercise]
    var body: some View {
        let lib = Dictionary(exercises.map { ($0.name, $0.muscle) }, uniquingKeysWith: { a, _ in a })
        let muscles = plan.sortedItems.compactMap { lib[$0.exerciseName] }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        HStack(spacing: 6) {
            ForEach(muscles.prefix(4), id: \.self) { m in
                Text(m).font(.caption2.weight(.semibold)).foregroundStyle(Color.muscle(m))
                    .padding(.horizontal, 8).padding(.vertical, 4).background(Color.muscle(m).opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

/// Build a workout from a split, fitted to your gym's equipment and how long you have.
struct SplitBuilder: View {
    let kind: Splits.Kind
    @Binding var tab: Tab
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var exercises: [Exercise]
    @Query private var plans: [Plan]
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.gym) private var gymName = ""
    @State private var length = Splits.Length.normal
    @State private var bodyweight = false
    @State private var items: [(name: String, sets: Int)] = []
    @State private var swapIndex: Int?
    @State private var adding = false

    private var goal: Goal { Goal(rawValue: goalRaw) ?? .hypertrophy }
    private var lib: [String: Exercise] { Dictionary(exercises.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a }) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(kind.rawValue.uppercased()) · TEMPLATE").font(.caption.weight(.bold)).tracking(1).foregroundStyle(Color.accent)
                        Text("\(kind.rawValue) day").font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("Built for your goal (\(goal.title.lowercased())) and the equipment at \(gyms.current(gymName)?.name ?? "your gym"). Edit anything.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Splits.Length.allCases) { l in chip("\(l.rawValue) min", on: length == l && !bodyweight) { bodyweight = false; length = l } }
                            chip("Bodyweight only", on: bodyweight) { bodyweight.toggle() }
                        }
                    }
                    VStack(spacing: 8) {
                        ForEach(Array(items.enumerated()), id: \.offset) { i, item in row(i, item) }
                        Button { adding = true } label: {
                            Label("Add exercise", systemImage: "plus").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            HStack(spacing: 10) {
                Button { save(); dismiss() } label: { Text("Save to my workouts").frame(maxWidth: .infinity) }
                    .buttonStyle(SecondaryButtonStyle())
                Button { let p = save(); Store.startWorkout(plan: p, gym: gyms.current(gymName), goal: goal, ctx); dismiss() } label: {
                    Text("Start now").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .disabled(items.isEmpty)
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(Color.themeBackground)
        }
        .themedScreen()
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: length, initial: true) { rebuild() }
        .onChange(of: bodyweight) { rebuild() }
        .sheet(item: Binding(get: { swapIndex.map(SwapIndex.init) }, set: { swapIndex = $0?.id })) { s in
            ExercisePicker { ex in if items.indices.contains(s.id) { items[s.id].name = ex.name } }
        }
        .sheet(isPresented: $adding) { ExercisePicker { ex in items.append((ex.name, 3)) } }
    }

    private struct SwapIndex: Identifiable { let id: Int }

    private func row(_ i: Int, _ item: (name: String, sets: Int)) -> some View {
        let ex = lib[item.name]
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3).fill(Color.muscle(ex?.muscle ?? "")).frame(width: 6).frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.subheadline.weight(.semibold))
                Text("\(item.sets) sets · rest \(fmtTime(ex?.restSeconds ?? 90))\(Seed.holds.contains(item.name) ? " · log seconds" : "")")
                    .font(.caption).foregroundStyle(.secondary)
                if let easy = Progressions.easier(than: item.name) {
                    Text("↓ Easier: \(easy)").font(.caption2.weight(.semibold)).foregroundStyle(.green)
                }
            }
            Spacer(minLength: 0)
            Stepper("Sets", value: Binding(get: { items[i].sets }, set: { items[i].sets = $0 }), in: 1...8).labelsHidden()
            Menu {
                Button { swapIndex = i } label: { Label("Swap", systemImage: "arrow.left.arrow.right") }
                if let easy = Progressions.easier(than: item.name), lib[easy] != nil {
                    Button { items[i].name = easy } label: { Label("Use easier: \(easy)", systemImage: "arrow.down") }
                }
                Button(role: .destructive) { items.remove(at: i) } label: { Label("Remove", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").frame(width: 32, height: 44)
            }
            .accessibilityLabel("Options for \(item.name)")
        }
        .padding(12)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func chip(_ title: String, on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(title).font(.footnote.weight(.semibold)).padding(.horizontal, 12).frame(height: 36)
                .foregroundStyle(on ? Color.onAccent : .primary)
                .background(on ? Color.accent : Color.surface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func rebuild() {
        let gym = gyms.current(gymName)
        let available = Dictionary(exercises.filter { gym?.has($0.equipment) != false }.map { ($0.replacedBy ?? $0.name, $0.equipment) },
                                   uniquingKeysWith: { a, _ in a })
        let compound = Set(exercises.filter(\.isCompound).map(\.name))
        items = Splits.build(kind, length: length, bodyweightOnly: bodyweight, available: available, compound: compound).map { (name: $0.0, sets: $0.1) }
    }

    @discardableResult private func save() -> Plan {
        var name = "\(kind.rawValue) day"
        var n = 2
        while plans.contains(where: { $0.name == name }) { name = "\(kind.rawValue) day \(n)"; n += 1 }
        let p = Plan(name: name, isCustom: true)
        ctx.insert(p)
        for (i, it) in items.enumerated() { p.items.append(PlanItem(exerciseName: it.name, sets: it.sets, order: i)) }
        try? ctx.save()
        return p
    }
}

/// The multi-day programs (PPL, Upper/Lower, 5×5, Full body) from before.
struct ProgramsSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue

    var body: some View {
        let goal = Goal(rawValue: goalRaw) ?? .hypertrophy
        NavigationStack {
            List {
                Section {
                    ForEach(Seed.templates.sorted { $0.goals.contains(goal) && !$1.goals.contains(goal) }, id: \.name) { t in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(t.name).font(.headline)
                                Text("\(t.meta) · \(t.days.map { $0.0 }.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Add") { Seed.use(t, ctx); try? ctx.save(); dismiss() }.buttonStyle(.bordered)
                        }
                        .opacity(t.goals.contains(goal) ? 1 : 0.5)
                    }
                } header: { Text("Suggested for \(goal.title)") } footer: { Text("Adds every day of the program to My workouts.") }
            }
            .themedScreen()
            .navigationTitle("Programs")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

/// A workout a friend sent as a link.
struct ImportPlanSheet: View {
    let payload: PlanShare.Payload
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var exercises: [Exercise]
    @Query private var plans: [Plan]

    var body: some View {
        let known = Set(exercises.map(\.name))
        let usable = payload.items.filter { known.contains($0.exercise) }
        NavigationStack {
            List {
                Section {
                    ForEach(Array(payload.items.enumerated()), id: \.offset) { _, it in
                        HStack {
                            Text(it.exercise).foregroundStyle(known.contains(it.exercise) ? .primary : .secondary)
                            Spacer()
                            Text(known.contains(it.exercise) ? "\(it.sets) sets" : "Not in your library").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: { Text(payload.from.map { "From \($0)" } ?? "Sent to you") }
                Section {
                    Button { save(usable) } label: { Text("Save to my workouts").bold().frame(maxWidth: .infinity) }
                        .disabled(usable.isEmpty)
                }
            }
            .themedScreen()
            .navigationTitle(payload.name)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } } }
        }
    }

    private func save(_ usable: [PlanShare.Payload.Item]) {
        var name = payload.name
        var n = 2
        while plans.contains(where: { $0.name == name }) { name = "\(payload.name) \(n)"; n += 1 }
        let p = Plan(name: name, isCustom: true)
        ctx.insert(p)
        for (i, it) in usable.enumerated() { p.items.append(PlanItem(exerciseName: it.exercise, sets: it.sets, order: i)) }
        try? ctx.save()
        dismiss()
    }
}
