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
        try ModelContainer(for: Gym.self, Exercise.self, Plan.self, PlanItem.self, Workout.self, WorkoutExercise.self, SetLog.self, Partner.self, PartnerSet.self,
                           BodyLog.self, MuscleFeedback.self, Measurement.self, Soreness.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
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
    private func front(_ extra: [String: PoseScore.Joint]) -> [String: PoseScore.Joint] {
        ["head_joint": (0.5, 0.82, 0.9), "left_eye_joint": (0.48, 0.84, 0.9),
         "left_shoulder_1_joint": (0.32, 0.66, 0.9), "right_shoulder_1_joint": (0.68, 0.66, 0.9),
         "left_upLeg_joint": (0.42, 0.22, 0.6), "right_upLeg_joint": (0.58, 0.22, 0.6)].merging(extra) { $1 }
    }

    func testFrontCrabFlexTagsChestShouldersTriceps() {
        let r = PoseScore.read(front(["left_forearm_joint": (0.24, 0.40, 0.9), "right_forearm_joint": (0.76, 0.40, 0.9),
                                      "left_hand_joint": (0.47, 0.28, 0.9), "right_hand_joint": (0.53, 0.28, 0.9)]))
        XCTAssertEqual(r?.label, "front-crab")
        XCTAssertTrue(Set(r?.tags ?? []).isSuperset(of: ["Front", "Chest", "Shoulders", "Triceps"]))
        XCTAssertFalse(r?.tags.contains("Abs") ?? true, "arms cover the abs in a most-muscular")
    }

    func testRelaxedFrontIsLowFlex() {
        let r = PoseScore.read(front(["left_forearm_joint": (0.30, 0.42, 0.9), "right_forearm_joint": (0.70, 0.42, 0.9),
                                      "left_hand_joint": (0.31, 0.22, 0.9), "right_hand_joint": (0.69, 0.22, 0.9)]))
        XCTAssertEqual(r?.label, "front")
        XCTAssertLessThan(r?.flex ?? 1, 0.5)
        XCTAssertTrue(r?.tags.contains("Abs") ?? false, "stomach is clear in a relaxed front pose")
        XCTAssertGreaterThan(r?.framing ?? 0, 0.6)
    }

    func testHandOverFaceRejected() {
        var j = front(["left_forearm_joint": (0.40, 0.70, 0.9), "left_hand_joint": (0.50, 0.82, 0.9)])
        j["head_joint"] = nil; j["left_eye_joint"] = nil
        XCTAssertEqual(PoseScore.read(j)?.rejected, "hand over face")
    }

    func testHiddenShoulderWithSquareHipsIsNotSide() {
        var j = front([:])
        j["right_shoulder_1_joint"] = nil
        XCTAssertEqual(PoseScore.read(j)?.rejected, "arm blocking a shoulder")
    }

    func testAbsAndThighIsNotHandOverFace() {
        let r = PoseScore.read(front(["left_forearm_joint": (0.18, 0.82, 0.9), "right_forearm_joint": (0.82, 0.82, 0.9),
                                      "left_hand_joint": (0.44, 0.86, 0.8), "right_hand_joint": (0.56, 0.86, 0.8)]))
        XCTAssertEqual(r?.label, "abs-thigh")
    }

    func testInBetweenMomentIsNotAPose() {
        // One arm half raised, the other down: moving between poses.
        let r = PoseScore.read(front(["left_forearm_joint": (0.26, 0.55, 0.9), "left_hand_joint": (0.22, 0.62, 0.9),
                                      "right_forearm_joint": (0.70, 0.42, 0.9), "right_hand_joint": (0.69, 0.22, 0.9)]))
        XCTAssertEqual(r?.isPose, false)
    }

    func testTagFiltersIncludeMuscles() {
        XCTAssertTrue(PhotoTag.matches(["Front", "Biceps"], "Arms"))
        XCTAssertTrue(PhotoTag.matches(["Back", "Glutes"], "Legs"))
        XCTAssertFalse(PhotoTag.matches(["Front", "Chest"], "Arms"))
    }

    func testPosePlanForPushDay() {
        let ids = PhysiquePose.plan(for: ["Chest", "Shoulders", "Triceps"]).map(\.id)
        XCTAssertEqual(ids.first, "front")
        XCTAssertTrue(ids.contains("front-crab"))
        XCTAssertTrue(ids.contains("side-triceps"))
        XCTAssertLessThanOrEqual(ids.count, 6)
        XCTAssertNotNil(PhysiquePose.named("side-chest"))
    }

    func testSideTricepsPose() {
        let j: [String: PoseScore.Joint] = [
            "head_joint": (0.45, 0.84, 0.9), "left_shoulder_1_joint": (0.50, 0.66, 0.9), "right_shoulder_1_joint": (0.56, 0.66, 0.5),
            "right_forearm_joint": (0.58, 0.45, 0.9), "right_hand_joint": (0.57, 0.25, 0.9), "right_upLeg_joint": (0.52, 0.22, 0.6)]
        let r = PoseScore.read(j)
        XCTAssertEqual(r?.label, "side-triceps")
        XCTAssertTrue(r?.tags.contains("Triceps") ?? false)
    }
}

