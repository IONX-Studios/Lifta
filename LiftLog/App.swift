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
        if UserDefaults.standard.double(forKey: Prefs.firstOpened) == 0 {
            UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: Prefs.firstOpened)
        }
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(timer)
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

/// A workout link someone sent you.
struct SharedPlan: Identifiable { let id = UUID(); let payload: PlanShare.Payload }

enum Tab: Hashable { case home, workout, crew, progress, me }

struct RootView: View {
    @AppStorage(Prefs.onboarded) private var onboarded = false
    @State private var tab = Tab.home
    @Environment(RestTimer.self) private var timer
    @Query(filter: #Predicate<Workout> { $0.end == nil }) private var active: [Workout]
    @Query(filter: #Predicate<Workout> { $0.end != nil }, sort: \Workout.start, order: .reverse) private var finished: [Workout]
    @State private var router = Router.shared
    @AppStorage(AppTheme.key) private var themeRaw = AppTheme.system.rawValue
    @State private var pro = ProStore.shared
    @State private var shared: SharedPlan?
    @Environment(\.modelContext) private var ctx
    @Environment(\.scenePhase) private var phase

    /// Changes whenever anything the watch shows changes.
    private var syncKey: String {
        guard let w = active.first else { return "none" }
        return w.allSets.map { "\($0.uid)\($0.weight)\($0.reps)\($0.rir)\($0.done)\($0.skipped)" }.sorted().joined()
            + "\(timer.start?.timeIntervalSince1970 ?? 0)\(timer.target)"
    }

    var body: some View {
        let theme = AppTheme(rawValue: themeRaw) ?? .system
        TabView(selection: $tab) {
            HomeView(tab: $tab).tabItem { Label("Home", systemImage: "house.fill") }.tag(Tab.home)
            WorkoutTab(tab: $tab).tabItem { Label("Workout", systemImage: "dumbbell.fill") }.tag(Tab.workout)
            CrewView().tabItem { Label("Crew", systemImage: "person.2.fill") }.tag(Tab.crew)
            ProgressTab().tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }.tag(Tab.progress)
            MeView().tabItem { Label("Me", systemImage: "person.crop.circle") }.tag(Tab.me)
        }
        .id(themeRaw) // rebuild every view so static theme colors repaint
        .tint(theme.accent)
        .preferredColorScheme(theme.scheme)
        .environment(pro)
        .onAppear { TabBarLook.apply(theme) }
        .onChange(of: themeRaw) { _, new in TabBarLook.apply(AppTheme(rawValue: new) ?? .system) }
        .task { await pro.start() }
        .fullScreenCover(isPresented: Binding(get: { !onboarded }, set: { _ in })) { OnboardingView() }
        .onChange(of: syncKey, initial: true) {
            PhoneSync.shared.push(active.first)
            LiveRest.sync(active.first, timer: timer)
        }
        .sheet(isPresented: $router.checkIn) { CheckInSheet(workout: finished.first) }
        .sheet(isPresented: $router.quickLog) { QuickLogSheet { tab = .workout } }
        .sheet(item: $router.importing) { ImportSheet(url: $0.url) }
        .sheet(item: $shared) { ImportPlanSheet(payload: $0.payload) }
        .onChange(of: active.first?.doneSets) { WidgetSync.push(ctx) }
        .onOpenURL { url in
            if url.isFileURL { router.importing = ImportRequest(url: url); return }
            if url.scheme == PlanShare.scheme, url.host == "train" { tab = .workout; return }
            if url.scheme == PlanShare.scheme, url.host == "log" { router.quickLog = true; return }
            if let p = PlanShare.parse(url) { shared = SharedPlan(payload: p) } else { print("RootView: ignored link \(url.absoluteString.prefix(80))") }
        }
        .onChange(of: phase, initial: true) { _, p in
            WidgetSync.push(ctx)
            if p == .active {
                HealthSync.syncAll(ctx)
                // Photo work waits until the app has settled, so opening it stays smooth.
                Task(priority: .background) {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    await Thumbs.backfill(ctx); AlbumSync.autoLink(ctx); await AlbumSync.sync(ctx); await PhotoCheck.run(ctx)
                }
            }
        }
    }
}
