import SwiftData
import SwiftUI

extension Color {
    static func muscle(_ m: String) -> Color {
        switch m {
        case "Chest": return .pink
        case "Shoulders": return .purple
        case "Triceps": return .cyan
        case "Back": return .teal
        case "Biceps": return .indigo
        case "Quads": return .yellow
        case "Hamstrings": return .orange
        case "Core": return .mint
        case "Forearms", "Grip": return .brown
        case "Glutes": return .red
        case "Traps": return .blue
        default: return .gray
        }
    }
}

struct MuscleTag: View {
    let muscle: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Color.muscle(muscle)).frame(width: 8, height: 8)
            Text(muscle.uppercased()).font(.caption2.weight(.bold)).tracking(0.5)
        }
        .foregroundStyle(Color.muscle(muscle))
    }
}

extension View {
    /// Number entry cell used in set rows.
    func cell(_ width: CGFloat) -> some View {
        self.multilineTextAlignment(.center)
            .font(.body.weight(.semibold).monospacedDigit())
            .frame(width: width, height: 32)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
    }

    func card() -> some View {
        self.padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct SectionHeader: View {
    let title: String
    var action: (String, () -> Void)? = nil
    var body: some View {
        HStack {
            Text(title.uppercased()).font(.footnote).foregroundStyle(.secondary)
            Spacer()
            if let action { Button(action.0, action: action.1).font(.subheadline.weight(.semibold)) }
        }
        .padding(.horizontal, 4)
    }
}

struct StatTile: View {
    let value: String
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }
}

/// Seconds-left ring. Turns orange once you're over.
struct RestRing: View {
    let elapsed: Int
    let target: Int
    var lineWidth: CGFloat = 4
    var body: some View {
        let over = elapsed > target
        ZStack {
            Circle().stroke(Color(.tertiarySystemFill), lineWidth: lineWidth)
            Circle().trim(from: 0, to: min(Double(elapsed) / Double(max(target, 1)), 1))
                .stroke(over ? Color.orange : Color.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// Compact rest timer shown above the tab bar during a workout.
struct RestBar: View {
    @Environment(RestTimer.self) private var timer
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tl in
            let left = timer.remaining(at: tl.date)
            HStack(spacing: 10) {
                RestRing(elapsed: timer.elapsed(at: tl.date), target: timer.target).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 0) {
                    Text(left < 0 ? "+" + fmtTime(-left) : fmtTime(left))
                        .font(.title2.bold().monospacedDigit()).foregroundStyle(left < 0 ? Color.orange : Color.primary)
                    Text(left < 0 ? "Over your rest — next set" : "Tap to expand · suggested \(fmtTime(timer.target))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button("−15") { timer.setTarget(timer.target - 15) }.buttonStyle(.bordered)
                Button("+15") { timer.setTarget(timer.target + 15) }.buttonStyle(.bordered)
                Button("Skip") { timer.stop() }.buttonStyle(.bordered)
            }
            .font(.footnote.weight(.semibold))
            .padding(10)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }
}

struct MuscleID: Identifiable { let id: String }

/// Closes the keyboard wherever it is.
@MainActor func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

extension View {
    /// Number pads have no return key; add a Done button above the keyboard.
    func keyboardDone() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
                .bold()
            }
        }
    }
}

/// Wraps its children onto as many rows as needed, like tags.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0; var y: CGFloat = 0 }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            var r = rows[rows.count - 1]
            r.width += (r.items.isEmpty ? 0 : spacing) + size.width
            r.height = max(r.height, size.height)
            r.items.append(i)
            rows[rows.count - 1] = r
        }
        return rows
    }
}

/// One exercise in a template or saved workout: the same card everywhere you edit a workout plan.
/// Hold and drag a card onto another to move it.
struct PlanExerciseCard: View {
    let name: String
    @Binding var sets: Int
    var weight: Binding<Double>? = nil
    var dragID: String
    var onSwap: () -> Void
    var onRemove: () -> Void
    var onDrop: (String) -> Void
    @Query private var exercises: [Exercise]
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.gym) private var gymName = ""
    var onEasier: ((String) -> Void)? = nil

    var body: some View {
        let lib = Dictionary(exercises.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let ex = lib[name]
        let easy = Store.easier(name, gym: gyms.current(gymName), lib)?.name
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
            MiniBody(muscle: ex?.muscle ?? "", pattern: ex?.pattern ?? "", size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.subheadline.weight(.semibold))
                Text("\(sets) sets · rest \(fmtTime(ex?.restSeconds ?? 90))\(Seed.holds.contains(name) ? " · log seconds" : "")")
                    .font(.caption).foregroundStyle(.secondary)
                if let easy, let onEasier {
                    Button { onEasier(easy) } label: { Text("↓ Easier: \(easy)").font(.caption2.weight(.semibold)).foregroundStyle(.green) }
                        .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
            if let weight {
                TextField("lbs", value: weight, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 52)
                    .font(.subheadline.monospacedDigit())
            }
            Stepper("Sets", value: $sets, in: 1...10).labelsHidden()
            Menu {
                Button(action: onSwap) { Label("Swap", systemImage: "arrow.left.arrow.right") }
                if let easy, let onEasier { Button { onEasier(easy) } label: { Label("Use easier: \(easy)", systemImage: "arrow.down") } }
                Button(role: .destructive, action: onRemove) { Label("Remove", systemImage: "trash") }
            } label: { Image(systemName: "ellipsis").frame(width: 28, height: 44) }
            .accessibilityLabel("Options for \(name)")
        }
        .padding(12)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
        .draggable(dragID) { Text(name).padding(8).background(Color.surface, in: Capsule()) }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, id != dragID else { return false }
            onDrop(id)
            return true
        }
    }
}

extension Array {
    /// Moves the element matching `from` to where `to` is (hold-and-drag reordering).
    mutating func move(where from: (Element) -> Bool, to: (Element) -> Bool) {
        guard let i = firstIndex(where: from), let j = firstIndex(where: to), i != j else { return }
        let x = remove(at: i)
        insert(x, at: j)
    }
}

/// Swipe a row left to reveal Delete (for rows outside a List, where swipeActions don't exist).
struct SwipeToDelete: ViewModifier {
    var onDelete: () -> Void
    @State private var offset: CGFloat = 0
    /// Where the row rests between drags (0 closed, -76 open).
    @State private var rest: CGFloat = 0
    func body(content: Content) -> some View {
        ZStack(alignment: .trailing) {
            if offset < 0 {
                Button(role: .destructive) { withAnimation(.snappy) { offset = 0 }; rest = 0; onDelete() } label: {
                    Label("Delete", systemImage: "trash").labelStyle(.iconOnly).font(.title3).foregroundStyle(.white)
                        .frame(width: 76).frame(maxHeight: .infinity).background(Color.red)
                }
            }
            content
                .background(Color.surface)
                .offset(x: offset)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 20)
                        .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) { offset = min(0, max(-110, rest + v.translation.width)) } }
                        .onEnded { _ in
                            let target: CGFloat = offset < -50 ? -76 : 0
                            withAnimation(.snappy) { offset = target }
                            rest = target
                        }
                )
        }
        .clipped()
        .accessibilityAction(named: "Delete", onDelete)
    }
}

extension View {
    func swipeToDelete(_ onDelete: @escaping () -> Void) -> some View { modifier(SwipeToDelete(onDelete: onDelete)) }
}