final class BodyMathTests: XCTestCase {
    func testHeightParsing() {
        XCTAssertEqual(BodyMath.inches("5'11\""), 71)
        XCTAssertEqual(BodyMath.inches("5 10"), 70)
        XCTAssertEqual(BodyMath.inches("71"), 71)
        XCTAssertEqual(BodyMath.inches("180 cm")!, 70.87, accuracy: 0.01)
        XCTAssertNil(BodyMath.inches(""))
    }

    func testBMIAndNavy() {
        XCTAssertEqual(BodyMath.bmi(lbs: 162, inches: 70), 23.24, accuracy: 0.01)
        // Male 70 in, neck 15, waist 31: Navy ≈ 11.1%
        XCTAssertEqual(BodyMath.navy(sex: .male, height: 70, neck: 15, waist: 31, hips: nil)!, 11.1, accuracy: 0.3)
        XCTAssertNil(BodyMath.navy(sex: .male, height: 70, neck: 15, waist: 14, hips: nil))
    }

    func testFFMI() {
        let f = BodyMath.ffmi(lbs: 162, inches: 70, bodyFat: 11)
        XCTAssertEqual(f.raw, 20.7, accuracy: 0.2)
    }

    func testCombineWidensOnDisagreement() {
        let c = BodyMath.combine([(10.8, 3), (11.5, 4)])!
        XCTAssertEqual(c.value, 11.1, accuracy: 0.2)
        let d = BodyMath.combine([(10, 2), (20, 2)])!
        XCTAssertGreaterThanOrEqual(d.sd, 5)
    }

    func testPlans() {
        let bulk = BodyPlan.make(mode: .bulk, sex: .male, lbs: 162, bodyFat: 11, tdee: 2600, trainingYears: 2)
        XCTAssertGreaterThan(bulk.targetWeight, 162)
        XCTAssertGreaterThan(bulk.calories, 2600)
        XCTAssertGreaterThan(bulk.leanChange, 0)
        let cut = BodyPlan.make(mode: .cut, sex: .male, lbs: 200, bodyFat: 20, tdee: 2800, trainingYears: 2)
        XCTAssertLessThan(cut.targetWeight, 200)
        XCTAssertLessThan(cut.calories, 2800)
        XCTAssertEqual(cut.protein, 200)
        // Gaining faster than planned lowers calories.
        let fast = BodyPlan.make(mode: .bulk, sex: .male, lbs: 162, bodyFat: 11, tdee: 2600, trainingYears: 2, actualRate: 1.5)
        XCTAssertLessThan(fast.calories, bulk.calories)
    }

    func testPhysique() {
        let notes = Physique.review(best: ["Barbell Row": 190, "Overhead Press": 90], bodyweight: 162, years: 2, sex: .male,
                                    shoulderToWaist: 1.41, sets: ["Shoulders": 6, "Back": 12], targetSets: 12)
        XCTAssertEqual(notes.first { $0.muscle == "Back" }?.level, .strong)
        XCTAssertEqual(notes.first { $0.muscle == "Shoulders" }?.level, .behind)
        XCTAssertEqual(notes.first { $0.muscle == "Quads" }?.level, .unknown)
    }
}

final class DuoLogicTests: XCTestCase {
    func testRepCounterCountsFullSwingsOnTheMovingJoint() {
        var c = RepCounter()
        // Elbow goes 170 → 80 → 170 three times; knee barely moves.
        for _ in 0..<3 { for a in Array(stride(from: 170.0, through: 80, by: -10)) + Array(stride(from: 80.0, through: 170, by: 10)) { c.add(["elbow": a, "knee": 175 + a / 100]) } }
        XCTAssertEqual(c.reps, 3)
        XCTAssertEqual(c.joint, "elbow")
    }

    func testRepCounterIgnoresWobble() {
        var c = RepCounter()
        for i in 0..<60 { c.add(["elbow": 150 + Double(i % 5) * 4]) }
        XCTAssertEqual(c.reps, 0)
    }

    func testBestShotPrefersRecentWhenClose() {
        let now = Date()
        let old = BestShot.Candidate(index: 0, score: 0.80, date: now.addingTimeInterval(-10 * 86_400), starred: false)
        let close = BestShot.Candidate(index: 1, score: 0.75, date: now, starred: false)
        let worse = BestShot.Candidate(index: 2, score: 0.60, date: now, starred: false)
        XCTAssertEqual(BestShot.pick([old, close], newest: now), 1)
        XCTAssertEqual(BestShot.pick([old, worse], newest: now), 0)
        // Old bests expire after 6 weeks.
        let ancient = BestShot.Candidate(index: 3, score: 0.99, date: now.addingTimeInterval(-50 * 86_400), starred: false)
        XCTAssertEqual(BestShot.pick([ancient, worse], newest: now), 2)
        // A star wins regardless.
        let star = BestShot.Candidate(index: 4, score: 0.1, date: now.addingTimeInterval(-90 * 86_400), starred: true)
        XCTAssertEqual(BestShot.pick([old, close, star], newest: now), 4)
    }
}

