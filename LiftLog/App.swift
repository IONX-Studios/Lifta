import SwiftData
import SwiftUI
import UserNotifications

@main
struct LiftLogApp: App {
    let container = AppState.container
    private let timer = AppState.timer

    init() {
        Seed.ifNeeded(container.mainContext)
        PhoneSync.shared.start(container: container, timer: timer)
        Places.shared.start()
        RestIntent.handler = { change in
            let t = AppState.timer
            if change == 0 { t.stop() } else if t.isRunning { t.setTarget(t.target + change) }
            LiveRest.sync(AppState.active, timer: t)
        }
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
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.content.userInfo["checkin"] != nil { DispatchQueue.main.async { Router.shared.checkIn = true } }
        completionHandler()
    }
}

enum Tab: Hashable { case home, workout, plans, exercises, progress }

struct RootView: View {
    @AppStorage(Prefs.onboarded) private var onboarded = false
    @State private var tab = Tab.home
    @Environment(RestTimer.self) private var timer
    @Query(filter: #Predicate<Workout> { $0.end == nil }) private var active: [Workout]
    @Query(filter: #Predicate<Workout> { $0.end != nil }, sort: \Workout.start, order: .reverse) private var finished: [Workout]
    @State private var router = Router.shared
    @Environment(\.modelContext) private var ctx
    @Environment(\.scenePhase) private var phase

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
        .onChange(of: syncKey, initial: true) {
            PhoneSync.shared.push(active.first)
            LiveRest.sync(active.first, timer: timer)
        }
        .sheet(isPresented: $router.checkIn) { CheckInSheet(workout: finished.first) }
        .onChange(of: phase, initial: true) { _, p in
            if p == .active { Task { await AlbumSync.sync(ctx) } } // pick up new photos in the linked album
        }
    }
}
