import SwiftData
import SwiftUI

/// First run: style → goal → body → starting photos → gym → summary. Everything but the goal is skippable.
struct OnboardingView: View {
    enum Step: Int, CaseIterable { case style, goal, body, photos, gym, done }

    @Environment(\.modelContext) private var ctx
    @Query private var gyms: [Gym]
    @Query(sort: \BodyLog.date) private var logs: [BodyLog]
    @AppStorage(Prefs.onboarded) private var onboarded = false
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @AppStorage(Prefs.height) private var height = ""
    @AppStorage(Prefs.goalWeight) private var goalWeight = 0.0
    @AppStorage(Prefs.bodyFat) private var bodyFat = 0.0
    @AppStorage(Prefs.gym) private var gymName = ""
    @AppStorage(Prefs.sex) private var sexRaw = Sex.male.rawValue
    @AppStorage(Prefs.birthYear) private var birthYear = 0
    @AppStorage(Prefs.experience) private var experience = ""
    @AppStorage(Prefs.startMonth) private var startMonth = 0
    @AppStorage(Prefs.startYear) private var startYear = 0
    @State private var age: Int?
    @State private var step = Step.style
    @State private var weight: Double?
    @State private var goalW: Double?
    @State private var fat: Double?
    @State private var measures: [String: Double] = [:]
    @State private var gymTitle = ""
    @State private var cameraTag: MuscleID?

