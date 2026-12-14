import SwiftData
import SwiftUI

/// Reads logged workouts into rank inputs.
@MainActor enum RankData {
    struct Result {
        var groups: [RankGroup: Rank] = [:]
        var overall: Rank?
        var next: [RankGroup: String] = [:]
        /// Exercises with a big jump waiting to be repeated.
        var pending: [String] = []
        var bodyweight: Double = 0
        var age: Int?
        /// What counted for each group, and the core hold.
        var details: [RankGroup: [Ranking.Detail]] = [:]
        var core: (exercise: String, value: Double)?
    }

    static func compute(workouts: [Workout], gyms: [Gym], logs: [BodyLog], sex: Sex, now: Date = .now) -> Result {
        let by = UserDefaults.standard.integer(forKey: Prefs.birthYear)
        let age = by > 0 ? Calendar.current.component(.year, from: now) - by : nil
        var r = Result()
        guard let bw = logs.filter({ $0.weight != nil }).max(by: { $0.date < $1.date })?.weight, bw > 0 else { return r }
        r.bodyweight = bw
        r.age = age
        let since = now.addingTimeInterval(-90 * 86_400)
        let recent = workouts.filter { $0.end != nil && $0.start >= since }.sorted { $0.start < $1.start }

        var best: [String: Double] = [:]
        var holds: [String: Double] = [:]
        let weighted = Set(Ranking.groups.values.flatMap { $0.flatMap { $0.members.keys } })
        for name in weighted {
            var sessions: [(date: Date, value: Double)] = []
            for w in recent {
                for e in w.entries where e.exerciseName == name {
                    let f = gyms.named(w.gymName)?.factor(e.equipment)
                    let top = e.sets.filter(\.isHard).map { s in
                        Ranking.e1RM(weight: Ranking.load(exercise: name, weight: Calibration.toBase(s.weight, factor: f), bodyweight: bw), reps: s.reps)
                    }.max()
                    if let top, top > 0 { sessions.append((w.start, top)) }
                }
            }
            guard !sessions.isEmpty else { continue }
            let c = Ranking.confirmedBest(sessions)
            if c.best > 0 { best[name] = c.best }
            if c.pending != nil { r.pending.append(name) }
        }
        for name in Ranking.coreEquivalent.keys {
            let top = recent.flatMap(\.entries).filter { $0.exerciseName == name }.flatMap(\.sets).filter(\.isHard).map { Double($0.reps) }.max()
            if let top, top > 0 { holds[name] = top }
        }

        r.groups = Ranking.ranks(best: best, holds: holds, bodyweight: bw, sex: sex, age: age)
        for (g, standards) in Ranking.groups {
            r.details[g] = standards.compactMap { Ranking.detail($0, best: best, bodyweight: bw, sex: sex, age: age) }
        }
        if let c = Ranking.coreEquivalent.compactMap({ name, k in holds[name].map { (name, $0 * k) } }).max(by: { $0.1 < $1.1 }) { r.core = (c.0, c.1) }
        r.overall = Ranking.overall(r.groups)
        for (g, rank) in r.groups {
            guard let target = Rank.nextScore(after: rank) else { r.next[g] = "Top rank"; continue }
            let nextTitle = Rank(score: target + 0.0001).title
            if g == .core {
                let secs = Ranking.value(atPercentile: target, median: Ranking.coreMedian(sex: sex, age: age))
                r.next[g] = "Hollow hold \(Int(secs.rounded()))s for \(nextTitle)"
                continue
            }
            // The weakest standard in the group is the one to push.
            let standards = Ranking.groups[g] ?? []
            let weakest = standards.min { (Ranking.score($0, best: best, bodyweight: bw, sex: sex, age: age) ?? 0) < (Ranking.score($1, best: best, bodyweight: bw, sex: sex, age: age) ?? 0) }
            if let s = weakest {
                let lbs = Calibration.roundTo5(Ranking.value(atPercentile: target, median: Ranking.median(s, bodyweight: bw, sex: sex, age: age)))
                r.next[g] = "\(s.name) \(fmtWeight(lbs)) for \(nextTitle)"
            }
        }
        r.pending.sort()
        return r
    }
}

struct RankBadge: View {
    let rank: Rank
    var size: CGFloat = 84
    var body: some View {
        let c = Color(hex: rank.tier.hex)
        ZStack {
            Hexagon().fill(c.opacity(0.18))
            Hexagon().stroke(c, lineWidth: size * 0.06)
            Hexagon().inset(by: size * 0.2).stroke(c.opacity(0.5), lineWidth: 1.5)
            Text(rank.division == 0 ? "T" : ["", "I", "II", "III"][rank.division])
                .font(.system(size: size * 0.28, weight: .bold, design: .rounded)).foregroundStyle(c)
        }
        .frame(width: size, height: size * 1.1)
        .accessibilityElement().accessibilityLabel("\(rank.title) badge")
    }
}

