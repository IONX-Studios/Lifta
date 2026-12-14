import SwiftData
import SwiftUI

/// Edit a saved workout with the same cards as templates: hold and drag to reorder, swap, easier, sets and weight.
struct PlanEditor: View {
    @Bindable var plan: Plan
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var swapping: PlanItem?
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Name", text: $plan.name).font(.title2.bold()).padding(12).background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
                Eyebrow(text: "Exercises · hold and drag to reorder").padding(.top, 6)
                ForEach(plan.sortedItems) { item in
                    PlanExerciseCard(name: item.exerciseName, sets: Binding(get: { item.sets }, set: { item.sets = $0 }),
                                     weight: Binding(get: { item.weight }, set: { item.weight = $0 }),
                                     dragID: "p\(item.order)", onSwap: { swapping = item },
                                     onRemove: { plan.items.removeAll { $0 === item }; ctx.delete(item); renumber(excluding: item) },
                                     onDrop: { from in move(from, to: item) },
                                     onEasier: { e in item.exerciseName = e })
                }
                Button { picking = true } label: {
                    Label("Add exercise", systemImage: "plus").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                }
                .buttonStyle(.plain)
                Button("Delete workout", role: .destructive) { confirmDelete = true }.frame(maxWidth: .infinity).padding(.top, 20)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .keyboardDone()
        .themedScreen()
        .navigationTitle("Edit workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save") { try? ctx.save(); dismiss() }.bold() } }
        .sheet(item: $swapping) { item in ExercisePicker { ex in item.exerciseName = ex.name } }
        .sheet(isPresented: $picking) {
            ExercisePicker { ex in
                plan.items.append(PlanItem(exerciseName: ex.name, sets: 3, order: (plan.items.map(\.order).max() ?? -1) + 1))
            }
        }
        .confirmationDialog("Delete \(plan.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete workout", role: .destructive) { ctx.delete(plan); try? ctx.save(); dismiss() }
        }
        .onDisappear { try? ctx.save() }
    }

    private func move(_ from: String, to target: PlanItem) {
        var items = plan.sortedItems
        items.move(where: { "p\($0.order)" == from }, to: { $0 === target })
        for (i, it) in items.enumerated() { it.order = i }
    }

    private func renumber(excluding gone: PlanItem) {
        for (i, it) in plan.sortedItems.filter({ $0 !== gone }).enumerated() { it.order = i }
    }
}