    private var goal: Goal { Goal(rawValue: goalRaw) ?? .hypertrophy }
    private var base: Gym? { gyms.first(where: \.isBase) ?? gyms.first }
    private var startPhotos: [BodyLog] { logs.filter { $0.hasPhoto } }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(Step.allCases, id: \.self) { s in
                        Capsule().fill(s.rawValue <= step.rawValue ? Color.accent : Color(.tertiarySystemFill)).frame(height: 4)
                    }
                }
                .padding(.bottom, 20)
                Text(title).font(.largeTitle.bold()).fixedSize(horizontal: false, vertical: true)
                Text(subtitle).foregroundStyle(.secondary).padding(.top, 4)
                ScrollView { content.padding(.vertical, 16) }
                    .scrollDismissesKeyboard(.interactively)
                Button(action: next) { Text(cta).font(.headline).frame(maxWidth: .infinity, minHeight: 34) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                HStack {
                    if step != .style { Button("Back") { step = Step(rawValue: step.rawValue - 1) ?? .style } }
                    Spacer()
                    if step != .done { Button("Skip setup") { finish() }.foregroundStyle(.secondary) }
                }
                .padding(.top, 10)
            }
            .padding(20)
            .toolbar(.hidden, for: .navigationBar)
            .keyboardDone()
        }
        .tint(Color.accent)
        .fullScreenCover(item: $cameraTag) { t in
            CameraView(tag: t.id) { data, tag in ctx.insert(BodyLog(weight: nil, photo: data, tag: tag)) }
        }
        .onAppear {
            gymTitle = base?.name ?? ""
            goalW = goalWeight > 0 ? goalWeight : nil
        }
    }

    private var title: String {
        switch step {
        case .style: return "How do you want to use Lifta?"
        case .goal: return "What are you training for?"
        case .body: return "Your starting point"
        case .photos: return "Starting photos"
        case .gym: return "Where do you train?"
        case .done: return "You're set"
        }
    }

    private var subtitle: String {
        switch step {
        case .style: return "Both get everything. This only changes how much Lifta explains."
        case .goal: return "This sets your rep ranges, rest times and suggested plans. Change it any time."
        case .body: return "Used for your weight trend and progress summary. It stays on this iPhone."
        case .photos: return "Optional, but they make the best before and after. Only you can see them."
        case .gym: return "Tap what your gym has. Exercises are filtered to match. Add more gyms later."
        case .done: return "Here's what Lifta will track for you."
        }
    }

    private var cta: String {
        switch step {
        case .photos: return startPhotos.isEmpty ? "Skip for now" : "Continue"
        case .done: return "Start training"
        default: return "Continue"
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .style:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    shortcut("Mid-workout? Log now", "bolt.fill") { Router.shared.quickLog = true }
                    shortcut("Import my history", "square.and.arrow.down") { Router.shared.importing = ImportRequest() }
                }
                .fixedSize(horizontal: false, vertical: true)
                styleCard("pro", "I know my lifts", "Fast logging, your own plans and exercises. No hand-holding.", "bolt.fill")
                styleCard("new", "I'm new to this", "Lifta picks a plan, shows how to do every move, and tells you what weight to try next.", "graduationcap.fill")
                Text("When did you start lifting?").font(.headline).padding(.top, 10)
                Text("A rough guess is fine. Lifta adds it to your time in the app so you see your real training age.").font(.subheadline).foregroundStyle(.secondary)
                VStack(spacing: 0) { StartedLiftingPicker(month: $startMonth, year: $startYear) }
                    .pickerStyle(.menu).padding(12).background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
                Text("Look").font(.headline).padding(.top, 10)
                ThemePicker()
            }
        case .goal:
            VStack(spacing: 10) {
                ForEach(Goal.allCases) { g in
                    Button { goalRaw = g.rawValue } label: {
                        HStack(spacing: 14) {
                            Image(systemName: g.icon).font(.title2).foregroundStyle(Color.accent)
                                .frame(width: 48, height: 48).background(Color.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.title).font(.headline).foregroundStyle(.primary)
                                Text(g.blurb).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .background(Color.surface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(goalRaw == g.rawValue ? Color.accent : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(goalRaw == g.rawValue ? .isSelected : [])
                }
            }
        case .body:
            VStack(alignment: .leading, spacing: 10) {
                field("Age") { TextField("—", value: $age, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                field("Sex") {
                    Picker("Sex", selection: $sexRaw) { Text("Male").tag(Sex.male.rawValue); Text("Female").tag(Sex.female.rawValue) }
                        .pickerStyle(.segmented).frame(width: 170)
                }
                field("Height") { TextField("5'11\"", text: $height).multilineTextAlignment(.trailing) }
                field("Weight", unit: "lbs") { TextField("—", value: $weight, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                field("Goal weight", unit: "lbs") { TextField("—", value: $goalW, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                field("Body fat (optional)", unit: "%") { TextField("—", value: $fat, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                Text("MEASUREMENTS · OPTIONAL · INCHES").font(.footnote).foregroundStyle(.secondary).padding(.top, 10)
                ForEach(Measurement.names, id: \.self) { n in
                    field(n, unit: "in") {
                        TextField("—", value: Binding(get: { measures[n] }, set: { measures[n] = $0 }), format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                }
                Text("Measuring shoulders, arms and waist is what lets your summary say things like \"your delts grew\".")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .photos:
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    ForEach(["Front", "Side", "Back"], id: \.self) { t in
                        Button { cameraTag = MuscleID(id: t) } label: {
                            ZStack(alignment: .bottomLeading) {
                                if let d = startPhotos.last(where: { $0.allTags.contains(t) })?.photo, let img = UIImage(data: d) {
                                    Image(uiImage: img).resizable().scaledToFill()
                                    Label(t, systemImage: "checkmark.circle.fill").font(.caption.bold()).padding(6).shadow(radius: 2)
                                } else {
                                    VStack(spacing: 6) {
                                        Image(systemName: "camera").font(.title2)
                                        Text(t).font(.subheadline.weight(.semibold))
                                    }
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity).aspectRatio(3 / 4, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(style: StrokeStyle(lineWidth: 2, dash: [6])).foregroundStyle(.tertiary))
                        }
                        .buttonStyle(.plain)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Label("Next time, the camera shows a faint ghost of this photo so you can match the pose.", systemImage: "person.crop.rectangle")
                    Label("Use the 3 or 10 second timer and prop your phone up.", systemImage: "timer")
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
        case .gym:
            VStack(alignment: .leading, spacing: 12) {
                field("Gym name") { TextField("e.g. Iron Temple", text: $gymTitle).multilineTextAlignment(.trailing) }
                if let g = base {
                    HStack {
                        Text("EQUIPMENT · \(g.equipment.count) OF \(Equipment.all.count)").font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button(g.equipment.count == Equipment.all.count ? "Clear all" : "Select all") {
                            g.equipment = g.equipment.count == Equipment.all.count ? [] : Equipment.all
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    EquipmentGrid(gym: g)
                }
            }
        case .done:
            VStack(spacing: 0) {
                summaryRow("target", "Goal", goal.title)
                if let w = weight { summaryRow("scalemass", "Weight", goalW.map { "\(fmtWeight(w)) → \(fmtWeight($0)) lbs" } ?? "\(fmtWeight(w)) lbs") }
                if !measures.isEmpty { summaryRow("ruler", "Measurements", "\(measures.count) tracked") }
                if !startPhotos.isEmpty { summaryRow("camera", "Photos", "\(startPhotos.count) starting photo\(startPhotos.count == 1 ? "" : "s")") }
                if let g = base { summaryRow("mappin.and.ellipse", "Gym", "\(gymTitle.isEmpty ? g.name : gymTitle) · \(g.equipment.count) equipment") }
            }
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
            Text("Weigh-ins and photos are always one tap away under Check-in on Home.").font(.footnote).foregroundStyle(.secondary).padding(.top, 10)
        }
    }

    private func field<C: View>(_ label: String, unit: String? = nil, @ViewBuilder _ input: () -> C) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            input().font(.title3.bold().monospacedDigit())
            if let unit { Text(unit).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func summaryRow(_ icon: String, _ label: String, _ value: String) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(Color.accent).frame(width: 28)
            Text(label)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .padding(14)
    }

    private func next() {
        if step == .done { finish() } else { step = Step(rawValue: step.rawValue + 1) ?? .done }
    }

    private func finish() {
        if let w = weight { ctx.insert(BodyLog(weight: w, photo: nil)) }
        if let g = goalW { goalWeight = g }
        if let f = fat { bodyFat = f }
        if let age, (10...100).contains(age) { birthYear = Calendar.current.component(.year, from: .now) - age }
        for (n, v) in measures { ctx.insert(Measurement(name: n, value: v)) }
        if let g = base {
            let n = gymTitle.trimmingCharacters(in: .whitespaces)
            if !n.isEmpty { g.name = n }
            gymName = g.name
        }
        try? ctx.save()
        onboarded = true
    }

    /// Leaves setup right away (everything can be set later) and opens what you came for.
    private func shortcut(_ title: String, _ icon: String, _ open: @escaping () -> Void) -> some View {
        Button {
            finish()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: open) // let setup close first
        } label: {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent).multilineTextAlignment(.leading)
                .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, minHeight: 56, alignment: .leading)
                .background(Color.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func styleCard(_ id: String, _ title: String, _ blurb: String, _ icon: String) -> some View {
        Button { experience = id } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2).foregroundStyle(Color.accent)
                    .frame(width: 48, height: 48).background(Color.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(blurb).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(experience == id ? Color.accent : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(experience == id ? .isSelected : [])
    }
}