final class RanksAndPlansTests: XCTestCase {
    private let day: TimeInterval = 86_400

    func testRankTiersAreWorldPercentiles() {
        XCTAssertEqual(Rank(score: 0.10).title, "Iron II")
        XCTAssertEqual(Rank(score: 0.62).title, "Gold III")
        XCTAssertEqual(Rank(score: 0.74).title, "Gold I")
        XCTAssertEqual(Rank(score: 0.995).title, "Titan")
        let r = Rank(score: 0.67) // Gold: top 40% to top 25%, divisions every 5 points
        XCTAssertEqual(r.title, "Gold II")
        XCTAssertEqual(Rank.nextScore(after: r)!, 0.70, accuracy: 0.0001)
        XCTAssertEqual(Rank(score: 0.88).topText, "Top 12%")
        XCTAssertEqual(Rank(score: 0.995).topText, "Top 0.5%")
    }

    func testAdvancedBenchIsNearTheWorldsTop() {
        // 180 lb man, 270 lb bench max = 1.5× bodyweight: about the top 1–2% of men his size.
        let ranks = Ranking.ranks(best: ["Barbell Bench Press": 270], holds: [:], bodyweight: 180, sex: .male)
        XCTAssertEqual(ranks[.chest]?.tier, .champion)
        XCTAssertNil(ranks[.legs], "no leg lifts logged")
        XCTAssertNil(Ranking.overall(ranks), "overall needs 3 groups")
        // The median man his size ranks at the 50th percentile.
        let median = Ranking.median(Ranking.bench, bodyweight: 180, sex: .male, age: 30)
        XCTAssertEqual(Ranking.percentile(median, median: median), 0.5, accuracy: 0.0001)
        XCTAssertEqual(Ranking.value(atPercentile: 0.5, median: median), median, accuracy: 0.01)
    }

    func testAgeAndBodyweightChangeTheComparison() {
        let lift = ["Barbell Bench Press": 200.0]
        let young = Ranking.ranks(best: lift, holds: [:], bodyweight: 180, sex: .male, age: 30)[.chest]!.score
        let older = Ranking.ranks(best: lift, holds: [:], bodyweight: 180, sex: .male, age: 60)[.chest]!.score
        let heavier = Ranking.ranks(best: lift, holds: [:], bodyweight: 260, sex: .male, age: 30)[.chest]!.score
        XCTAssertGreaterThan(older, young, "the same lift is rarer at 60")
        XCTAssertLessThan(heavier, young, "the same lift is more common for heavier men")
    }

    func testWomenUseLowerStandards() {
        let man = Ranking.ranks(best: ["Barbell Bench Press": 135], holds: [:], bodyweight: 150, sex: .male)[.chest]!
        let woman = Ranking.ranks(best: ["Barbell Bench Press": 135], holds: [:], bodyweight: 150, sex: .female)[.chest]!
        XCTAssertGreaterThan(woman.tier, man.tier)
    }

    func testBodyweightLiftsRankButTopOutLow() {
        let bw = 180.0
        let e1 = Ranking.e1RM(weight: Ranking.load(exercise: "Push-up", weight: 0, bodyweight: bw), reps: 30)
        let chest = Ranking.ranks(best: ["Push-up": e1], holds: [:], bodyweight: bw, sex: .male)[.chest]!
        XCTAssertLessThanOrEqual(chest.tier, .platinum)
        XCTAssertGreaterThanOrEqual(chest.tier, .bronze)
    }

    func testCoreRankFromHolds() {
        XCTAssertEqual(Ranking.ranks(best: [:], holds: ["Hollow Body Hold": 60], bodyweight: 180, sex: .male)[.core]?.tier, .champion)
        XCTAssertEqual(Ranking.ranks(best: [:], holds: ["Plank": 60], bodyweight: 180, sex: .male)[.core]?.tier, .iron)
    }

