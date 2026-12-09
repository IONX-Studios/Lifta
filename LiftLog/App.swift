import SwiftData
import SwiftUI
import UserNotifications

@main
struct LiftLogApp: App {
    let container: ModelContainer
    private let timer = RestTimer()

    init() {
        do {
            container = try ModelContainer(for: Gym.self, Exercise.self, Plan.self, PlanItem.self, Workout.self,
                                           WorkoutExercise.self, SetLog.self, BodyLog.self, MuscleFeedback.self, Measurement.self)
        } catch {
            fatalError("Could not open the LiftLog database: \(error)")
        }
        Seed.ifNeeded(container.mainContext)
        PhoneSync.shared.start(container: container, timer: timer)
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(timer)
                .preferredColorScheme(.dark)
        }
        .modelContainer(container)
    }
}

/// Show the rest-timer banner even while LiftLog is open.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

enum Tab: Hashable { case home, workout, plans, exercises, progress }

struct RootView: View {
    @AppStorage(Prefs.onboarded) private var onboarded = false
    @State private var tab = Tab.home
    @Environment(RestTimer.self) private var timer
    @Query(filter: #Predicate<Workout> { $0.end == nil }) private var active: [Workout]

    /// Changes whenever anything the watch shows changes.
    private var syncKey: String {
        guard let w = active.first else { return "none" }
        return w.allSets.map { "\($0.uid)\($0.weight)\($0.reps)\($0.rir)\($0.done)\($0.skipped)" }.sorted().joined()
            + "\(timer.start?.timeIntervalSince1970 ?? 0)\(timer.target)"
    }

    var body: some View {
        TabView(selection: $tab) {
            HomeView(tab: $tab).tabItem { Label("Home", systemImage: "house.fill") }.tag(Tab.home)
            WorkoutTab().tabItem { Label("Workout", systemImage: "dumbbell.fill") }.tag(Tab.workout)
            PlansView(tab: $tab).tabItem { Label("Plans", systemImage: "square.grid.2x2.fill") }.tag(Tab.plans)
            ExercisesView().tabItem { Label("Exercises", systemImage: "list.bullet") }.tag(Tab.exercises)
            ProgressTab().tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }.tag(Tab.progress)
        }
        .tint(.red)
        .fullScreenCover(isPresented: Binding(get: { !onboarded }, set: { _ in })) { OnboardingView() }
        .onChange(of: syncKey, initial: true) { PhoneSync.shared.push(active.first) }
    }
}
