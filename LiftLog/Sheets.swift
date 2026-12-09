import PhotosUI
import SwiftData
import SwiftUI
import UserNotifications

struct EquipmentGrid: View {
    @Bindable var gym: Gym
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(Equipment.all, id: \.self) { e in
                let on = gym.equipment.contains(e)
                Button {
                    if on { gym.equipment.removeAll { $0 == e } } else { gym.equipment.append(e) }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: Equipment.icon(e)).font(.title3)
                        Text(e).font(.caption.weight(.medium)).multilineTextAlignment(.center).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, minHeight: 70)
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(on ? Color.blue : .clear, lineWidth: 2))
                    .overlay(alignment: .topTrailing) {
                        if on { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(.blue).padding(5) }
                    }
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct GymSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Gym.name) private var gyms: [Gym]
    @Query private var workouts: [Workout]
    @AppStorage(Prefs.gym) private var gymName = ""
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Saved gyms") {
                    ForEach(gyms) { g in
                        Button { gymName = g.name } label: {
                            HStack {
                                Image(systemName: gyms.current(gymName) === g ? "largecircle.fill.circle" : "circle").foregroundStyle(.blue)
                                VStack(alignment: .leading) {
                                    Text(g.name + (g.isBase ? " · home base" : "")).foregroundStyle(.primary)
                                    Text("Last used \(g.lastUsed?.formatted(date: .abbreviated, time: .omitted) ?? "never") · \(g.equipment.count) equipment")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete { idx in for i in idx where !gyms[i].isBase { ctx.delete(gyms[i]) } }
                    Button { newName = ""; naming = true } label: { Label("Add gym", systemImage: "plus") }
                }
                if let g = gyms.current(gymName) {
                    Section {
                        EquipmentGrid(gym: g).listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    } header: {
                        HStack {
                            Text("What \(g.name) has")
                            Spacer()
                            Button(g.equipment.count == Equipment.all.count ? "Clear all" : "Select all") {
                                g.equipment = g.equipment.count == Equipment.all.count ? [] : Equipment.all
                            }
                            .textCase(nil)
                        }
                    }
                    if !g.isBase { calibration(g) }
                }
            }
            .navigationTitle("Gym")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { try? ctx.save(); dismiss() } } }
            .alert("New gym", isPresented: $naming) {
                TextField("Name", text: $newName)
                Button("Add") {
                    let n = newName.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty, gyms.named(n) == nil else { return }
                    ctx.insert(Gym(name: n, equipment: []))
                    gymName = n
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    @ViewBuilder private func calibration(_ g: Gym) -> some View {
        let machines = g.equipment.filter { !Equipment.free.contains($0) }
        let base = gyms.first(where: \.isBase)?.name ?? "home base"
        if !machines.isEmpty {
            Section {
                ForEach(machines, id: \.self) { m in
                    let f = g.calibration[m] ?? 1
                    HStack {
                        VStack(alignment: .leading) {
                            Text(m)
                            Text(f == 1 ? "Same as \(base)" : "100 lbs here ≈ \(Int(100 * f)) lbs there").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Stepper("\(Int((f * 100).rounded()))%", value: Binding(get: { f }, set: { g.calibration[m] = ($0 * 100).rounded() / 100 }),
                                in: 0.3...2, step: 0.05)
                            .fixedSize()
                    }
                    .swipeActions {
                        if let est = Store.estimateFactor(m, gym: g, workouts: workouts, gyms: gyms) {
                            Button("Use \(Int(est * 100))%") { g.calibration[m] = est }.tint(.blue)
                        }
                    }
                }
            } header: {
                Text("Machine weights vs \(base)")
            } footer: {
                Text("Machines differ between gyms. Swipe a row to use the estimate from sets you've done at both gyms. Free weights are the same everywhere.")
            }
        }
    }
}

struct GoalForm: View {
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.height) private var height = ""
    @AppStorage(Prefs.goalWeight) private var goalWeight = 0.0
    var body: some View {
        Section {
            ForEach(Goal.allCases) { g in
                Button { goalRaw = g.rawValue } label: {
                    HStack {
                        Image(systemName: goalRaw == g.rawValue ? "largecircle.fill.circle" : "circle").foregroundStyle(.blue)
                        VStack(alignment: .leading) {
                            Text(g.title).foregroundStyle(.primary)
                            let c = g.reps(compound: true), i = g.reps(compound: false)
                            Text("Compounds \(c.lowerBound)–\(c.upperBound) reps · isolation \(i.lowerBound)–\(i.upperBound) · RIR \(g.targetRIR)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } footer: { Text("Sets rep ranges, rest and which templates are suggested.") }
        if Goal(rawValue: goalRaw)?.tracksBody == true {
            Section {
                HStack { Text("Height"); Spacer(); TextField("5'11\"", text: $height).multilineTextAlignment(.trailing) }
                HStack {
                    Text("Goal weight"); Spacer()
                    TextField("lbs", value: $goalWeight, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                    Text("lbs").foregroundStyle(.secondary)
                }
            } header: { Text("Body") } footer: {
                Text("You'll get a weigh-in and photo prompt after workouts. Skip it at the gym and do it from Check-in at home.")
            }
        }
    }
}

struct GoalSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List { GoalForm() }
                .navigationTitle("Your goal")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Weigh-in and progress photo. Available any time from Home.
struct CheckInSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \BodyLog.date, order: .reverse) private var logs: [BodyLog]
    @State private var weight: Double?
    @State private var item: PhotosPickerItem?
    @State private var photo: Data?
    @State private var camera = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Weight") {
                    HStack {
                        TextField("lbs", value: $weight, format: .number).keyboardType(.decimalPad).font(.title2.bold())
                        Text("lbs").foregroundStyle(.secondary)
                    }
                    if let last = logs.first(where: { $0.weight != nil }), let w = last.weight {
                        Text("Last: \(fmtWeight(w)) lbs on \(last.date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    if let photo, let img = UIImage(data: photo) {
                        Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 240).frame(maxWidth: .infinity)
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { camera = true } label: { Label("Take photo", systemImage: "camera") }
                    }
                    PhotosPicker(selection: $item, matching: .images) { Label("Upload from library", systemImage: "photo") }
                } header: { Text("Progress photo") } footer: {
                    Text("Same spot, same light, same time of day makes the comparison fair.")
                }
            }
            .navigationTitle("Check-in")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        ctx.insert(BodyLog(weight: weight, photo: photo))
                        try? ctx.save()
                        dismiss()
                    }
                    .disabled(weight == nil && photo == nil)
                }
            }
            .onAppear { weight = logs.first(where: { $0.weight != nil })?.weight }
            .onChange(of: item) { _, new in
                Task { if let d = try? await new?.loadTransferable(type: Data.self) { photo = UIImage(data: d)?.jpegData(compressionQuality: 0.7) } }
            }
            .fullScreenCover(isPresented: $camera) {
                CameraPicker(isPresented: $camera) { photo = $0.jpegData(compressionQuality: 0.7) }.ignoresSafeArea()
            }
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    var onImage: (UIImage) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onImage(img) }
            parent.isPresented = false
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.isPresented = false }
    }
}

