import XCTest
@testable import LiftLog

final class LogicTests: XCTestCase {
    func testProgressionAddsWeightAtTopOfRange() {
        let n = Progression.next(after: SetTarget(weight: 185, reps: 10, rir: 2), range: 6...10, targetRIR: 1, increment: 5)
        XCTAssertEqual(n, SetTarget(weight: 190, reps: 6, rir: 1))
    }

    func testProgressionAddsRepInsideRange() {
        let n = Progression.next(after: SetTarget(weight: 185, reps: 8, rir: 2), range: 6...10, targetRIR: 1, increment: 5)
        XCTAssertEqual(n, SetTarget(weight: 185, reps: 9, rir: 1))
    }

    func testProgressionHoldsWhenTooHard() {
        let n = Progression.next(after: SetTarget(weight: 185, reps: 7, rir: 0), range: 6...10, targetRIR: 1, increment: 5)
        XCTAssertEqual(n.weight, 185); XCTAssertEqual(n.reps, 7)
    }

    func testRestUsesDefaultUntilEnoughHistory() {
        XCTAssertEqual(Rest.suggested(base: 180, history: [240, 250]), 180)
    }

    func testRestBlendsAndClamps() {
        XCTAssertEqual(Rest.suggested(base: 180, history: [165, 190, 240, 175, 180]), 180)
        XCTAssertEqual(Rest.suggested(base: 60, history: [300, 300, 300]), 90) // clamped to 150%
    }

    func testCalibrationRoundTrip() {
        // Planet Fitness leg press: 100 lbs there ≈ 60 lbs at home base.
        let base = Calibration.toBase(450, factor: 0.6)
        XCTAssertEqual(base, 270)
        XCTAssertEqual(Calibration.fromBase(270, factor: 0.6), 450)
        XCTAssertEqual(Calibration.fromBase(272, factor: nil), 270)
        XCTAssertEqual(Calibration.estimate(base: [300, 310, 320], here: [500, 520]), 0.6)
    }

    func testE1RM() {
        XCTAssertEqual(Strength.e1RM(weight: 200, reps: 1), 200)
        XCTAssertEqual(Strength.e1RM(weight: 150, reps: 10), 200, accuracy: 0.001)
        XCTAssertEqual(Strength.change([200, 210])!, 5, accuracy: 0.001)
    }

    func testWeekStreak() {
        var cal = Calendar(identifier: .gregorian); cal.firstWeekday = 2
        let now = DateComponents(calendar: cal, year: 2026, month: 12, day: 8).date!
        let d = { (m: Int, day: Int) in DateComponents(calendar: cal, year: 2026, month: m, day: day).date! }
        XCTAssertEqual(Streak.weeks([d(12, 7), d(12, 1), d(11, 24)], now: now, calendar: cal), 3)
        XCTAssertEqual(Streak.weeks([d(12, 1), d(11, 24)], now: now, calendar: cal), 2) // this week not trained yet
        XCTAssertEqual(Streak.weeks([d(11, 10)], now: now, calendar: cal), 0)
    }

    func testFeedback() {
        XCTAssertEqual(FeedbackRule.setDelta(joint: 2, sore: 0, pump: 2, volume: 1), -1)
        XCTAssertEqual(FeedbackRule.setDelta(joint: 0, sore: 0, pump: 0, volume: 0), 1)
        XCTAssertEqual(FeedbackRule.setDelta(joint: 0, sore: 2, pump: 2, volume: 1), 0)
    }

    func testTrainingAge() {
        let s = Date(timeIntervalSince1970: 0), e = Date(timeIntervalSince1970: 14 * 86_400)
        XCTAssertEqual(TrainingAge.weeks.text(from: s, to: e), "2 weeks")
        XCTAssertEqual(TrainingAge.days.text(from: s, to: e), "14 days")
    }
}