struct Hexagon: InsettableShape {
    var insetAmount: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        var p = Path()
        let pts = [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY + r.height * 0.25), CGPoint(x: r.maxX, y: r.minY + r.height * 0.75),
                   CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.minY + r.height * 0.75), CGPoint(x: r.minX, y: r.minY + r.height * 0.25)]
        p.addLines(pts)
        p.closeSubpath()
        return p
    }
    func inset(by amount: CGFloat) -> Hexagon { var h = self; h.insetAmount += amount; return h }
}

struct RanksView: View {
    @Query(sort: \Workout.start) private var workouts: [Workout]
    @Query private var gyms: [Gym]
    @Query(sort: \BodyLog.date, order: .reverse) private var logs: [BodyLog]
    @AppStorage(Prefs.sex) private var sexRaw = Sex.male.rawValue
    @State private var opened: RankGroup?
    @State private var overallOpen = false

    var body: some View {
        let data = RankData.compute(workouts: workouts, gyms: gyms, logs: logs, sex: Sex(rawValue: sexRaw) ?? .male)
        VStack(alignment: .leading, spacing: 12) {
            if data.bodyweight == 0 {
                Text("Log your bodyweight in a check-in to get ranked. Ranks compare your lifts to your bodyweight.")
                    .foregroundStyle(.secondary).card()
            } else {
                Button { overallOpen = true } label: { overallCard(data.overall) }.buttonStyle(.plain)
                Text(who(data)).font(.caption).foregroundStyle(.secondary)
                Eyebrow(text: "By muscle group · tap for why")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(RankGroup.allCases) { g in
                        Button { opened = g } label: { groupCard(g, data.groups[g], data.next[g]) }.buttonStyle(.plain)
                    }
                }
                if !data.pending.isEmpty {
                    Text("Pending: \(data.pending.joined(separator: ", ")). A jump over 10% counts once you hit it again within 2 weeks.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Eyebrow(text: "The ladder").padding(.top, 4)
            HStack(spacing: 4) {
                ForEach(RankTier.allCases, id: \.self) { t in
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 5).fill(Color(hex: t.hex)).frame(width: 22, height: 22).rotationEffect(.degrees(45))
                            .opacity(t == data.overall?.tier ? 1 : 0.55)
                        Text(t.name).font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 4)
            Text("Ranks are your estimated place in the world among people your age, sex and bodyweight, from your best estimated max in the last 90 days. Similar lifts count too. Gold is the top 40%, Diamond the top 12%, Titan the top 1%. Set your age and sex in Me › Profile.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: $opened) { g in RankBreakdownSheet(group: g, data: data) }
        .sheet(isPresented: $overallOpen) { OverallRankSheet(data: data) }
    }

    @ViewBuilder private func overallCard(_ r: Rank?) -> some View {
        HStack(spacing: 14) {
            if let r { RankBadge(rank: r) }
            VStack(alignment: .leading, spacing: 5) {
                Text("OVERALL").font(.caption.bold()).tracking(1).foregroundStyle(.secondary)
                if let r {
                    Text(r.title).font(.system(.title2, design: .rounded).bold()).foregroundStyle(Color(hex: r.tier.hex))
                    ProgressView(value: r.progress).tint(Color(hex: r.tier.hex))
                    Text("\(r.topText) in the world").font(.subheadline.weight(.semibold))
                    Text(r.tier == .titan ? "Top of the ladder" : "\(Int(r.progress * 100))% to the next division").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Unranked").font(.title2.bold())
                    Text("Get ranked in 3 muscle groups to unlock your overall rank.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 20))
    }

    private func groupCard(_ g: RankGroup, _ r: Rank?, _ next: String?) -> some View {
        let c = r.map { Color(hex: $0.tier.hex) } ?? .secondary
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(g.rawValue).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 11, height: 11).rotationEffect(.degrees(45))
            }
            Text(r?.title ?? "Unranked").font(.system(.headline, design: .rounded)).foregroundStyle(c)
            if let r { Text(r.topText).font(.caption.weight(.semibold)) }
            ProgressView(value: r?.progress ?? 0).tint(c)
            Text(next ?? hint(g)).font(.caption2).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
        }
        .padding(12)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func who(_ d: RankData.Result) -> String {
        let sex = Sex(rawValue: sexRaw) == .female ? "women" : "men"
        let age = d.age.map { "\($0)-year-old " } ?? ""
        return "Compared with \(age)\(sex) around \(fmtWeight(Calibration.roundTo5(d.bodyweight))) lbs"
            + (d.age == nil ? ". Add your age in Me › Profile for a closer match." : ".")
    }

    private func hint(_ g: RankGroup) -> String {
        switch g {
        case .chest: return "Log bench, dips or push-ups"
        case .back: return "Log rows, pulldowns or pull-ups"
        case .shoulders: return "Log an overhead press"
        case .arms: return "Log curls or close-grip bench"
        case .legs: return "Log squats or deadlifts"
        case .core: return "Log planks, hollow holds or leg raises"
        }
    }
}


/// Why a muscle group has its rank: the lift that counted, your estimated max vs the world median for you, and what's next.
struct RankBreakdownSheet: View {
    let group: RankGroup
    let data: RankData.Result
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let r = data.groups[group]
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        if let r { RankBadge(rank: r, size: 64) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r?.title ?? "Unranked").font(.title2.bold()).foregroundStyle(r.map { Color(hex: $0.tier.hex) } ?? .primary)
                            if let r { Text("\(r.topText) in the world").font(.subheadline.weight(.semibold)) }
                            BodyFigure(side: group == .back ? .back : .front, heat: MuscleMap.heat(Dictionary(uniqueKeysWithValues: muscles.map { ($0, 1.0) })))
                                .frame(height: 70)
                        }
                    }
                }
                let ds = data.details[group] ?? []
                if group == .core {
                    Section("What counted") {
                        if let c = data.core {
                            row("Best hold", "\(c.exercise)", "\(Int(c.value.rounded())) s hollow-hold equivalent")
                        } else { Text("Log a plank, hollow hold, L-sit or leg raises.").foregroundStyle(.secondary) }
                    }
                } else if ds.isEmpty {
                    Section { Text("Nothing logged for \(group.rawValue.lowercased()) in the last 90 days.").foregroundStyle(.secondary) }
                } else {
                    ForEach(ds, id: \.standard) { d in
                        let pct = Int((d.percentile * 100).rounded())
                        let vsMedian = vs(d)
                        Section(d.standard) {
                            row("Lift that counted", d.exercise, d.exercise == d.standard ? "" : "Converted to \(d.standard.lowercased())")
                            row("Your estimated max", "\(fmtWeight(Calibration.roundTo5(d.lift))) lbs", d.lift != d.equivalent ? "= \(fmtWeight(Calibration.roundTo5(d.equivalent))) lbs \(d.standard.lowercased())" : "")
                            row("World median for you", "\(fmtWeight(Calibration.roundTo5(d.median))) lbs", "Same sex, age and bodyweight")
                            row("You beat", "\(pct)% of people", vsMedian)
                        }
                    }
                    if ds.count > 1 { Section { Text("\(group.rawValue) averages these \(ds.count) lifts.").font(.caption).foregroundStyle(.secondary) } }
                }
                if let n = data.next[group] { Section("Next rank") { Text(n) } }
                Section {
                    Text("Ranks use your best estimated one-rep max from the last 90 days (reps above 12 don't count). Real barbell lifts win over machines and variations once you've logged them.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(group.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var muscles: [String] {
        switch group {
        case .chest: return ["Chest"]
        case .back: return ["Back", "Traps"]
        case .shoulders: return ["Shoulders"]
        case .arms: return ["Biceps", "Triceps", "Forearms"]
        case .legs: return ["Quads", "Hamstrings", "Glutes", "Calves"]
        case .core: return ["Core"]
        }
    }

    private func vs(_ d: Ranking.Detail) -> String {
        guard d.median > 0 else { return "" }
        let r = d.equivalent / d.median
        return r >= 1 ? "\(Int(((r - 1) * 100).rounded()))% above the median" : "\(Int(((1 - r) * 100).rounded()))% below the median"
    }

    private func row(_ k: String, _ v: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(k).foregroundStyle(.secondary); Spacer(); Text(v).bold().multilineTextAlignment(.trailing) }
            if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Overall rank: your strongest and weakest groups, and where the next division comes from.
struct OverallRankSheet: View {
    let data: RankData.Result
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let sorted = data.groups.sorted { $0.value.score > $1.value.score }
        let order = sorted.map(\.key)
        NavigationStack {
            List {
                if let r = data.overall {
                    Section {
                        HStack(spacing: 14) {
                            RankBadge(rank: r, size: 64)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(r.title).font(.title2.bold()).foregroundStyle(Color(hex: r.tier.hex))
                                Text("Average of \(data.groups.count) groups · \(r.topText) in the world").font(.subheadline)
                            }
                        }
                    }
                } else {
                    Section { Text("Get ranked in 3 muscle groups to unlock your overall rank.").foregroundStyle(.secondary) }
                }
                if !sorted.isEmpty {
                    Section("Strengths") {
                        ForEach(order.prefix(2), id: \.self) { g in if let r = data.groups[g] { line(g, r) } }
                    }
                    if sorted.count > 2 {
                        Section {
                            ForEach(order.suffix(2).reversed(), id: \.self) { g in if let r = data.groups[g] { line(g, r) } }
                        } header: { Text("Weaknesses") } footer: {
                            if let w = sorted.last, let n = data.next[w.key] { Text("Fastest way up: bring up \(w.key.rawValue.lowercased()). \(n).") }
                        }
                    }
                    let missing = RankGroup.allCases.filter { data.groups[$0] == nil }
                    if !missing.isEmpty {
                        Section("Not ranked yet") {
                            Text(missing.map(\.rawValue).joined(separator: ", ") + ". Log them to round out your overall rank.").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Overall rank")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func line(_ g: RankGroup, _ r: Rank) -> some View {
        HStack {
            Text(g.rawValue)
            Spacer()
            Text(r.title).bold().foregroundStyle(Color(hex: r.tier.hex))
            Text(r.topText).font(.caption).foregroundStyle(.secondary)
        }
    }
}
