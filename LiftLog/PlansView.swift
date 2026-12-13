import SwiftData
import SwiftUI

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
