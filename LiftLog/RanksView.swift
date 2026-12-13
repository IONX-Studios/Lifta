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

    var body: some View {
        let data = RankData.compute(workouts: workouts, gyms: gyms, logs: logs, sex: Sex(rawValue: sexRaw) ?? .male)
        VStack(alignment: .leading, spacing: 12) {
            if data.bodyweight == 0 {
                Text("Log your bodyweight in a check-in to get ranked. Ranks compare your lifts to your bodyweight.")
                    .foregroundStyle(.secondary).card()
            } else {
                overallCard(data.overall)
                Text(who(data)).font(.caption).foregroundStyle(.secondary)
                Eyebrow(text: "By muscle group")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(RankGroup.allCases) { g in groupCard(g, data.groups[g], data.next[g]) }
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
