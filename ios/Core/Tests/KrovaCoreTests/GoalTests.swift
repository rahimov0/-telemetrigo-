import XCTest
@testable import KrovaCore

final class GoalTests: XCTestCase {
    var cal: Calendar { var c = Calendar(identifier: .iso8601); c.timeZone = TimeZone(identifier: "Europe/Istanbul")!; return c }
    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    func run(_ d: Date, km: Double, min: Double = 30, kind: ActivityKind = .run, gain: Double = 0) -> GoalActivity {
        GoalActivity(start: d, kind: kind, distance: km * 1000, moving: min * 60, gain: gain, kcal: km * 60)
    }

    func testWeekStartsMondayAndSums() {
        // 2026-12-02 Çarşamba; hafta 2026-11-30 Pzt – 2026-12-07 Pzt
        let g = Goal(metric: .distance, period: .week, target: 30_000, group: .sport)
        let acts = [run(date(2026, 11, 29), km: 9),          // önceki hafta (Pazar)
                    run(date(2026, 11, 30, 7), km: 5),
                    run(date(2026, 12, 2), km: 6),
                    run(date(2026, 12, 6, 23), km: 4)]       // Pazar gece: hâlâ bu hafta
        let p = GoalEngine.progress(g, acts, ref: date(2026, 12, 2), now: date(2026, 12, 2, 18), calendar: cal)
        XCTAssertEqual(p.value, 15_000, accuracy: 0.001)
        XCTAssertEqual(p.percent, 50)
        XCTAssertEqual(p.fraction, 0.5, accuracy: 0.0001)
        XCTAssertFalse(p.done)
        XCTAssertEqual(p.daysLeft, 5)                         // Çar, Per, Cum, Cmt, Paz
        XCTAssertEqual(p.perDayNeeded ?? 0, 3_000, accuracy: 0.001)
    }
    func testGroupAndKindFilter() {
        let acts = [run(date(2026, 12, 2), km: 5, kind: .run), run(date(2026, 12, 2), km: 20, kind: .car), run(date(2026, 12, 2), km: 7, kind: .bike)]
        let sport = Goal(metric: .distance, period: .day, target: 10_000, group: .sport)
        let onlyRun = Goal(metric: .distance, period: .day, target: 10_000, group: .sport, kind: .run)
        let drive = Goal(metric: .distance, period: .day, target: 10_000, group: .drive)
        XCTAssertEqual(GoalEngine.progress(sport, acts, ref: date(2026, 12, 2), now: date(2026, 12, 2), calendar: cal).value, 12_000, accuracy: 0.001)
        XCTAssertEqual(GoalEngine.progress(onlyRun, acts, ref: date(2026, 12, 2), now: date(2026, 12, 2), calendar: cal).value, 5_000, accuracy: 0.001)
        XCTAssertEqual(GoalEngine.progress(drive, acts, ref: date(2026, 12, 2), now: date(2026, 12, 2), calendar: cal).value, 20_000, accuracy: 0.001)
    }
    func testMetrics() {
        let acts = [run(date(2026, 12, 2), km: 5, min: 25, gain: 40), run(date(2026, 12, 2, 18), km: 3, min: 20, gain: 10)]
        func v(_ m: GoalMetric) -> Double { GoalEngine.progress(Goal(metric: m, period: .day, target: 1, group: .sport), acts, ref: date(2026, 12, 2), now: date(2026, 12, 2, 20), calendar: cal).value }
        XCTAssertEqual(v(.distance), 8_000, accuracy: 0.001)
        XCTAssertEqual(v(.time), 2_700, accuracy: 0.001)
        XCTAssertEqual(v(.count), 2)
        XCTAssertEqual(v(.elevation), 50, accuracy: 0.001)
        XCTAssertEqual(v(.calories), 480, accuracy: 0.001)
    }
    func testDoneAndOver100() {
        let g = Goal(metric: .distance, period: .day, target: 5_000, group: .sport)
        let p = GoalEngine.progress(g, [run(date(2026, 12, 2), km: 7.5)], ref: date(2026, 12, 2), now: date(2026, 12, 2, 20), calendar: cal)
        XCTAssertTrue(p.done); XCTAssertEqual(p.percent, 150); XCTAssertEqual(p.fraction, 1)
        XCTAssertNil(p.perDayNeeded); XCTAssertNil(p.pace)
    }
    func testPastPeriodIsFinished() {
        let g = Goal(metric: .distance, period: .week, target: 30_000, group: .sport)
        let p = GoalEngine.progress(g, [run(date(2026, 11, 25), km: 12)], ref: date(2026, 11, 25), now: date(2026, 12, 2), calendar: cal)
        XCTAssertTrue(p.finished); XCTAssertEqual(p.daysLeft, 0); XCTAssertNil(p.pace); XCTAssertNil(p.expected); XCTAssertNil(p.perDayNeeded)
        XCTAssertEqual(p.percent, 40)
    }
    func testPace() {
        let g = Goal(metric: .distance, period: .week, target: 70_000, group: .sport)
        // Çarşamba 12:00 → haftanın 2.5/7'si geçti, beklenen 25 km
        let now = date(2026, 12, 2, 12)
        func pace(_ km: Double) -> GoalPace? { GoalEngine.progress(g, [run(date(2026, 12, 1), km: km)], ref: now, now: now, calendar: cal).pace }
        XCTAssertEqual(pace(30), .ahead)
        XCTAssertEqual(pace(24), .onTrack)
        XCTAssertEqual(pace(10), .behind)
        XCTAssertNil(GoalEngine.progress(Goal(metric: .distance, period: .day, target: 5000, group: .sport), [], ref: now, now: now, calendar: cal).pace)
    }
    func testMonthAndYearIntervals() {
        let m = GoalEngine.interval(.month, containing: date(2026, 2, 14), calendar: cal)
        XCTAssertEqual(cal.dateComponents([.day], from: m.start, to: m.end).day, 28)
        let y = GoalEngine.interval(.year, containing: date(2026, 6, 1), calendar: cal)
        XCTAssertEqual(cal.dateComponents([.day], from: y.start, to: y.end).day, 365)
    }
    func testSuggestionWeekly() {
        let now = date(2026, 12, 2)
        // son 4 hafta: 20, 20, 20, 20 km → ort 20 → ×1.1 = 22 km
        let acts = [run(date(2026, 11, 25), km: 20), run(date(2026, 11, 18), km: 20), run(date(2026, 11, 11), km: 20), run(date(2026, 11, 4), km: 20)]
        let s = GoalEngine.suggestion(metric: .distance, period: .week, group: .sport, kind: nil, acts: acts, now: now, calendar: cal)
        XCTAssertEqual(s ?? 0, 22_000, accuracy: 0.001)
    }
    func testSuggestionNeedsData() {
        XCTAssertNil(GoalEngine.suggestion(metric: .distance, period: .week, group: .sport, kind: nil, acts: [], now: date(2026, 12, 2), calendar: cal))
        // yalnızca içinde bulunulan haftadaki kayıt öneriyi doğurmaz
        XCTAssertNil(GoalEngine.suggestion(metric: .distance, period: .week, group: .sport, kind: nil, acts: [run(date(2026, 12, 1), km: 10)], now: date(2026, 12, 2), calendar: cal))
    }
    func testSuggestionDaily() {
        let acts = [run(date(2026, 11, 28), km: 4), run(date(2026, 11, 30), km: 6)]
        let s = GoalEngine.suggestion(metric: .distance, period: .day, group: .sport, kind: nil, acts: acts, now: date(2026, 12, 2), calendar: cal)
        XCTAssertEqual(s ?? 0, 6_000, accuracy: 0.001)      // ort 5 km ×1.1 = 5.5 → 6
    }
    func testNiceRounding() {
        XCTAssertEqual(GoalEngine.nice(0.2, metric: .distance), 1_000)
        XCTAssertEqual(GoalEngine.nice(12_400, metric: .distance), 12_000)
        XCTAssertEqual(GoalEngine.nice(61_000, metric: .distance), 60_000)
        XCTAssertEqual(GoalEngine.nice(1_000, metric: .time), 900)
        XCTAssertEqual(GoalEngine.nice(2.4, metric: .count), 2)
    }
    func testSameScope() {
        let a = Goal(metric: .distance, period: .week, target: 1, group: .sport)
        var b = a; b.id = "x"; b.target = 99
        XCTAssertTrue(a.sameScope(as: b))
        b.kind = .run
        XCTAssertFalse(a.sameScope(as: b))
    }
    func testCodableRoundTrip() throws {
        let g = Goal(metric: .elevation, period: .month, target: 500, group: .sport, kind: .hike)
        let d = try JSONEncoder().encode([g])
        XCTAssertEqual(try JSONDecoder().decode([Goal].self, from: d), [g])
    }