struct FeedbackSheet: View {
    let muscle: String
    let workout: Workout
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var answers: [Int?] = [nil, nil, nil, nil]
    @State private var result: String?

    var body: some View {
        let m = muscle.lowercased()
        let qs: [(String, String, [String])] = [
            ("Joint pain", "How did your joints feel during \(m) work?", ["None", "Low", "Moderate", "A lot"]),
            ("\(muscle) soreness", "How sore did your \(m) get after last time?", ["Never sore", "Healed early", "Healed on time", "Still sore"]),
            ("\(muscle) pump", "How much of a pump did you get today?", ["Low", "Moderate", "Amazing"]),
            ("\(muscle) volume", "How was the number of hard sets?", ["Not enough", "Just right", "Pushed limits", "Too much"]),
        ]
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Takes 5 seconds. Used to set next time's sets.").font(.subheadline).foregroundStyle(.secondary)
                    ForEach(qs.indices, id: \.self) { qi in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(qs[qi].0).font(.headline)
                            Text(qs[qi].1).font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(qs[qi].2.indices, id: \.self) { oi in
                                    Button { answers[qi] = oi } label: {
                                        Text(qs[qi].2[oi]).font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .foregroundStyle(answers[qi] == oi ? Color.white : Color.primary)
                                            .background(answers[qi] == oi ? Color.blue : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                                    }
                                }
                            }
                        }
                    }
                    if let result { Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                }
                .padding()
            }
            .navigationTitle("\(muscle) feedback")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Skip") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        result = Store.applyFeedback(muscle: muscle, joint: answers[0] ?? 0, sore: answers[1] ?? 2, pump: answers[2] ?? 1,
                                                     volume: answers[3] ?? 1, workout: workout, ctx)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { dismiss() }
                    }
                    .disabled(answers.contains { $0 == nil } || result != nil)
                }
            }
        }
        .presentationDetents([.large])
    }
}

