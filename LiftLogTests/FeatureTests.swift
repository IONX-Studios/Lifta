import SwiftData
import XCTest
@testable import LiftLog

private let library: [ExerciseMatch.Item] = (Seed.library + Seed.more).map { ($0.0, $0.1, $0.2) }
private func bodyweight(_ typed: String) -> Bool {
    ExerciseMatch.loose(typed, in: library).map { Bodyweight.check($0.name, equipment: $0.equipment) } ?? false
}
private func sets(_ line: String) -> [QuickLog.Entry] { QuickLog.lines(line, bodyweight: bodyweight).flatMap(\.sets) }
private func e(_ w: Double, _ r: Int) -> QuickLog.Entry { QuickLog.Entry(weight: w, reps: r) }

final class QuickLogTests: XCTestCase {
    func testWaysPeopleWriteSets() {
        XCTAssertEqual(sets("bench 185 8 8 6"), [e(185, 8), e(185, 8), e(185, 6)])
        XCTAssertEqual(sets("squat 225x5x3"), [e(225, 5), e(225, 5), e(225, 5)])
        XCTAssertEqual(sets("bench 3x8 @ 185"), [e(185, 8), e(185, 8), e(185, 8)])
        XCTAssertEqual(sets("bench 185 3x8"), [e(185, 8), e(185, 8), e(185, 8)])
        XCTAssertEqual(sets("bench 3 sets of 8 at 185"), [e(185, 8), e(185, 8), e(185, 8)])
        XCTAssertEqual(sets("bench 185x8, 8, 6"), [e(185, 8), e(185, 8), e(185, 6)])
        XCTAssertEqual(sets("bench 8 @ 185"), [e(185, 8)])
        XCTAssertEqual(sets("bench 185 lbs x 5 reps @8"), [e(185, 5)])   // @8 is effort
        XCTAssertEqual(sets("bench 135 10 155 8 175 6"), [e(135, 10), e(155, 8), e(175, 6)])
        XCTAssertEqual(sets("cable curl 20kg x 12"), [e(44, 12)])
        XCTAssertEqual(sets("lateral raise 10x12"), [e(10, 12)])
    }

    func testBodyweightNeedsNoWeight() {
        XCTAssertEqual(sets("pull-ups 10 8 6"), [e(0, 10), e(0, 8), e(0, 6)])
        XCTAssertEqual(sets("push ups 40 35"), [e(0, 40), e(0, 35)])
        XCTAssertEqual(sets("dips 3x8"), [e(0, 8), e(0, 8), e(0, 8)])
        XCTAssertEqual(sets("pull-ups +25 x 8"), [e(25, 8)])
    }

    func testNameOnItsOwnLine() {
        let l = QuickLog.lines("Bench press\n185x8\n185x6\n\nsquat 225 5")
        XCTAssertEqual(l, [.init(name: "bench press", sets: [e(185, 8), e(185, 6)]), .init(name: "squat", sets: [e(225, 5)])])
        XCTAssertTrue(QuickLog.lines("185 8 8").isEmpty)
        XCTAssertTrue(QuickLog.lines("felt great today").isEmpty)
    }

    func testNames() {
        func loose(_ s: String, _ prefer: [String] = []) -> String? { ExerciseMatch.loose(s, in: library, prefer: prefer)?.name }
        XCTAssertEqual(loose("bench"), "Barbell Bench Press")
        XCTAssertEqual(loose("bench", ["Dumbbell Bench Press"]), "Dumbbell Bench Press")
        XCTAssertEqual(loose("incline db"), "Incline Dumbbell Press")
        XCTAssertEqual(loose("rdl"), "Romanian Deadlift")
        XCTAssertEqual(loose("pullups"), "Pull-up")
        XCTAssertNil(loose("zercher carry"))
        func strict(_ s: String) -> String? { ExerciseMatch.strict(s, in: library)?.name }
        XCTAssertEqual(strict("Bench Press (Barbell)"), "Barbell Bench Press")
        XCTAssertEqual(strict("Squat (Barbell)"), "Back Squat")
        XCTAssertEqual(strict("Deadlift (Barbell)"), "Deadlift")
        XCTAssertEqual(strict("Lat Pulldown (Cable)"), "Lat Pulldown")
        XCTAssertEqual(strict("Squat (Smith Machine)"), "Smith Squat")
        XCTAssertNil(strict("Bench Press (Smith Machine)")) // not the barbell one
    }
}

