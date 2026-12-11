import Foundation
import SwiftData
import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Progress summary. Facts are computed from logged data; a model (when available) only words them.
@MainActor enum Insights {
    static let minDays: Double = 28

    /// nil until there are 4+ weeks of workouts and at least two facts worth saying.
    static func facts(workouts: [Workout], gyms: [Gym], logs: [BodyLog], measures: [Measurement]) -> [String]? {
        let finished = workouts.filter { $0.end != nil }.sorted { $0.start < $1.start }
        guard let first = finished.first, let last = finished.last,
              last.start.timeIntervalSince(first.start) >= minDays * 86_400 else { return nil }
        var facts: [String] = []

        var changes: [(name: String, pct: Double)] = []
        for n in Set(finished.flatMap(\.entries).map(\.exerciseName)) {
            let pts = Store.e1RMSeries(n, workouts: finished, gyms: gyms)
            if pts.count >= 3, let c = Strength.change(pts.map(\.value)) { changes.append((n, c)) }
        }
        changes.sort { $0.pct > $1.pct }
        for c in changes.prefix(2) where c.pct > 0 {
            facts.append(c.pct >= 95 ? "\(c.name) estimated max has doubled" : "\(c.name) estimated max is up \(Int(c.pct.rounded()))%")
        }
        if changes.count > 3, let slow = changes.last {
            facts.append("Slowest lift: \(slow.name), \(slow.pct >= 0 ? "+" : "")\(Int(slow.pct.rounded()))%")
        }

        for name in Measurement.names {
            let ms = measures.filter { $0.name == name }.sorted { $0.date < $1.date }
            guard let a = ms.first, let b = ms.last, ms.count >= 2, abs(b.value - a.value) >= 0.2 else { continue }
            let part = name == "Shoulders" ? "Shoulders (delts)" : name
            facts.append("\(part) \(b.value > a.value ? "grew" : "shrank") \(fmtWeight((abs(b.value - a.value) * 10).rounded() / 10)) in (\(fmtWeight(a.value)) → \(fmtWeight(b.value)))")
        }

        let ws = logs.compactMap { l in l.weight.map { (date: l.date, w: $0) } }.sorted { $0.date < $1.date }
        if let a = ws.first, let b = ws.last, ws.count >= 2, abs(b.w - a.w) >= 0.5 {
            facts.append("Body weight \(b.w < a.w ? "down" : "up") \(fmtWeight((abs(b.w - a.w) * 10).rounded() / 10)) lbs")
        }
        return facts.count >= 2 ? facts : nil
    }

    static func plainText(_ facts: [String]) -> String { facts.prefix(4).joined(separator: ". ") + "." }

    /// Two or three friendly sentences from Apple's on-device model, or nil when it isn't available.
    static func phrase(_ facts: [String], goal: Goal) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let session = LanguageModelSession(instructions: """
                You write a 2–3 sentence progress summary for someone who lifts weights. Use only the facts given, \
                keep every number exactly as written, speak to them as "you", be plain and encouraging, no emojis, no advice.
                """)
            let prompt = "Goal: \(goal.title)\nFacts:\n" + facts.map { "- \($0)" }.joined(separator: "\n")
            do {
                return try await session.respond(to: prompt).content
            } catch {
                print("Insights: on-device model failed: \(error)")
            }
        }
        #endif
        return nil
    }
}

struct SummaryCard: View {
    @Query private var workouts: [Workout]
    @Query private var gyms: [Gym]
    @Query private var logs: [BodyLog]
    @Query private var measures: [Measurement]
    @AppStorage(Prefs.goal) private var goalRaw = Goal.hypertrophy.rawValue
    @State private var worded: String?

    var body: some View {
        if let facts = Insights.facts(workouts: workouts, gyms: gyms, logs: logs, measures: measures) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Your progress", systemImage: "sparkles").font(.subheadline.bold()).foregroundStyle(Color.accent)
                    Spacer()
                    Text(worded == nil ? "From your numbers" : "On-device summary").font(.caption).foregroundStyle(.secondary)
                }
                Text(worded ?? Insights.plainText(facts)).font(.body)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(facts, id: \.self) { f in
                            Text(f).font(.caption.monospacedDigit()).padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                Text("Written on this iPhone from your logged workouts, weigh-ins and measurements. Photos aren't analyzed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .card()
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(
                LinearGradient(colors: [.red, .orange, .purple], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5))
            .task(id: facts) { worded = await Insights.phrase(facts, goal: Goal(rawValue: goalRaw) ?? .hypertrophy) }
        }
    }
}