    func testHealthTopUpAddsOnlyUnrecordedDistance() {
        let cal = GoalEngine.calendar
        let day = cal.startOfDay(for: Date())
        let rec = [GoalActivity(start: day.addingTimeInterval(3600), kind: .walk, distance: 1000, moving: 600)]
        // Sağlık 1,8 km: 0,8 km kayıtsız
        let t = GoalEngine.healthTopUp(acts: rec, healthDaily: [day: 1800])
        XCTAssertEqual(t.count, 1); XCTAssertEqual(t[0].distance, 800, accuracy: 0.1); XCTAssertTrue(t[0].fromHealth)
        // Sağlık kayıttan az ya da eşit: çift sayılmaz
        XCTAssertTrue(GoalEngine.healthTopUp(acts: rec, healthDaily: [day: 1000]).isEmpty)
        // Hedef hesabı: mesafe artar, sayı artmaz
        let g = Goal(metric: .distance, period: .day, target: 2000, group: .sport)
        XCTAssertEqual(GoalEngine.progress(g, rec + t, ref: day).value, 1800, accuracy: 0.1)
        let c = Goal(metric: .count, period: .day, target: 1, group: .sport)
        XCTAssertEqual(GoalEngine.progress(c, rec + t, ref: day).value, 1)
        // Hiç kayıt yok, yalnızca Sağlık yürüyüşü
        XCTAssertEqual(GoalEngine.progress(g, GoalEngine.healthTopUp(acts: [], healthDaily: [day: 1500]), ref: day).value, 1500, accuracy: 0.1)
    }
}
