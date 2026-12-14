import XCTest

/// Ad capture (branch `ad/screenshots`): walks the real app on the simulator and saves full-resolution
/// screenshots plus an accessibility dump per screen into $SHOT_DIR.
final class AdCaptureTests: XCTestCase {
    var app: XCUIApplication!
    let dir: String = ProcessInfo.processInfo.environment["SHOT_DIR"] ?? "/tmp/lifta-shots"
    var marks: [String] = []
    let t0 = Date()

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        app = XCUIApplication()
        let theme = ProcessInfo.processInfo.environment["AD_THEME"] ?? "ember"
        app.launchArguments = ["-adDemoSeed", "-adProMode", "-adTheme", theme, "-onboarded", "YES", "-theme", theme]
        addUIInterruptionMonitor(withDescription: "alerts") { a in
            for l in ["Allow", "Allow While Using App", "OK", "Don’t Allow", "Don't Allow", "Not Now"] where a.buttons[l].exists {
                a.buttons[l].tap(); return true
            }
            return false
        }
    }

    override func tearDown() {
        try? marks.joined(separator: "\n").write(toFile: dir + "/_marks_\(name.replacingOccurrences(of: " ", with: "_")).txt", atomically: true, encoding: .utf8)
    }

    // MARK: helpers
    func mark(_ s: String) { marks.append(String(format: "%.2f\t%@", Date().timeIntervalSince(t0), s)) }

    func shot(_ name: String, settle: Double = 1.2) {
        Thread.sleep(forTimeInterval: settle)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
        try? app.debugDescription.write(toFile: dir + "/\(name).txt", atomically: true, encoding: .utf8)
        mark("shot \(name)")
    }

    func dismissSystemAlerts() {
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {
            var hit = false
            for l in ["Allow", "Allow While Using App", "OK", "Don’t Allow", "Not Now"] where sb.buttons[l].exists {
                sb.buttons[l].tap(); hit = true; break
            }
            if !hit { break }
            Thread.sleep(forTimeInterval: 0.6)
        }
    }

    @discardableResult
    func tap(_ q: XCUIElementQuery, _ label: String, timeout: Double = 3) -> Bool {
        let e = q[label]
        if e.waitForExistence(timeout: timeout), e.isHittable { e.tap(); mark("tap \(label)"); return true }
        mark("MISSING \(label)")
        return false
    }

    @discardableResult
    func tapContaining(_ text: String, timeout: Double = 3) -> Bool {
        let p = NSPredicate(format: "label CONTAINS[c] %@", text)
        let e = app.descendants(matching: .any).matching(p).firstMatch
        if e.waitForExistence(timeout: timeout), e.isHittable { e.tap(); mark("tap~ \(text)"); return true }
        mark("MISSING~ \(text)")
        return false
    }

    func tab(_ name: String) { tap(app.tabBars.buttons, name) }

    func scrollShots(_ base: String, pages: Int) {
        for i in 1...pages {
            app.swipeUp(velocity: .slow)
            shot("\(base)_s\(i)", settle: 1.0)
        }
        for _ in 0..<pages { app.swipeDown(velocity: .fast) }
    }

    // MARK: pass 1: explore every screen
    func test1_Explore() {
        app.launch()
        Thread.sleep(forTimeInterval: 3)
        dismissSystemAlerts()
        app.tap()
        shot("01_home", settle: 2)
        scrollShots("01_home", pages: 3)

        tab("Workout"); shot("02_workout")
        scrollShots("02_workout", pages: 3)

        tab("Progress"); shot("03_progress", settle: 2)
        scrollShots("03_progress", pages: 5)

        tab("Crew"); shot("04_crew")

        tab("Me"); shot("05_me")
        if tapContaining("rank") { shot("06_ranks", settle: 1.5); scrollShots("06_ranks", pages: 3); app.navigationBars.buttons.firstMatch.tap() }

        // a real workout: start today's plan from Home and log sets
        tab("Home"); Thread.sleep(forTimeInterval: 1)
        if !tap(app.buttons, "Start") { tapContaining("Start") }
        dismissSystemAlerts()
        shot("10_workout_active", settle: 2)
        scrollShots("10_workout_active", pages: 2)
        if tapContaining("Log set") { shot("11_after_log", settle: 0.6); shot("12_resting", settle: 2.5) }
        if tapContaining("Log set") { shot("13_after_log2", settle: 0.6) }
        tapContaining("Full screen"); shot("14_focus", settle: 1.5)
    }
}