final class ImportTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000) // Dec 2026

    private func read(_ text: String, kilos: Bool = false, monthFirst: Bool = true) throws -> WorkoutImport.Found {
        try WorkoutImport.read(text, library: library, gym: "Gym", kilos: kilos, monthFirst: monthFirst, now: now)
    }

    func testStrong() throws {
        let f = try read(#"""
        Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
        2026-01-05 18:33:12,"Push, heavy",1h 5m,Bench Press (Barbell),W,95,10,0,0,"easy ""warm""",,
        2026-01-05 18:33:12,"Push, heavy",1h 5m,Bench Press (Barbell),1,185,8,0,0,,,8
        2026-01-05 18:33:12,"Push, heavy",1h 5m,Bench Press (Barbell),Rest Timer,0,0,0,120,,,
        2026-01-07 18:00:00,Legs,50m,Pendulum Squat,1,200,10,0,0,,,
        """#)
        XCTAssertTrue(f.asksUnit)
        XCTAssertEqual(f.file.workouts.map(\.name), ["Push, heavy", "Legs"])
        let w = f.file.workouts[0]
        XCTAssertEqual(w.exercises.map(\.name), ["Barbell Bench Press"])
        XCTAssertEqual(w.exercises[0].sets.map(\.kind), ["W", "R"])
        XCTAssertEqual(w.exercises[0].sets[1].rir, 2)
        XCTAssertEqual(w.end, w.start.addingTimeInterval(3900))
        XCTAssertEqual(f.new, ["Pendulum Squat": "Quads"])
        XCTAssertEqual(f.skipped, 1)
    }

    func testHevyKilosAndDates() throws {
        let f = try read("""
        "title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_kg","reps","distance_km","duration_seconds","rpe"
        "Pull","5 Jan 2026, 18:33","5 Jan 2026, 19:30","","Pull Up","","","0","normal","","10","","",""
        "Pull","5 Jan 2026, 18:33","5 Jan 2026, 19:30","","Deadlift (Barbell)","","","0","normal","100","5","","",""
        """)
        XCTAssertFalse(f.asksUnit)
        XCTAssertEqual(f.file.workouts[0].exercises.map(\.name), ["Pull-up", "Deadlift"])
        XCTAssertEqual(f.file.workouts[0].exercises[1].sets[0].weight, 220.5)
    }

    func testFitNotesAndSemicolons() throws {
        let f = try read("Date;Exercise;Category;Weight;Weight Unit;Reps\n2026-02-01;Zercher Thing;Back;82,5;kgs;5\n2026-02-01;Zercher Thing;Back;82,5;kgs;5")
        XCTAssertEqual(f.file.workouts.count, 1)
        XCTAssertEqual(f.new, ["Zercher Thing": "Back"])
        XCTAssertEqual(f.file.workouts[0].exercises[0].sets.map(\.weight), [182, 182])
        XCTAssertEqual(Calendar.current.component(.hour, from: f.file.workouts[0].start), 12)
    }

    func testDayFirstIsWorkedOutFromTheFile() throws {
        let f = try read("Date,Exercise,Weight (lbs),Reps\n03/04/2026,Deadlift,300,5\n25/04/2026,Deadlift,305,5")
        XCTAssertEqual(f.file.workouts.map { Calendar.current.component(.month, from: $0.start) }, [4, 4])
    }

    func testNotesAndWeighIns() throws {
        let f = try read("Monday, Dec 1 2025\nbench 185 8 8\npull-ups 10\n\n12/3/2025\nsquat 225x5")
        XCTAssertEqual(f.file.workouts.map { $0.exercises.map(\.name) }, [["Barbell Bench Press", "Pull-up"], ["Back Squat"]])
        let b = try read("Date,Weight (kg)\n2026-01-01,80\n2026-01-02,79.5")
        XCTAssertEqual(b.file.body.map(\.weight), [176.4, 175.3])
        XCTAssertThrowsError(try read("hello,there\n1,2"))
        XCTAssertThrowsError(try read(""))
    }

    @MainActor func testImportingTwiceAddsNothing() throws {
        let c = try ModelContainer(for: Gym.self, Exercise.self, Plan.self, PlanItem.self, Workout.self, WorkoutExercise.self, SetLog.self, Partner.self, PartnerSet.self,
                                   BodyLog.self, MuscleFeedback.self, Measurement.self, Soreness.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = c.mainContext
        let f = try read("Date,Exercise,Weight (lbs),Reps\n2026-03-04,Zercher Thing,100,5\n2026-03-05,Zercher Thing,105,5")
        let file = WorkoutImport.apply(["Zercher Thing": "Quads"], to: f.file)
        _ = try Backup.merge(file, ctx)
        _ = try Backup.merge(file, ctx)
        XCTAssertEqual(Store.all(Workout.self, ctx).count, 2)
        XCTAssertEqual(Store.library(ctx)["Zercher Thing"]?.muscle, "Quads")
    }

    @MainActor func testWeighInsSkipDaysAlreadyLogged() throws {
        let c = try ModelContainer(for: Gym.self, Exercise.self, Plan.self, PlanItem.self, Workout.self, WorkoutExercise.self, SetLog.self, Partner.self, PartnerSet.self,
                                   BodyLog.self, MuscleFeedback.self, Measurement.self, Soreness.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = c.mainContext
        let file = try read("Date,Weight (lbs)\n2026-01-01,180\n2026-01-02,181").file
        let mine = BodyLog(weight: 179, photo: nil)
        mine.date = file.body[0].date.addingTimeInterval(-4 * 3600)
        ctx.insert(mine)
        _ = try Backup.merge(file, oneWeightPerDay: true, ctx)
        XCTAssertEqual(Store.all(BodyLog.self, ctx).compactMap(\.weight).sorted(), [179, 181])
    }

    @MainActor func testCatchUpFillsPlannedSetsFirst() throws {
        let c = try ModelContainer(for: Gym.self, Exercise.self, Plan.self, PlanItem.self, Workout.self, WorkoutExercise.self, SetLog.self, Partner.self, PartnerSet.self,
                                   BodyLog.self, MuscleFeedback.self, Measurement.self, Soreness.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = c.mainContext
        let bench = Exercise("Bench", "Chest", "Barbell", rest: 90, compound: true, pattern: "bench")
        ctx.insert(bench)
        let w = Workout(name: "Push", gymName: "", planName: nil)
        ctx.insert(w)
        Store.add(bench, sets: 3, to: w, gym: nil, goal: .hypertrophy, ctx)
        Store.catchUp([(ex: bench, sets: [e(185, 8), e(185, 6)])], minutesAgo: 30, gym: nil, goal: .hypertrophy, now: now, ctx)
        XCTAssertEqual(w.doneSets, 2)
        XCTAssertEqual(w.totalSets, 3)
        XCTAssertEqual(w.start, now.addingTimeInterval(-1800))
        XCTAssertEqual(w.allSets.compactMap(\.doneAt).max(), now)
        Store.catchUp([(ex: bench, sets: [e(185, 5), e(185, 5)])], minutesAgo: 30, gym: nil, goal: .hypertrophy, now: now.addingTimeInterval(600), ctx)
        XCTAssertEqual(w.entries.count, 1)
        XCTAssertEqual(w.doneSets, 4)
    }
}

final class RecoveryTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 0)
    private func h(_ hours: Double) -> Date { t0.addingTimeInterval(hours * 3600) }

    func testHoursToRecover() {
        XCTAssertEqual(Recovery.hours(after: t0, until: nil, checks: [.init(date: h(24), level: 2), .init(date: h(60), level: 0)]), 60)
        XCTAssertEqual(Recovery.hours(after: t0, until: nil, checks: [.init(date: h(30), level: 0)]), 30)
        XCTAssertNil(Recovery.hours(after: t0, until: nil, checks: [.init(date: h(90), level: 0)])) // never said it was sore
        XCTAssertNil(Recovery.hours(after: t0, until: h(48), checks: [.init(date: h(60), level: 0)])) // that's the next session's
        XCTAssertNil(Recovery.hours(after: t0, until: nil, checks: []))
    }

    func testExpectedHoursLearnsFromYou() {
        XCTAssertEqual(Recovery.expectedHours(sets: 4, history: []), 48)
        XCTAssertEqual(Recovery.expectedHours(sets: 20, history: []), 72)
        XCTAssertEqual(Recovery.expectedHours(sets: 4, history: [30, 30, 30, 30]), 30)
        XCTAssertEqual(Recovery.expectedHours(sets: 4, history: [30, 30]), 39)
    }

    func testReadyAt() {
        XCTAssertEqual(Recovery.readyAt(session: t0, expected: 48, latest: nil), h(48))
        XCTAssertEqual(Recovery.readyAt(session: t0, expected: 48, latest: .init(date: h(20), level: 0)), h(20))
        XCTAssertEqual(Recovery.readyAt(session: t0, expected: 48, latest: .init(date: h(40), level: 2)), h(64))
    }

    func testVolumeAdvice() {
        XCTAssertEqual(Recovery.advice(hours: 80, soreFor: nil, pump: 5)?.delta, -1)
        XCTAssertEqual(Recovery.advice(hours: nil, soreFor: 80, pump: 3)?.delta, -1)
        XCTAssertEqual(Recovery.advice(hours: 30, soreFor: nil, pump: 3)?.delta, 1)
        XCTAssertNil(Recovery.advice(hours: 30, soreFor: nil, pump: 5))
        XCTAssertNil(Recovery.advice(hours: 60, soreFor: nil, pump: 1))
        XCTAssertNil(Recovery.advice(hours: nil, soreFor: nil, pump: 1))
    }

    func testPumpEstimate() {
        let light = Array(repeating: Pump.Work(reps: 3, rir: 4, rest: 240), count: 2)
        let heavy = Array(repeating: Pump.Work(reps: 12, rir: 0, rest: 60), count: 8)
        XCTAssertEqual(Pump.estimate(light), 1)
        XCTAssertEqual(Pump.estimate(heavy), 5)
        // Someone who always rates lower than the guess gets lower guesses.
        XCTAssertEqual(Pump.estimate(heavy, rated: [(3, 5), (3, 5), (3, 5)]), 3)
    }
}

final class PlatformTests: XCTestCase {
    func testAdAfterEveryOtherWorkout() {
        var since = 0, shown: [Bool] = []
        for _ in 0..<6 { let r = Ads.next(since: since); since = r.since; shown.append(r.show) }
        XCTAssertEqual(shown, [false, true, false, true, false, true])
    }

    func testWidgetUsesTheGroupSideStoreSigned() {
        XCTAssertEqual(WidgetData.group(nil), "group.app.liftlog.ios")
        XCTAssertEqual(WidgetData.group(["ALTAppGroups": ["group.app.liftlog.ios.ABC123"]]), "group.app.liftlog.ios.ABC123")
    }

    func testWidgetNumbersMoveWithTime() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let d = WidgetData(next: "Push", days: [now, now, now.addingTimeInterval(-8 * 86_400)], recovering: [.init(name: "Back", readyAt: now.addingTimeInterval(60))])
        XCTAssertEqual(d.daysThisWeek(at: now), 1)
        XCTAssertEqual(d.daysThisWeek(at: now.addingTimeInterval(8 * 86_400)), 0)
        XCTAssertEqual(d.stillRecovering(at: now).count, 1)
        XCTAssertTrue(d.stillRecovering(at: now.addingTimeInterval(61)).isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(WidgetData.self, from: JSONEncoder().encode(d)), d)
    }

    func testWatchVitalsSurviveTheTrip() {
        let cmd = WatchCommand.vitals(bpm: 128, energy: 210)
        XCTAssertEqual(SyncCoding.decode(WatchCommand.self, from: SyncCoding.encode(cmd, key: "c"), key: "c"), cmd)
    }

    func testSleepOverlapsCountOnce() {
        let t = { (h: Double) in Date(timeIntervalSince1970: h * 3600) }
        XCTAssertEqual(Vitals.covered([(t(0), t(4)), (t(1), t(3)), (t(3), t(6)), (t(7), t(8))]), 7 * 3600)
    }

    func testReadingAge() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(Vitals.age(now.addingTimeInterval(-20), now: now), "just now")
        XCTAssertEqual(Vitals.age(now.addingTimeInterval(-300), now: now), "5 min ago")
        XCTAssertEqual(Vitals.age(now.addingTimeInterval(-7200), now: now), "2 h ago")
    }
}

final class CrewTests: XCTestCase {
    func testConfigNeedsBothHalves() {
        XCTAssertNil(CrewConfig(nil))
        XCTAssertNil(CrewConfig(["SupabaseURL": "", "SupabaseKey": ""]))
        XCTAssertNil(CrewConfig(["SupabaseURL": "http://example.com", "SupabaseKey": "k"]))
        XCTAssertEqual(CrewConfig(["SupabaseURL": "https://example.com", "SupabaseKey": "k"])?.key, "k")
    }

    func testPKCE() {
        // The example from RFC 7636, appendix B.
        XCTAssertEqual(PKCE.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        XCTAssertGreaterThanOrEqual(PKCE.verifier().count, 43)
        XCTAssertNotEqual(PKCE.verifier(), PKCE.verifier())
    }

    func testReadsTheFeed() throws {
        let json = #"[{"id":"p","owner":"o","name":"Push","started_at":"2026-12-14T04:31:14.123456+00:00","minutes":60,"sets":12,"volume":12000,"exercises":[{"exercise":"Bench","sets":3}],"profiles":{"name":"Ben"},"reactions":[{"owner":"me"}]}]"#
        let p = try CrewPost.decoder().decode([CrewPost].self, from: Data(json.utf8))[0]
        XCTAssertEqual(p.profiles?.name, "Ben")
        XCTAssertEqual(p.started_at, ISO8601DateFormatter().date(from: "2026-12-14T04:31:14Z"))
    }

    func testReadsASignIn() throws {
        let json = #"{"access_token":"a","refresh_token":"r","expires_in":3600,"token_type":"bearer","user":{"id":"u","user_metadata":{"full_name":"Ann"}}}"#
        let s = try CrewSession(reply: Data(json.utf8), now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(s.user, "u"); XCTAssertEqual(s.name, "Ann"); XCTAssertEqual(s.expires, Date(timeIntervalSince1970: 3600))
    }
}
