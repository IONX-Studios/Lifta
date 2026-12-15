import SwiftData
import SwiftUI
import XCTest
@testable import LiftLog

/// Draws the main screens with sample data, so a change can be looked at without a Mac. CI sets SHOTS to a folder.
@MainActor final class ScreenshotTests: XCTestCase {
    func testDrawScreens() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { throw XCTSkip("SHOTS isn't set") }
        let folder = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let c = try ModelContainer(for: Gym.self, Exercise.self, Plan.self, PlanItem.self, Workout.self, WorkoutExercise.self, SetLog.self, Partner.self, PartnerSet.self,
                                   BodyLog.self, MuscleFeedback.self, Measurement.self, Soreness.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = c.mainContext
        Seed.ifNeeded(ctx)
        let lib = Store.library(ctx)
        var last: Workout?
        for (hours, name, lifts) in [(100.0, "Pull", ["Barbell Row", "Lat Pulldown"]), (20.0, "Push", ["Barbell Bench Press", "Overhead Press"])] {
            let w = Workout(name: name, gymName: "", planName: nil)
            w.start = Date.now.addingTimeInterval(-hours * 3600)
            w.end = w.start.addingTimeInterval(3600)
            ctx.insert(w)
            for l in lifts { Store.add(try XCTUnwrap(lib[l]), sets: 4, to: w, gym: nil, goal: .hypertrophy, ctx) }
            for (i, s) in w.allSets.enumerated() {
                s.weight = 135; s.reps = 8; s.rir = 1; s.done = true
                s.doneAt = w.start.addingTimeInterval(Double(i) * 180)
            }
            last = w
        }
        let push = try XCTUnwrap(last)
        ctx.insert(Soreness(muscle: "Chest", level: 2, workoutStart: push.start))
        try ctx.save()

        try await draw(HomeView(tab: .constant(.home)), "home", height: 2000, c, folder)
        try await draw(QuickLogSheet(), "log-fast", height: 874, c, folder)
        try await draw(OnboardingView(), "setup", height: 874, c, folder)
        try await draw(NavigationStack { WorkoutSummary(workout: push) }, "summary", height: 1400, c, folder)
        try await draw(NavigationStack { SettingsView() }, "settings", height: 2000, c, folder)
    }

    private func draw(_ view: some View, _ name: String, height: CGFloat, _ c: ModelContainer, _ folder: URL) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: height)
        window.rootViewController = UIHostingController(rootView: view.environment(AppState.timer).environment(ProStore.shared).modelContainer(c))
        window.isHidden = false
        try await Task.sleep(for: .seconds(2))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent("\(name).png"))
        window.isHidden = true
    }
}