struct FinishSheet: View {
    let workout: Workout
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(RestTimer.self) private var timer
    @State private var checkIn = false

    var body: some View {
        let rests = workout.allSets.compactMap(\.restTaken)
        let longest = workout.entries.flatMap { e in e.sets.compactMap { s in s.restTaken.map { ($0, e.exerciseName) } } }.max { $0.0 < $1.0 }
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        StatTile(value: "\(workout.doneSets)", label: "sets logged")
                        StatTile(value: "\(Int(Date.now.timeIntervalSince(workout.start) / 60))", label: "minutes")
                        StatTile(value: rests.isEmpty ? "—" : fmtTime(rests.reduce(0, +) / rests.count), label: "avg rest")
                    }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if let l = longest {
                    Section { HStack { Text("Longest rest"); Spacer(); Text("\(fmtTime(l.0)) on \(l.1)").foregroundStyle(.orange) } }
                }
                Section("Post-workout") {
                    Button { checkIn = true } label: {
                        Label("Weigh in & progress photo", systemImage: "scalemass")
                    }
                    Button { remindLater(); finish() } label: {
                        Label("Remind me in an hour (at home)", systemImage: "house")
                    }
                }
                Section {
                    Button { finish() } label: { Text("Save workout").bold().frame(maxWidth: .infinity) }
                }
            }
            .navigationTitle("Workout done")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Keep going") { dismiss() } } }
            .sheet(isPresented: $checkIn) { CheckInSheet() }
        }
    }

    private func finish() {
        timer.stop()
        Store.finish(workout, ctx)
        dismiss()
    }

    private func remindLater() {
        let c = UNMutableNotificationContent()
        c.title = "Post-workout check-in"
        c.body = "Log your weight and a progress photo."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "checkin", content: c,
                                                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false)))
    }
}

struct OnboardingView: View {
    @Environment(\.modelContext) private var ctx
    @Query private var gyms: [Gym]
    @AppStorage(Prefs.onboarded) private var onboarded = false
    @AppStorage(Prefs.gym) private var gymName = ""
    @State private var step = 0
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                if step == 0 {
                    GoalForm()
                } else if let g = gyms.first(where: \.isBase) {
                    Section("Gym name") { TextField("e.g. Iron Temple", text: $name) }
                    Section {
                        EquipmentGrid(gym: g).listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    } header: {
                        HStack {
                            Text("What it has")
                            Spacer()
                            Button(g.equipment.count == Equipment.all.count ? "Clear all" : "Select all") {
                                g.equipment = g.equipment.count == Equipment.all.count ? [] : Equipment.all
                            }
                            .textCase(nil)
                        }
                    } footer: { Text("Add more gyms later. Each one remembers its equipment.") }
                }
            }
            .navigationTitle(step == 0 ? "What's your goal?" : "Your gym")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(step == 0 ? "Next" : "Done") {
                        if step == 0 { step = 1; return }
                        if let g = gyms.first(where: \.isBase) {
                            let n = name.trimmingCharacters(in: .whitespaces)
                            if !n.isEmpty { g.name = n }
                            gymName = g.name
                        }
                        try? ctx.save()
                        onboarded = true
                    }
                }
            }
        }
    }
}