    func testBigJumpIsPendingUntilRepeated() {
        let t0 = Date(timeIntervalSince1970: 0)
        let jump = Ranking.confirmedBest([(t0, 200), (t0 + 7 * day, 205), (t0 + 14 * day, 260)])
        XCTAssertEqual(jump.best, 205)
        XCTAssertEqual(jump.pending, 260)
        let repeated = Ranking.confirmedBest([(t0, 200), (t0 + 7 * day, 260), (t0 + 10 * day, 250)])
        XCTAssertEqual(repeated.best, 250)
        XCTAssertNil(repeated.pending)
        let expired = Ranking.confirmedBest([(t0, 200), (t0 + 7 * day, 260), (t0 + 30 * day, 250)])
        XCTAssertEqual(expired.best, 200, "260 was never repeated within 2 weeks")
        XCTAssertEqual(expired.pending, 250, "250 is also a >10% jump over 200, so it waits for a repeat")
    }

    func testNewerPhotoWinsUnlessClearlyWorse() {
        let old = Date(timeIntervalSince1970: 0), new = old + 30 * day
        XCTAssertEqual(BestPhoto.pick([(old, 0.90, false), (new, 0.80, false)]), 1)
        XCTAssertEqual(BestPhoto.pick([(old, 0.90, false), (new, 0.50, false)]), 0)
        XCTAssertEqual(BestPhoto.pick([(old, 0.10, true), (new, 0.95, false)]), 0, "your star wins")
        XCTAssertNil(BestPhoto.pick([]))
    }

    func testProgressionLadder() {
        XCTAssertEqual(Progressions.easier(than: "Push-up"), "Knee Push-up")
        XCTAssertEqual(Progressions.harder(than: "Knee Push-up"), "Push-up")
        XCTAssertNil(Progressions.easier(than: "Wall Push-up"))
        XCTAssertTrue(Progressions.readyToMoveUp(lastTwoSessions: [[12, 12, 12], [12, 13, 12]], topOfRange: 12))
        XCTAssertFalse(Progressions.readyToMoveUp(lastTwoSessions: [[12, 10, 12], [12, 12, 12]], topOfRange: 12))
        // Every ladder name is a real exercise.
        let names = Set((Seed.library + Seed.more).map(\.0))
        for name in Progressions.ladders.flatMap({ $0 }) { XCTAssertTrue(names.contains(name), name) }
        for name in Splits.Kind.allCases.flatMap(Splits.slots).flatMap({ $0 }) { XCTAssertTrue(names.contains(name), name) }
    }

    func testSplitBuilderFitsGymAndLength() {
        let all = Dictionary((Seed.library + Seed.more).map { ($0.0, $0.2) }, uniquingKeysWith: { a, _ in a })
        let compound = Set((Seed.library + Seed.more).filter(\.4).map(\.0))
        let push = Splits.build(.push, length: .normal, bodyweightOnly: false, available: all, compound: compound)
        XCTAssertEqual(push.count, 5)
        XCTAssertEqual(push.first?.0, "Barbell Bench Press")
        let short = Splits.build(.push, length: .short, bodyweightOnly: false, available: all, compound: compound)
        XCTAssertEqual(short.count, 4)
        let bw = Splits.build(.push, length: .normal, bodyweightOnly: true, available: all, compound: compound)
        XCTAssertEqual(bw.first?.0, "Push-up")
        XCTAssertTrue(bw.allSatisfy { Splits.bodyweightEquipment.contains(all[$0.0] ?? "x") })
        XCTAssertEqual(Set(push.map(\.0)).count, push.count, "no duplicates")
    }

    func testPlanShareRoundTripAndRejectsJunk() {
        let p = PlanShare.Payload(name: "Leg Day", from: "Jordan", items: [.init(exercise: "Back Squat", sets: 3), .init(exercise: "Leg Press", sets: 99)])
        let url = PlanShare.url(p)!
        let back = PlanShare.parse(url)!
        XCTAssertEqual(back.name, "Leg Day")
        XCTAssertEqual(back.items.last?.sets, 10, "sets are clamped")
        XCTAssertNil(PlanShare.parse(URL(string: "spotter://workout?d=not-base64!!")!))
        XCTAssertNil(PlanShare.parse(URL(string: "https://example.com/workout?d=abc")!))
    }

    func testStreakFreezeForgivesOneMissedWeek() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 10))!
        // Trained the last 2 weeks, missed one, trained the 5 weeks before that.
        let weeksAgo = [0, 1, 3, 4, 5, 6, 7].map { cal.date(byAdding: .weekOfYear, value: -$0, to: now)! }
        XCTAssertEqual(Streak.weeks(weeksAgo, now: now, calendar: cal), 2)
        XCTAssertEqual(Streak.weeks(weeksAgo, now: now, calendar: cal, freezes: true), 2, "a freeze needs 4 straight weeks first")
        let longer = [0, 1, 2, 3, 5, 6].map { cal.date(byAdding: .weekOfYear, value: -$0, to: now)! }
        XCTAssertEqual(Streak.weeks(longer, now: now, calendar: cal, freezes: true), 6)
        let twoMissed = [0, 1, 2, 3, 6].map { cal.date(byAdding: .weekOfYear, value: -$0, to: now)! }
        XCTAssertEqual(Streak.weeks(twoMissed, now: now, calendar: cal, freezes: true), 4)
    }
}

