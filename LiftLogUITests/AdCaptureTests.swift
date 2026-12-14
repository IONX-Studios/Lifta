import XCTest

/// Ad capture (branch `ad/screenshots`): drives the real app on the simulator through the flows the ad
/// shows and keeps full-resolution screenshots (plus accessibility dumps) as test attachments.
final class AdCaptureTests: XCTestCase {
    var app: XCUIApplication!
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        let theme = ProcessInfo.processInfo.environment["AD_THEME"] ?? "ember"
        app.launchArguments = ["-adDemoSeed", "-adProMode", "-adTheme", theme, "-onboarded", "YES"]
    }

    // MARK: helpers
    func shot(_ name: String, settle: Double = 1.0, dump: Bool = true) {
        if settle > 0 { Thread.sleep(forTimeInterval: settle) }
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if dump {
            let d = XCTAttachment(string: app.debugDescription)
            d.name = name + "_tree"
            d.lifetime = .keepAlways
            add(d)
        }
    }

    func burst(_ base: String, count: Int) {
        for i in 0..<count { shot(String(format: "%@_%02d", base, i), settle: 0, dump: false) }
    }

    func clearAlerts(wait: Double = 6) {
        let end = Date().addingTimeInterval(wait)
        while Date() < end {
            for l in ["Allow", "Allow While Using App", "OK"] where springboard.buttons[l].exists {
                springboard.buttons[l].tap(); Thread.sleep(forTimeInterval: 0.8)
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    @discardableResult
    func tapLabel(_ text: String, exact: Bool = false, timeout: Double = 4) -> Bool {
        let p = exact ? NSPredicate(format: "label == %@", text) : NSPredicate(format: "label CONTAINS[c] %@", text)
        for q in [app.buttons, app.otherElements, app.staticTexts] {
            let e = q.matching(p).firstMatch
            if e.waitForExistence(timeout: timeout / 3), e.isHittable { e.tap(); return true }
        }
        return false
    }

    func tab(_ name: String) { app.tabBars.buttons[name].tap(); Thread.sleep(forTimeInterval: 0.6) }

    func scrollTo(_ text: String, max: Int = 8) {
        let e = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
        var n = 0
        while !(e.exists && e.isHittable && e.frame.minY > 120) && n < max { app.swipeUp(velocity: .slow); n += 1 }
    }

    // MARK: the ad flows
    func test2_AdFlows() {
        app.launch()
        clearAlerts()
        _ = app.tabBars.buttons["Home"].waitForExistence(timeout: 10)

        // Home
        tab("Home"); shot("A01_home", settle: 1.5)
        app.swipeUp(velocity: .slow); shot("A02_home_body")
        app.swipeUp(velocity: .slow); shot("A03_home_foryou")
        app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast)

        // Workout tab
        tab("Workout"); shot("B01_workout_hub")

        // Progress
        tab("Progress"); shot("C01_progress", settle: 2.0)
        app.swipeUp(velocity: .slow); shot("C02_progress_s1")
        app.swipeUp(velocity: .slow); shot("C03_progress_s2")
        app.swipeUp(velocity: .slow); shot("C04_progress_s3")
        app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast)
        if tapLabel("Ranks", exact: true) { shot("C10_ranks", settle: 1.5); app.swipeUp(velocity: .slow); shot("C11_ranks_s1"); app.swipeDown(velocity: .fast) }
        if tapLabel("Body", exact: true) { shot("C20_body", settle: 1.5) }
        if tapLabel("History", exact: true) { shot("C30_history", settle: 1.5) }
        tapLabel("Lifts", exact: true)

        // Me -> Ranks
        tab("Me"); shot("D01_me")
        if tapLabel("Overall rank") || tapLabel("Champion") { shot("D02_ranks", settle: 1.5); app.navigationBars.buttons.firstMatch.tap() }

        // Start today's workout from Home and log the first set in focus mode
        tab("Home")
        if !tapLabel("Start", exact: true) { tapLabel("Start") }
        clearAlerts(wait: 2)
        shot("E01_workout_overview", settle: 1.5)
        tapLabel("Full screen")
        shot("E02_focus", settle: 1.5)
        burst("E03_focus_hold", count: 3)
        // log the set: burst through the tap so the transition is captured frame by frame
        let log = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Log set")).firstMatch
        if log.waitForExistence(timeout: 3) {
            log.tap()
            burst("E04_after_log", count: 8)
            shot("E05_resting_a", settle: 1.0)
            shot("E06_resting_b", settle: 2.0)
            shot("E07_resting_c", settle: 3.0)
            if tapLabel("End rest") { shot("E08_next_set", settle: 1.2) }
            // second set: one more rep (+1 rep control) then log
            let plus = app.buttons.matching(NSPredicate(format: "label == %@", "Add")).allElementsBoundByIndex
            if plus.count >= 2 { plus[1].tap(); shot("E09_reps_plus", settle: 0.6) }
            if log.waitForExistence(timeout: 3) { log.tap(); burst("E10_after_log2", count: 5); shot("E11_resting2", settle: 1.5) }
        }
        // back to overview to see the logged sets
        if tapLabel("Back to workout") || tapLabel("Close") { shot("E20_overview_after", settle: 1.2) }
        app.swipeDown(velocity: .fast)
        shot("E21_after", settle: 1.0)
    }
}