final class SyncTests: XCTestCase {
    private func snap() -> WatchSnapshot {
        WatchSnapshot(workoutName: "Push A", gymName: "Gym", exercises: [
            WatchExercise(id: "e1", name: "Bench", muscle: "Chest", increment: 5, restSeconds: 180, sets: [
                WatchSet(id: "s1", weight: 185, reps: 8, rir: 2, done: true),
                WatchSet(id: "s2", weight: 185, reps: 7, rir: 2, done: false)]),
            WatchExercise(id: "e2", name: "Fly", muscle: "Chest", increment: 2.5, restSeconds: 90, sets: [
                WatchSet(id: "s3", weight: 30, reps: 12, rir: 1, done: false)])],
            restStart: nil, restTarget: 90)
    }

    func testCurrentAndLogSet() {
        var s = snap()
        XCTAssertEqual(s.current?.exercise, 0); XCTAssertEqual(s.current?.set, 1)
        let at = Date(timeIntervalSince1970: 100)
        s = s.applying(.logSet(id: "s2", weight: 190, reps: 6, rir: 1, at: at))
        XCTAssertEqual(s.exercises[0].sets[1], WatchSet(id: "s2", weight: 190, reps: 6, rir: 1, done: true))
        XCTAssertEqual(s.restStart, at); XCTAssertEqual(s.restTarget, 180)
        XCTAssertEqual(s.current?.exercise, 1)
        XCTAssertNil(s.applying(.endRest).restStart)
        XCTAssertEqual(s.applying(.restTarget(5)).restTarget, 15)
    }

    func testCodingRoundTrip() {
        let s = snap()
        XCTAssertEqual(SyncCoding.decode(WatchSnapshot.self, from: SyncCoding.encode(s, key: "k"), key: "k"), s)
        let cmd = WatchCommand.logSet(id: "s2", weight: 190, reps: 6, rir: 1, at: Date(timeIntervalSince1970: 5))
        XCTAssertEqual(SyncCoding.decode(WatchCommand.self, from: SyncCoding.encode(cmd, key: "c"), key: "c"), cmd)
        XCTAssertNil(SyncCoding.decode(WatchSnapshot.self, from: SyncCoding.encode(nil as WatchSnapshot?, key: "k"), key: "k"))
    }
}

final class V4Tests: XCTestCase {
    func testSpreadAvoidsBackToBack() {
        let m = ["Chest", "Chest", "Shoulders", "Triceps"]
        let o = Order.spread(m).map { m[$0] }
        XCTAssertEqual(o, ["Chest", "Shoulders", "Chest", "Triceps"])
        XCTAssertEqual(Order.spread(["Back", "Back"]), [0, 1])
    }

    func testCoach() {
        XCTAssertEqual(Coach.advice(weight: 40, reps: 12, rir: 4, range: 10...15, targetRIR: 1, increment: 5), .addReps(15))
        XCTAssertEqual(Coach.advice(weight: 40, reps: 15, rir: 4, range: 10...15, targetRIR: 1, increment: 5), .addWeight(45))
        XCTAssertEqual(Coach.advice(weight: 100, reps: 5, rir: 0, range: 6...10, targetRIR: 1, increment: 5), .dropWeight(95))
        XCTAssertNil(Coach.advice(weight: 100, reps: 8, rir: 1, range: 6...10, targetRIR: 1, increment: 5))
    }

    func testWarmup() {
        let w = Warmup.sets(work: 225, equipment: "Barbell")
        XCTAssertEqual(w.map(\.weight), [45, 90, 135, 180])
        XCTAssertTrue(Warmup.sets(work: 50, equipment: "Barbell").isEmpty)
        XCTAssertEqual(Warmup.sets(work: 60, equipment: "Dumbbells").map(\.weight), [30, 45])
    }

    func testPlates() {
        XCTAssertEqual(Plates.perSide(225), [45, 45])
        XCTAssertEqual(Plates.perSide(185), [45, 25])
        XCTAssertEqual(Plates.perSide(50), [2.5])
        XCTAssertNil(Plates.perSide(46))
        XCTAssertEqual(Plates.perSide(45), [])
    }