final class PoseFixTests: XCTestCase {
    private func front(_ extra: [String: PoseScore.Joint]) -> [String: PoseScore.Joint] {
        ["head_joint": (0.5, 0.82, 0.9), "left_eye_joint": (0.48, 0.84, 0.9),
         "left_shoulder_1_joint": (0.32, 0.66, 0.9), "right_shoulder_1_joint": (0.68, 0.66, 0.9),
         "left_upLeg_joint": (0.42, 0.22, 0.6), "right_upLeg_joint": (0.58, 0.22, 0.6)].merging(extra) { $1 }
    }

    func testLatSpreadNeedsBentElbows() {
        let spread = PoseScore.read(front(["left_forearm_joint": (0.20, 0.45, 0.9), "right_forearm_joint": (0.80, 0.45, 0.9),
                                           "left_hand_joint": (0.34, 0.24, 0.9), "right_hand_joint": (0.66, 0.24, 0.9)]))
        XCTAssertEqual(spread?.label, "front-spread")
        let armsOut = PoseScore.read(front(["left_forearm_joint": (0.22, 0.45, 0.9), "right_forearm_joint": (0.78, 0.45, 0.9),
                                            "left_hand_joint": (0.16, 0.25, 0.9), "right_hand_joint": (0.84, 0.25, 0.9)]))
        XCTAssertNotEqual(armsOut?.label, "front-spread", "straight arms held out is not a lat spread")
    }

    private func side(face: Double) -> [String: PoseScore.Joint] {
        ["head_joint": (0.45, 0.84, face), "left_shoulder_1_joint": (0.50, 0.66, 0.9), "right_shoulder_1_joint": (0.56, 0.66, 0.6),
         "right_forearm_joint": (0.62, 0.52, 0.9), "right_hand_joint": (0.52, 0.58, 0.9), "right_upLeg_joint": (0.52, 0.22, 0.6)]
    }

    func testSideChestNeedsChestTowardCamera() {
        XCTAssertEqual(PoseScore.read(side(face: 0.9))?.label, "side-chest")
        XCTAssertEqual(PoseScore.read(side(face: 0.1))?.label, "side-other", "turned away: the chest doesn't show")
    }
}

final class VictoryPoseTests: XCTestCase {
    // Facing away: shoulders and hips seen, no face.
    private func back(_ arms: [String: PoseScore.Joint]) -> [String: PoseScore.Joint] {
        ["left_shoulder_1_joint": (0.32, 0.66, 0.9), "right_shoulder_1_joint": (0.68, 0.66, 0.9),
         "left_upLeg_joint": (0.42, 0.22, 0.6), "right_upLeg_joint": (0.58, 0.22, 0.6)].merging(arms) { $1 }
    }

    func testBackVictoryIsNotBackDoubleBiceps() {
        let victory = PoseScore.read(back(["left_forearm_joint": (0.22, 0.85, 0.9), "right_forearm_joint": (0.78, 0.85, 0.9),
                                           "left_hand_joint": (0.14, 0.97, 0.9), "right_hand_joint": (0.86, 0.97, 0.9)]))
        XCTAssertEqual(victory?.label, "back-victory")
        let double = PoseScore.read(back(["left_forearm_joint": (0.18, 0.68, 0.9), "right_forearm_joint": (0.82, 0.68, 0.9),
                                          "left_hand_joint": (0.20, 0.90, 0.9), "right_hand_joint": (0.80, 0.90, 0.9)]))
        XCTAssertEqual(double?.label, "back-double")
    }

    func testBackLatSpread() {
        let spread = PoseScore.read(back(["left_forearm_joint": (0.20, 0.45, 0.9), "right_forearm_joint": (0.80, 0.45, 0.9),
                                          "left_hand_joint": (0.34, 0.24, 0.9), "right_hand_joint": (0.66, 0.24, 0.9)]))
        XCTAssertEqual(spread?.label, "back-spread")
    }
}

final class MainLiftRankTests: XCTestCase {
    func testMachineDoesNotBeatARealBench() {
        // Big machine numbers, modest bench: the bench decides.
        let both = Ranking.ranks(best: ["Barbell Bench Press": 185, "Machine Chest Press": 400], holds: [:], bodyweight: 180, sex: .male)[.chest]!
        let benchOnly = Ranking.ranks(best: ["Barbell Bench Press": 185], holds: [:], bodyweight: 180, sex: .male)[.chest]!
        XCTAssertEqual(both.score, benchOnly.score, accuracy: 0.0001)
        // No bench logged: the machine still ranks you.
        XCTAssertNotNil(Ranking.ranks(best: ["Machine Chest Press": 200], holds: [:], bodyweight: 180, sex: .male)[.chest])
    }
}

