import UIKit
import XCTest

/// Alex (phone 1) and Sam (phone 2) use the real app at the same time and become friends in Crew.
/// Started by ci/two-phones/run.sh, once per simulator. They wait for each other through files in SHARED.
final class TwoPhoneTests: XCTestCase {
    private let app = XCUIApplication()
    private let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let env = ProcessInfo.processInfo.environment
    private var folder: URL { URL(fileURLWithPath: env["SHARED"] ?? "/tmp") }
    private var phone: String { env["PHONE"] ?? "" }
    private var count = 0
    private var failures = 0
    private var results = ""

    override func record(_ issue: XCTIssue) { failures += 1; super.record(issue) }

    func testTwoPhones() throws {
        guard env["SHARED"] != nil else { throw XCTSkip("Only runs from ci/two-phones/run.sh") }
        continueAfterFailure = true
        app.launch()
        if phone == "1" { alex() } else { sam() }
    }

    // MARK: Phone 1: has a training history

    private func alex() {
        step("Skip setup") { tap("Skip setup"); see("Quick actions", scroll: true) }
        step("Import a Strong export by pasting it") {
            tab("Me")
            tap("Settings, Health, backup")
            tap("Import from another app")
            UIPasteboard.general.string = strongExport
            tap("Paste")
            tap("Add to Lifta")
            see("Added")
            tap("Done")
            tap("Done")
        }
        step("Say which muscles are sore") {
            tab("Home")
            see("Sore from Push?", scroll: true)
            tap("Chest")
            tap("Save")
            see("1 muscle still recovering", scroll: true)
        }
        step("Mark it recovered") { tap("Chest is not sore any more"); see("Everything's recovered") }
        step("Sign in to Crew with an email code") {
            tab("Crew")
            type("alex@example.com", into: app.textFields["Email"])
            tap("Email me a code")
            type("123456", into: app.textFields["Code"])
            tap("Sign in")
            name("Alex")
            let code = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9A-F]{10}")).firstMatch
            XCTAssertTrue(code.waitForExistence(timeout: 40), "no friend code")
            tell("code", code.label)
        }
        step("Accept Sam's friend request") {
            hear("asked")
            reload(until: "Accept")
            tap("Accept")
            gone("Wants to be friends")
            tell("accepted")
        }
        step("See Sam's workout and like it") {
            hear("posted")
            reload(until: "Deadlift")
            tap("Like, 0 likes")
            see("Remove your like, 1 likes")
            tell("liked")
        }
        step("Save Sam's workout") { tap("Save workout"); tap("Save to my workouts") }
        step("Connect Apple Health") {
            tab("Home")
            // Apple's own permission sheet. It can time out the first time on a slow simulator.
            let all = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Turn On All'")).firstMatch
            for _ in 0..<3 where !all.exists { tap("Connect Apple Health"); _ = all.waitForExistence(timeout: 40) }
            if all.exists { all.tap(); tap("Allow") }
            gone("Connect Apple Health")
        }
        step("Block Sam, and the post goes away") {
            hear("sawLike")
            tab("Crew")
            tap("Options for Sam")
            tap("Block")
            gone("Deadlift")
        }
    }

    // MARK: Phone 2: installs the app halfway through a workout

    private func sam() {
        step("Log sets mid-workout from setup") {
            tap("Mid-workout? Log now")
            typeSets("bench 185 8 8 6\npull-ups 10 8")
            see("Barbell Bench Press")
            tap("Log 5 sets")
            see("Finish workout", scroll: true)
        }
        step("Finish and rate the pump, with no ad") {
            tap("Finish workout")
            tap("Check in now: pump, weight, photos")
            tap("Chest pump 4 of 5")
            tap("Save")
            tap("Save workout")
            sleep(3)
            XCTAssertFalse(app.staticTexts["Full-screen ad"].exists, "an ad after the first workout")
        }
        step("Sign in to Crew through the browser") {
            tab("Crew")
            tap("Continue with Google")
            let go = system.alerts.buttons["Continue"]
            if go.waitForExistence(timeout: 40) { go.tap() }
            name("Sam")
        }
        step("Add Alex by code") {
            type(hear("code"), into: app.textFields["A friend's code"])
            tap("Add")
            see("Request sent", scroll: true)
            tell("asked")
            hear("accepted")
        }
        step("Turn sharing on") {
            tab("Home"); tab("Crew")
            let s = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Share my finished'")).firstMatch
            XCTAssertTrue(s.waitForExistence(timeout: 40))
            s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            XCTAssertEqual(s.value as? String, "1")
        }
        step("Second workout: shared with Alex, then the ad") {
            tab("Workout")
            tap("Log fast: type sets you've already done")
            typeSets("deadlift 315 5 5 3")
            tap("Log 3 sets")
            tap("Finish workout")
            tap("Save workout")
            see("Full-screen ad")
            shot("ad")
            let close = app.buttons["Close ad"]
            XCTAssertTrue(close.waitForExistence(timeout: 30), "the ad can't be closed")
            close.tap()
            tab("Crew")
            reload(until: "Deadlift")
            tell("posted")
        }
        step("See Alex's like") {
            hear("liked")
            reload(until: "Like, 1 likes")
            tell("sawLike")
        }
        step("Put the app away") { XCUIDevice.shared.press(.home) }
    }

    // MARK: Doing things

    private func step(_ name: String, _ work: () -> Void) {
        let before = failures
        work()
        count += 1
        shot(name)
        results += "\(failures == before ? "ok  " : "FAIL") phone \(phone): \(name)\n"
        try? results.write(to: folder.appendingPathComponent("results-\(phone).txt"), atomically: true, encoding: .utf8)
        // Start the next step from a clean screen, and keep what was on this one.
        if failures > before {
            try? app.debugDescription.write(to: folder.appendingPathComponent("screen-\(phone)-\(count).txt"), atomically: true, encoding: .utf8)
            app.launch()
        }
    }

    private func shot(_ name: String) {
        let file = "phone\(phone)-\(String(format: "%02d", count))-\(name.filter { $0.isLetter || $0 == " " }.replacingOccurrences(of: " ", with: "-")).png"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(file))
    }

    /// Notification and other permission questions.
    private func allowAlerts() {
        for label in ["Allow", "Allow Paste", "Allow While Using App"] where system.alerts.buttons[label].exists { system.alerts.buttons[label].tap() }
    }

    /// Anything whose label is, or starts with, the text. Prefers one that can be tapped.
    private func find(_ text: String, buttons: Bool = false) -> XCUIElement {
        let all = app.descendants(matching: buttons ? .button : .any)
        let exact = all.matching(NSPredicate(format: "label ==[c] %@", text))
        let found = exact.firstMatch.exists ? exact : all.matching(NSPredicate(format: "label BEGINSWITH[c] %@", text))
        guard buttons, found.firstMatch.exists, !found.firstMatch.isHittable else { return found.firstMatch }
        return found.allElementsBoundByIndex.first(where: \.isHittable) ?? found.firstMatch
    }

    /// The simulators share a small Mac and can take seconds per look, so these count looks as well as time.
    private func look(_ seconds: Double = 60, _ done: (Int) -> Bool) -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        var i = 0
        while i < 14 || Date.now < end { if done(i) { return true }; i += 1 }
        return false
    }

    /// Off screen, or under the tab bar: wait a moment, then look further down, then back up.
    private func scroll(_ i: Int) {
        if i < 3 { sleep(1) } else if (i - 3) % 14 < 8 { app.swipeUp(velocity: .slow) } else { app.swipeDown() }
    }

    private func tap(_ text: String, line: UInt = #line) {
        let ok = look { i in
            allowAlerts()
            let e = find(text, buttons: true)
            guard e.exists, e.isHittable else { scroll(i); return false }
            usleep(500_000)
            guard e.exists, e.isHittable else { return false }
            e.tap(); usleep(700_000)
            return true
        }
        if !ok { XCTFail("couldn't tap “\(text)”", line: line) }
    }

    private func see(_ text: String, scroll scrolling: Bool = false, line: UInt = #line) {
        let ok = look { i in
            allowAlerts()
            if find(text).exists { return true }
            if scrolling { scroll(i) } else { sleep(1) }
            return false
        }
        if !ok { XCTFail("never saw “\(text)”", line: line) }
    }

    private func gone(_ text: String, line: UInt = #line) {
        if !look(30, { _ in if !find(text).exists { return true }; sleep(1); return false }) { XCTFail("“\(text)” is still there", line: line) }
    }

    private func tab(_ name: String) { allowAlerts(); app.tabBars.buttons[name].tap(); sleep(1) }

    /// Crew loads again each time its tab opens.
    private func reload(until text: String, line: UInt = #line) {
        for _ in 0..<8 {
            tab("Home"); tab("Crew")
            for _ in 0..<3 { if find(text).exists { return }; sleep(1) }
        }
        XCTFail("Crew never showed “\(text)”", line: line)
    }

    private func type(_ text: String, into field: XCUIElement, line: UInt = #line) {
        guard field.waitForExistence(timeout: 40) else { return XCTFail("no field for “\(text)”", line: line) }
        for _ in 0..<6 where !field.isHittable { app.swipeUp(velocity: .slow) }
        // A closing sheet can swallow the first tap.
        let focused = look(30) { _ in
            field.tap(); sleep(1)
            return field.value(forKey: "hasKeyboardFocus") as? Bool == true
        }
        guard focused else { return XCTFail("the keyboard never opened for “\(text)”", line: line) }
        field.typeText(text)
    }

    private func typeSets(_ text: String, line: UInt = #line) {
        let long = app.textViews.firstMatch
        type(text, into: long.waitForExistence(timeout: 8) ? long : app.textFields.firstMatch, line: line)
    }

    private func name(_ n: String) {
        see("What should friends call you?")
        type(n, into: app.textFields["Name"])
        tap("Continue")
        see("Your code", scroll: true)
    }

    private func tell(_ what: String, _ text: String = "yes") {
        XCTAssertNoThrow(try text.write(to: folder.appendingPathComponent(what), atomically: true, encoding: .utf8))
    }

    @discardableResult private func hear(_ what: String, line: UInt = #line) -> String {
        for _ in 0..<900 {
            if let s = try? String(contentsOf: folder.appendingPathComponent(what), encoding: .utf8) { return s }
            sleep(1)
        }
        XCTFail("the other phone never said “\(what)”", line: line)
        return "?"
    }

    private var strongExport: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func rows(_ hoursAgo: Double, _ name: String, _ lifts: [(String, Int)]) -> [String] {
            let d = f.string(from: Date.now.addingTimeInterval(-hoursAgo * 3600))
            return lifts.flatMap { l in (1...4).map { "\(d),\(name),55m,\(l.0),\($0),\(l.1),8,0,0,,,8" } }
        }
        return (["Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE"]
            + rows(190, "Pull", [("Lat Pulldown (Cable)", 140), ("Deadlift (Barbell)", 315)])
            + rows(21, "Push", [("Bench Press (Barbell)", 185), ("Overhead Press (Barbell)", 115)])).joined(separator: "\n")
    }
}