    func testMeso() {
        let s = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(Meso.week(start: s, now: s.addingTimeInterval(9 * 86_400), length: 5), 1)
        XCTAssertTrue(Meso.isDeload(start: s, now: s.addingTimeInterval(30 * 86_400), length: 5))
        XCTAssertFalse(Meso.isDeload(start: s, now: s.addingTimeInterval(36 * 86_400), length: 5))
        XCTAssertEqual(Meso.deloadSets(3), 2)
    }

    func testActiveMinutesIgnoresEarlyStart() {
        let start = Date(timeIntervalSince1970: 0)
        let sets = [start.addingTimeInterval(60_000), start.addingTimeInterval(63_600)]
        XCTAssertEqual(activeMinutes(sets, start: start, end: nil), 61)
    }
}

import SwiftData

final class BackupTests: XCTestCase {
    @MainActor private func container() throws -> ModelContainer {
        try ModelContainer(for: Gym.self, Exercise.self, Plan.self, PlanItem.self, Workout.self, WorkoutExercise.self, SetLog.self,
                           BodyLog.self, MuscleFeedback.self, Measurement.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @MainActor func testExportThenRestoreAddsOnlyMissing() throws {
        let ca = try container() // keep containers alive; contexts don't retain them
        let a = ca.mainContext
        let ex = Exercise("Test Press", "Chest", "Barbell", rest: 90, compound: true, pattern: "bench")
        a.insert(ex)
        let w = Workout(name: "Push", gymName: "Gym", planName: nil)
        w.end = .now
        a.insert(w)
        let e = WorkoutExercise(ex, order: 0)
        a.insert(e); w.entries.append(e)
        let s = SetLog(order: 0, weight: 135, reps: 8, rir: 1); s.done = true
        a.insert(s); e.sets.append(s)
        a.insert(BodyLog(weight: 180, photo: nil))
        try a.save()
        let url = try Backup.write(a)

        let cb = try container()
        let b = cb.mainContext
        _ = try Backup.restore(url, b)
        _ = try Backup.restore(url, b) // second time adds nothing
        let ws = Store.all(Workout.self, b)
        XCTAssertEqual(ws.count, 1)
        XCTAssertEqual(ws.first?.allSets.first?.weight, 135)
        XCTAssertEqual(Store.all(BodyLog.self, b).count, 1)
    }
}

final class PoseScoreTests: XCTestCase {
    // Waist-up mirror video, facing the camera: no legs in frame.
    func testWaistUpFrontGivesChest() {
        let j: [String: PoseScore.Joint] = [
            "head_joint": (0.5, 0.80, 0.9), "left_eye_joint": (0.48, 0.82, 0.9), "neck_1_joint": (0.5, 0.68, 0.9),
            "left_shoulder_1_joint": (0.30, 0.66, 0.9), "right_shoulder_1_joint": (0.70, 0.66, 0.9),
            "left_forearm_joint": (0.25, 0.45, 0.8), "right_forearm_joint": (0.75, 0.45, 0.8),
            "left_upLeg_joint": (0.40, 0.25, 0.5), "right_upLeg_joint": (0.60, 0.25, 0.5)]
        let s = PoseScore.scores(j)
        XCTAssertGreaterThan(s["Chest"] ?? 0, 0.3)
        XCTAssertNil(s["Front"])
        XCTAssertNil(s["Side"])
    }

    // Side-on triceps pose: one shoulder hidden.
    func testSideOnGivesSideAndArms() {
        let j: [String: PoseScore.Joint] = [
            "head_joint": (0.45, 0.82, 0.9), "neck_1_joint": (0.5, 0.70, 0.8),
            "right_shoulder_1_joint": (0.55, 0.68, 0.9), "right_forearm_joint": (0.58, 0.45, 0.9), "right_hand_joint": (0.52, 0.28, 0.8)]
        let s = PoseScore.scores(j)
        XCTAssertGreaterThan(s["Side"] ?? 0, 0.3)
        XCTAssertGreaterThan(s["Arms"] ?? 0, 0.3)
        XCTAssertNil(s["Chest"])
    }
}