final class ExerciseSearchTests: XCTestCase {
    func testShorthand() {
        XCTAssertTrue(ExerciseSearch.matches("Romanian Deadlift", "RDL"))
        XCTAssertTrue(ExerciseSearch.matches("Overhead Press", "ohp"))
        XCTAssertTrue(ExerciseSearch.matches("Incline Dumbbell Press", "IDP"))
        XCTAssertTrue(ExerciseSearch.matches("Incline Dumbbell Press", "db incline"))
        XCTAssertTrue(ExerciseSearch.matches("Bulgarian Split Squat", "bss"))
        XCTAssertFalse(ExerciseSearch.matches("Leg Extension", "RDL"))
        XCTAssertTrue(ExerciseSearch.matches("Leg Extension", ""))
    }
}

final class Round4Tests: XCTestCase {
    func testVoiceCommands() {
        XCTAssertEqual(VoiceCommand.parse("set done"), .log(reps: nil, weight: nil))
        XCTAssertEqual(VoiceCommand.parse("10 reps"), .log(reps: 10, weight: nil))
        XCTAssertEqual(VoiceCommand.parse("ten reps"), .log(reps: 10, weight: nil))
        XCTAssertEqual(VoiceCommand.parse("8 at 185"), .log(reps: 8, weight: 185))
        XCTAssertEqual(VoiceCommand.parse("eight reps at one eighty five"), .log(reps: 8, weight: 185))
        XCTAssertEqual(VoiceCommand.parse("two twenty five for 5"), .log(reps: 5, weight: 225))
        XCTAssertEqual(VoiceCommand.parse("6 reps for 135"), .log(reps: 6, weight: 135))
        XCTAssertEqual(VoiceCommand.parse("twelve reps with twenty five"), .log(reps: 12, weight: 25))
        XCTAssertEqual(VoiceCommand.parse("skip rest"), .skipRest)
        XCTAssertEqual(VoiceCommand.parse("add a set"), .addSet)
        XCTAssertEqual(VoiceCommand.parse("undo"), .undo)
        XCTAssertNil(VoiceCommand.parse("what's up man"))
    }

    func testLiftingSince() {
        let cal = Calendar.current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 13))!
        let start = LiftingSince.start(month: 8, year: 2023, firstWorkout: cal.date(from: DateComponents(year: 2025, month: 10, day: 1)), now: now)!
        XCTAssertEqual(LiftingSince.text(from: start, to: now), "3 yr 4 mo")
        // A first workout before your guess wins.
        let early = cal.date(from: DateComponents(year: 2022, month: 1, day: 1))!
        XCTAssertEqual(LiftingSince.start(month: 8, year: 2023, firstWorkout: early, now: now), early)
        XCTAssertNil(LiftingSince.start(month: 0, year: 0, firstWorkout: nil, now: now))
        XCTAssertEqual(LiftingSince.text(from: now.addingTimeInterval(-3 * 86_400), to: now), "3 days")
    }

    func testBodyweight() {
        XCTAssertTrue(Bodyweight.check("Pull-up", equipment: "Pull-up bar"))
        XCTAssertTrue(Bodyweight.check("Plank", equipment: ""))
        XCTAssertFalse(Bodyweight.check("Barbell Bench Press", equipment: "Barbell"))
        XCTAssertEqual(Bodyweight.label(0, bodyweight: true), "BW")
        XCTAssertEqual(Bodyweight.label(25, bodyweight: true), "BW + 25")
        XCTAssertEqual(Bodyweight.label(185, bodyweight: false), "185")
    }

    func testPoseCoach() {
        func read(_ pts: [String: [Double]], label: String = "front-other") -> PoseRead {
            PoseRead(label: label, tags: [], flex: 0.5, quality: 0.9, framing: 0.9, rejected: nil, points: pts)
        }
        // Front double biceps with elbows hanging low → raise them.
        let low = read(["left_shoulder_1_joint": [0.4, 0.7], "right_shoulder_1_joint": [0.6, 0.7], "left_upLeg_joint": [0.45, 0.4],
                        "right_upLeg_joint": [0.55, 0.4], "left_forearm_joint": [0.3, 0.55], "right_forearm_joint": [0.7, 0.55],
                        "left_hand_joint": [0.3, 0.75], "right_hand_joint": [0.7, 0.75], "head_joint": [0.5, 0.82]])
        XCTAssertEqual(PoseCoach.fix(target: "front-double", read: low), "Raise your elbows up to shoulder height")
        let good = read(["left_shoulder_1_joint": [0.4, 0.7], "right_shoulder_1_joint": [0.6, 0.7], "left_upLeg_joint": [0.45, 0.4],
                         "right_upLeg_joint": [0.55, 0.4], "left_forearm_joint": [0.25, 0.7], "right_forearm_joint": [0.75, 0.7],
                         "left_hand_joint": [0.27, 0.85], "right_hand_joint": [0.73, 0.85], "head_joint": [0.5, 0.82]], label: "front-double")
        XCTAssertNil(PoseCoach.fix(target: "front-double", read: good))
        XCTAssertNotNil(PoseCoach.fix(target: "front", read: nil))
    }

    func testQuickAdd() {
        let lib = [("Cable Fly", "Chest"), ("Pec Deck", "Chest"), ("Leg Press", "Quads"), ("Barbell Bench Press", "Chest")]
        let out = QuickAdd.suggest(workoutMuscles: ["Chest"], inWorkout: ["Barbell Bench Press"], liked: ["Pec Deck"],
                                   recent: ["Leg Press", "Cable Fly"], library: lib.map { (name: $0.0, muscle: $0.1) })
        XCTAssertEqual(out.first, "Cable Fly")   // recent and same muscle
        XCTAssertFalse(out.contains("Barbell Bench Press"))
        XCTAssertTrue(out.contains("Leg Press"))
    }

    @MainActor func testBodyMap() {
        XCTAssertNotNil(BodyShapes.paths[.front]?["chest"])
        XCTAssertNotNil(BodyShapes.paths[.back]?["hamstring"])
        XCTAssertEqual(MuscleMap.side(for: ["Hamstrings", "Glutes"]), .back)
        XCTAssertEqual(MuscleMap.side(for: ["Chest"]), .front)
        XCTAssertEqual(MuscleMap.heat(["Core": 0.5])["abs"], 0.5)
        XCTAssertEqual(MuscleMap.muscle(for: "quadriceps"), "Quads")
        XCTAssertNotNil(ExerciseMedia.of("Romanian Deadlift"))
        let p = BodyShapes.parse("M 0 0 L 10 0 Q 10 10 0 10 C 0 5 0 5 0 0 Z")
        XCTAssertEqual(p.boundingRect.width, 10, accuracy: 0.01)
    }
}

