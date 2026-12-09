import SwiftData
import SwiftUI

struct PlansView: View {
    @Binding var tab: Tab
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Plan.created) private var plans: [Plan]
    @Query(filter: #Predicate<Workout> { $0.end == nil }) private var active: [Workout]
    @Query private var gyms: [Gym]
    @Query private var exercises: [Exercise]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.gym) private var gymName = ""
    @State private var showTemplates = false
    @State private var editing: Plan?

    private var goal: Goal { Goal(rawValue: goalRaw) ?? .hypertrophy }

    var body: some View {
        NavigationStack {
            List {
                Picker("", selection: $showTemplates) {
                    Text("My workouts").tag(false)
                    Text("Templates").tag(true)
                }
                .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())

                if showTemplates { templates } else { mine }
            }
            .navigationTitle("Plans")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { newPlan() } label: { Image(systemName: "plus") }.accessibilityLabel("New workout")
                }
            }
            .navigationDestination(item: $editing) { PlanEditor(plan: $0) }
        }
    }

    @ViewBuilder private var mine: some View {
        if plans.isEmpty { Text("No workouts yet. Tap + or use a template.").foregroundStyle(.secondary) }
        ForEach(plans) { p in
            Section {
                HStack {
                    VStack(alignment: .leading) {
                        HStack {
                            Text(p.name).font(.headline)
                            if p.isCustom { Text("Custom").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(.quaternary, in: Capsule()) }
                        }
                        Text("\(p.items.count) exercises").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Edit") { editing = p }.buttonStyle(.borderless)
                    Button("Start") {
                        Store.startWorkout(plan: p, gym: gyms.current(gymName), goal: goal, ctx)
                        tab = .workout
                    }
                    .buttonStyle(.borderless).fontWeight(.semibold).disabled(!active.isEmpty)
                }
                ForEach(p.sortedItems) { item in
                    HStack {
                        if let to = exercises.first(where: { $0.name == item.exerciseName })?.replacedBy {
                            (Text(to) + Text(" · instead of \(item.exerciseName)").foregroundColor(.secondary)).font(.subheadline)
                        } else {
                            Text(item.exerciseName).font(.subheadline)
                        }
                        Spacer()
                        Text("\(item.sets) sets").font(.caption).foregroundStyle(.secondary)
                        Text(item.weight > 0 ? "\(fmtWeight(item.weight)) lbs" : "—").font(.subheadline.weight(.semibold).monospacedDigit())
                            .frame(width: 70, alignment: .trailing)
                    }
                }
            }
        }
    }

    private var templates: some View {
        Section("Suggested for \(goal.title)") {
            ForEach(Seed.templates.sorted { $0.goals.contains(goal) && !$1.goals.contains(goal) }, id: \.name) { t in
                HStack {
                    VStack(alignment: .leading) {
                        Text(t.name).font(.headline)
                        Text("\(t.meta) · \(t.days.map { $0.0 }.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Use") { Seed.use(t, ctx); try? ctx.save(); showTemplates = false }.buttonStyle(.bordered)
                }
                .opacity(t.goals.contains(goal) ? 1 : 0.5)
            }
        }
    }

    private func newPlan() {
        let p = Plan(name: "New workout", isCustom: true)
        ctx.insert(p)
        editing = p
    }
}

struct PlanEditor: View {
    @Bindable var plan: Plan
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false

    var body: some View {
        List {
            Section { TextField("Name", text: $plan.name).font(.headline) }
            Section("Exercises · sets · working weight") {
                ForEach(plan.sortedItems) { item in ItemRow(item: item) }
                    .onDelete { idx in
                        let items = plan.sortedItems
                        for i in idx { ctx.delete(items[i]) }
                        renumber()
                    }
                    .onMove { from, to in
                        var items = plan.sortedItems
                        items.move(fromOffsets: from, toOffset: to)
                        for (i, it) in items.enumerated() { it.order = i }
                    }
                Button { picking = true } label: { Label("Add exercise", systemImage: "plus") }
            }
            Section {
                Button("Delete workout", role: .destructive) { ctx.delete(plan); dismiss() }
            }
        }
        .navigationTitle("Edit")
        .toolbar { EditButton() }
        .sheet(isPresented: $picking) {
            ExercisePicker { ex in
                plan.items.append(PlanItem(exerciseName: ex.name, sets: 3, order: (plan.items.map(\.order).max() ?? -1) + 1))
            }
        }
        .onDisappear { try? ctx.save() }
    }

    private func renumber() { for (i, it) in plan.sortedItems.enumerated() { it.order = i } }
}

private struct ItemRow: View {
    @Bindable var item: PlanItem
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.exerciseName).font(.subheadline.weight(.semibold))
            HStack {
                Stepper("\(item.sets) sets", value: $item.sets, in: 1...10).font(.subheadline)
                TextField("lbs", value: $item.weight, format: .number).keyboardType(.decimalPad).cell(70)
                Text("lbs").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
