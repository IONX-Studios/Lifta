import Foundation

// Shared by the iPhone and Watch apps. The phone owns the data and sends a snapshot of today's workout;
// the watch sends commands back. Keep this file free of UI and storage code.

struct WatchSet: Codable, Equatable, Identifiable {
    var id: String
    var weight: Double
    var reps: Int
    var rir: Int
    var done: Bool
}

struct WatchExercise: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var muscle: String
    var increment: Double
    var restSeconds: Int
    var sets: [WatchSet]
}

struct WatchSnapshot: Codable, Equatable {
    var workoutName: String
    var gymName: String
    var exercises: [WatchExercise]
    var restStart: Date?
    var restTarget: Int

    /// Exercise and set index of the next set to do.
    var current: (exercise: Int, set: Int)? {
        for (e, ex) in exercises.enumerated() {
            if let s = ex.sets.firstIndex(where: { !$0.done }) { return (e, s) }
        }
        return nil
    }

    var doneCount: Int { exercises.flatMap(\.sets).filter(\.done).count }
    var totalCount: Int { exercises.flatMap(\.sets).count }

    /// Optimistic local update on the watch before the phone confirms.
    func applying(_ cmd: WatchCommand) -> WatchSnapshot {
        var s = self
        switch cmd {
        case let .logSet(id, weight, reps, rir, at):
            for e in s.exercises.indices {
                if let i = s.exercises[e].sets.firstIndex(where: { $0.id == id }) {
                    s.exercises[e].sets[i] = WatchSet(id: id, weight: weight, reps: reps, rir: rir, done: true)
                    s.restStart = at
                    s.restTarget = s.exercises[e].restSeconds
                }
            }
        case let .restTarget(t): s.restTarget = max(15, t)
        case .endRest: s.restStart = nil
        case .startNext, .vitals: break
        }
        return s
    }
}

enum WatchCommand: Codable, Equatable {
    case logSet(id: String, weight: Double, reps: Int, rir: Int, at: Date)
    case restTarget(Int)
    case endRest
    case startNext
    /// Heart rate and calories so far, from the watch's workout session.
    case vitals(bpm: Double, energy: Double)
}

/// WatchConnectivity carries [String: Any]; we wrap JSON so both sides share one schema.
enum SyncCoding {
    static let snapshotKey = "snapshot"
    static let commandKey = "command"

    static func encode<T: Encodable>(_ value: T?, key: String) -> [String: Any] {
        guard let value, let data = try? JSONEncoder().encode(value) else { return [key: Data()] }
        return [key: data]
    }

    static func decode<T: Decodable>(_ type: T.Type, from dict: [String: Any], key: String) -> T? {
        guard let data = dict[key] as? Data, !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
