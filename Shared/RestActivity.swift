import ActivityKit
import Foundation

/// Live Activity shown on the lock screen and in the Dynamic Island during a workout.
struct RestAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var restStart: Date?
        var restEnd: Date?
        var exercise: String
        var detail: String
        var done: Int
        var total: Int
    }
    var workout: String
}