final class Round5Tests: XCTestCase {
    func testSkinAcrossTones() {
        XCTAssertTrue(PhotoCheck.isSkin(224, 172, 140))   // light
        XCTAssertTrue(PhotoCheck.isSkin(110, 70, 50))     // dark
        XCTAssertFalse(PhotoCheck.isSkin(40, 60, 150))    // blue shirt
        XCTAssertFalse(PhotoCheck.isSkin(128, 128, 128))  // grey
    }

    func testCoveredLegsLoseLegTags() {
        let jeans = PhotoCheck.Skin(torso: 0.6, arms: 0.7, thighs: 0.05, shins: 0.0)
        XCTAssertEqual(PhotoCheck.tags(["Front", "Chest", "Quads", "Calves"], skin: jeans), ["Front", "Chest"])
        XCTAssertTrue(PhotoCheck.showsPhysique(jeans))
        let workShirt = PhotoCheck.Skin(torso: 0.02, arms: 0.1, thighs: 0, shins: 0)
        XCTAssertFalse(PhotoCheck.showsPhysique(workShirt))
    }

    func testStrangerFaces() {
        XCTAssertFalse(PhotoCheck.isSomeoneElse(nearest: 2, refSpread: 0.3, refCount: 2))   // too few of your faces yet
        XCTAssertTrue(PhotoCheck.isSomeoneElse(nearest: 0.9, refSpread: 0.3, refCount: 5))
        XCTAssertFalse(PhotoCheck.isSomeoneElse(nearest: 0.4, refSpread: 0.3, refCount: 5))
    }

    func testRankDetailUsesRealLift() {
        let d = Ranking.detail(Ranking.bench, best: ["Machine Chest Press": 300, "Barbell Bench Press": 200], bodyweight: 180, sex: .male)
        XCTAssertEqual(d?.exercise, "Barbell Bench Press")
        XCTAssertEqual(d?.equivalent, 200)
        XCTAssertTrue(d.map { $0.percentile > 0 && $0.percentile < 1 } ?? false)
    }
}

