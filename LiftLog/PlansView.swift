import SwiftData
import SwiftUI

struct PlanEditor: View {
    @Bindable var plan: Plan
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var swapping: PlanItem?
    @Query private var exercises: [Exercise]

    var body: some View {
        let known = Set(exercises.map(\.name))
        List {
            Section { TextField("Name", text: $plan.name).font(.headline) }
            Section {
                ForEach(plan.sortedItems) { item in
                    ItemRow(item: item)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { ctx.delete(item); renumber() } label: { Label("Delete", systemImage: "trash") }
                        }
                        .swipeActions(edge: .leading) {
                            Button { swapping = item } label: { Label("Edit", systemImage: "pencil") }.tint(.blue)
                            if let easy = Progressions.easier(than: item.exerciseName), known.contains(easy) {
                                Button { item.exerciseName = easy } label: { Label("Easier", systemImage: "arrow.down") }.tint(.green)
                            }
                        }
                }
                    .onMove { from, to in
                        var items = plan.sortedItems
                        items.move(fromOffsets: from, toOffset: to)
                        for (i, it) in items.enumerated() { it.order = i }
                    }
                Button { picking = true } label: { Label("Add exercise", systemImage: "plus") }
            } header: { Text("Exercises · sets · working weight") } footer: {
                Text("Swipe left to delete. Swipe right to change the exercise or use an easier version.")
            }
            Section {
                Button("Delete workout", role: .destructive) { ctx.delete(plan); dismiss() }
            }
        }
        .navigationTitle("Edit")
        .toolbar { EditButton() }
        .sheet(item: $swapping) { item in ExercisePicker { ex in item.exerciseName = ex.name } }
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