final class Round6Tests: XCTestCase {
    func testNextWorkoutPicksMostRested() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ago(_ d: Double) -> Date { now.addingTimeInterval(-d * 86_400) }
        let plans: [(name: String, muscles: Set<String>)] = [("Push", ["Chest", "Shoulders", "Triceps"]), ("Pull", ["Back", "Biceps"]), ("Legs", ["Quads", "Hamstrings"])]
        // Legs Wed, push Thu, pull Sat → legs next, even though rotation after Pull says Push… (rotation is Legs here too)
        let last = ["Quads": ago(4), "Hamstrings": ago(4), "Chest": ago(3), "Shoulders": ago(3), "Triceps": ago(3), "Back": ago(1), "Biceps": ago(1)]
        XCTAssertEqual(NextWorkout.pick(plans, last: last, rotationAfter: "Pull", now: now), "Legs")
        // Rotation would say Push after Legs, but push muscles were hit yesterday.
        let last2 = ["Quads": ago(2), "Hamstrings": ago(2), "Chest": ago(1), "Shoulders": ago(1), "Triceps": ago(1), "Back": ago(3), "Biceps": ago(3)]
        XCTAssertEqual(NextWorkout.pick(plans, last: last2, rotationAfter: "Legs", now: now), "Pull")
    }

    func testEasierOption() {
        let all: [Easier.Option] = [("Barbell Bench Press", "Chest", "bench", "Barbell"), ("Dumbbell Bench Press", "Chest", "bench", "Dumbbells"),
                                    ("Machine Chest Press", "Chest", "bench", "Chest press"), ("Cable Fly", "Chest", "fly", "Cables")]
        XCTAssertEqual(Easier.pick(all[0], from: all, has: { _ in true }), "Dumbbell Bench Press")
        XCTAssertEqual(Easier.pick(all[0], from: all, has: { $0 != "Dumbbells" }), "Machine Chest Press")
        XCTAssertNil(Easier.pick(all[2], from: all, has: { _ in true }))
    }

    func testPlanetFitnessHasNoBarbell() {
        XCTAssertFalse(Equipment.preset(forGym: "PF Danvers")?.contains("Barbell") ?? true)
        XCTAssertNil(Equipment.preset(forGym: "Gold's Gym"))
    }

    func testFormCues() {
        var squat = FormCoach.Rep(); squat.minKnee = 130; squat.range = 70
        XCTAssertEqual(FormCoach.cue(pattern: "squat", rep: squat), "Go deeper: hips down to knee height")
        var good = FormCoach.Rep(); good.minKnee = 85; good.minKneeGap = 1.0; good.range = 90
        XCTAssertNil(FormCoach.cue(pattern: "squat", rep: good))
        var curl = FormCoach.Rep(); curl.maxElbowDrift = 0.8; curl.maxElbow = 170; curl.range = 100
        XCTAssertEqual(FormCoach.cue(pattern: "curl", rep: curl), "Pin your elbows to your sides")
        var pull = FormCoach.Rep(); pull.maxChinOverHands = -0.3; pull.maxElbow = 170; pull.range = 90
        XCTAssertEqual(FormCoach.cue(pattern: "pull", rep: pull), "Pull until your chin clears the bar")
    }

    func testStrangerUsesNotMeFaces() {
        XCTAssertTrue(PhotoCheck.isStranger(toMine: 0.5, toOthers: 0.2, spread: 0.4, mineCount: 5))
        XCTAssertFalse(PhotoCheck.isStranger(toMine: 0.3, toOthers: 0.6, spread: 0.4, mineCount: 5))
    }
}

final class Round7Tests: XCTestCase {
    private func pts(armsUp: Bool, back: Bool = false) -> [String: [Double]] {
        var p: [String: [Double]] = ["left_shoulder_1_joint": [0.4, 0.7], "right_shoulder_1_joint": [0.6, 0.7],
                                     "left_upLeg_joint": [0.45, 0.4], "right_upLeg_joint": [0.55, 0.4],
                                     "left_forearm_joint": [0.28, armsUp ? 0.72 : 0.55], "right_forearm_joint": [0.72, armsUp ? 0.72 : 0.55],
                                     "left_hand_joint": [0.3, armsUp ? 0.86 : 0.42], "right_hand_joint": [0.7, armsUp ? 0.86 : 0.42]]
        if !back { p["head_joint"] = [0.5, 0.82]; p["left_eye_joint"] = [0.48, 0.84]; p["right_eye_joint"] = [0.52, 0.84] }
        return p
    }

    func testLearnsPoseFromCorrections() {
        let ex = [(features: PoseKNN.features(pts(armsUp: true, back: true)), pose: "back-double"),
                  (features: PoseKNN.features(pts(armsUp: false)), pose: "front")]
        // A back shot with arms up (no face) matches your back-double example, not the front one.
        XCTAssertEqual(PoseKNN.classify(PoseKNN.features(pts(armsUp: true, back: true)), examples: ex), "back-double")
        XCTAssertEqual(PoseKNN.classify(PoseKNN.features(pts(armsUp: false)), examples: ex), "front")
        XCTAssertNil(PoseKNN.classify([], examples: ex))
        // Facing the other way is far apart even with the same arms; so are different arm positions.
        XCTAssertGreaterThan(PoseKNN.distance(PoseKNN.features(pts(armsUp: true)), PoseKNN.features(pts(armsUp: true, back: true))), 0.45)
        XCTAssertGreaterThan(PoseKNN.distance(PoseKNN.features(pts(armsUp: true)), PoseKNN.features(pts(armsUp: false))), 0.3)
    }

    func testPoseTagsKeepPantsRule() {
        let p = PhysiquePose.named("front")!
        XCTAssertFalse(PoseKNN.tags(for: p, keepingLegsFrom: ["Front", "Chest"]).contains("Quads"))
    }
}
