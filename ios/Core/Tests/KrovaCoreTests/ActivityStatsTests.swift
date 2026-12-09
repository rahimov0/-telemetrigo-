import XCTest
@testable import KrovaCore

final class ActivityStatsTests: XCTestCase {
    /// Kuzeye düz çizgi: `speeds[i]` saniyelik hız (m/s); yükseklik mesafeyle doğrusal artar (`climb` m / km)
    func track(_ speeds: [Double], climb: Double = 0, withAlt: Bool = true) -> [TrackSample] {
        var out: [TrackSample] = [], dist = 0.0
        for (i, v) in speeds.enumerated() {
            dist += v
            out.append(TrackSample(t: Double(i), lat: 41 + dist / 111_195, lon: 29, alt: withAlt ? dist / 1000 * climb : nil, speed: v))
        }
        return out
    }

    func testSplitsSumToTotalsAndMatchAveragePace() {
        let s = track(Array(repeating: 2.0, count: 1200))           // ~2400 m, 1200 sn
        // Uygulamanın ölçtüğü toplamlar ham değerden biraz farklı: bölümler bunlara eşitlenmeli
        let st = ActivityStats.compute(s, totalDistance: 2300, movingTime: 1500, totalGain: 0, unit: 1000, stopSpeed: 0.5)
        XCTAssertEqual(st.splits.count, 3)
        XCTAssertEqual(st.splits.filter(\.full).count, 2)
        XCTAssertEqual(st.splits.map(\.length).reduce(0, +), 2300, accuracy: 5)
        XCTAssertEqual(st.splits.map(\.time).reduce(0, +), 1500, accuracy: 3)
        // Sabit hız: her bölümün temposu ortalama tempoya eşit
        let avg = 1500.0 / 2300
        for r in st.splits { XCTAssertEqual(r.time / r.length, avg, accuracy: 0.01) }
    }

    func testMilesUseMileLength() {
        let s = track(Array(repeating: 3.0, count: 1200))            // ~3600 m
        let st = ActivityStats.compute(s, totalDistance: 3600, movingTime: 1200, totalGain: 0, unit: 1609.344, stopSpeed: 0.5)
        XCTAssertEqual(st.splits.filter(\.full).count, 2)
        XCTAssertEqual(st.splits[0].length, 1609.344, accuracy: 0.01)
    }

    func testFastestSplitIsFullAndFastest() {
        // 1. km yavaş (1,5 m/s), 2. km hızlı (2,5 m/s), sonra kısa ve çok hızlı bir kalan
        let s = track(Array(repeating: 1.5, count: 667) + Array(repeating: 2.5, count: 400) + Array(repeating: 4.0, count: 30))
        let st = ActivityStats.compute(s, totalDistance: 0, movingTime: 0, totalGain: 0, unit: 1000, stopSpeed: 0.5)
        XCTAssertEqual(st.fastest?.id, 2)            // kalan eksik bölüm daha hızlı olsa da sayılmaz
        XCTAssertEqual(st.splits.last?.full, false)
    }

    func testSplitGainsSumToTotalGainAndDescentFollows() {
        let s = track(Array(repeating: 2.0, count: 1200), climb: 10)  // 2,4 km'de ~24 m net yükselme
        let st = ActivityStats.compute(s, totalDistance: 2400, movingTime: 1200, totalGain: 35, unit: 1000, stopSpeed: 0.5)
        let sum = st.splits.compactMap(\.gain).reduce(0, +)
        XCTAssertEqual(sum, 35, accuracy: 0.5)
        XCTAssertNotNil(st.descent)
        XCTAssertEqual(st.descent!, 35 - 24, accuracy: 2)            // yükseliş − iniş = net değişim
        XCTAssertNotNil(st.minAlt); XCTAssertNotNil(st.maxAlt)
        XCTAssertLessThan(st.minAlt!, st.maxAlt!)
        XCTAssertFalse(st.profile.isEmpty)
        XCTAssertLessThanOrEqual(st.profile.count, 302)
    }

    func testNoAltitudeGivesNilGainAndEmptyProfile() {
        let s = track(Array(repeating: 2.0, count: 600), withAlt: false)
        let st = ActivityStats.compute(s, totalDistance: 1200, movingTime: 600, totalGain: 0, unit: 1000, stopSpeed: 0.5)
        XCTAssertNil(st.splits.first?.gain)
        XCTAssertNil(st.descent)
        XCTAssertTrue(st.profile.isEmpty)
    }

    func testStandingStillAddsTimeNotDistance() {
        let s = track(Array(repeating: 2.0, count: 300) + Array(repeating: 0.1, count: 100) + Array(repeating: 2.0, count: 300))
        let st = ActivityStats.compute(s, totalDistance: 0, movingTime: 0, totalGain: 0, unit: 1000, stopSpeed: 0.5)
        XCTAssertEqual(st.splits.map(\.length).reduce(0, +), 1198, accuracy: 5)
        XCTAssertEqual(st.splits.map(\.time).reduce(0, +), 699, accuracy: 2)
    }

    func testTooShortOrEmpty() {
        XCTAssertTrue(ActivityStats.compute([], totalDistance: 0, movingTime: 0, totalGain: 0, unit: 1000, stopSpeed: 0.5).splits.isEmpty)
        let s = track([2, 2])
        XCTAssertTrue(ActivityStats.compute(s, totalDistance: 4, movingTime: 2, totalGain: 0, unit: 1000, stopSpeed: 0.5).splits.isEmpty)
    }

    // MARK: adım ölçümleri (yalnızca hareket aralıkları)

    func testStepsCountedOnlyWhileMoving() {
        // 600 sn yürüyüş (1,4 m/sn) + 600 sn duruş + 600 sn yürüyüş
        let s = track(Array(repeating: 1.4, count: 600) + Array(repeating: 0.0, count: 600) + Array(repeating: 1.4, count: 600))
        let mv = StepMetrics.movingIntervals(s, stopSpeed: 0.5)
        // Dakikalık kovalar: yürürken 110 adım, dururken 20 adım (ayakta kıpırdama)
        var b: [StepBucket] = []
        for m in 0..<30 { b.append(StepBucket(start: Double(m) * 60, end: Double(m + 1) * 60, count: (10..<20).contains(m) ? 20 : 110)) }
        let r = StepMetrics.compute(buckets: b, moving: mv)
        XCTAssertEqual(r.steps, 20 * 110, accuracy: 120)          // duruş adımları dışarıda
        XCTAssertEqual(r.seconds, 1200, accuracy: 2)
        XCTAssertEqual(r.cadence, 110, accuracy: 3)
        XCTAssertEqual(r.stride, 1680 / 2200, accuracy: 0.03)
        XCTAssertNotNil(r.plausible(run: false))
    }

    func testImplausibleStepDataIsHidden() {
        // 2,5 km için 5114 adım ve 72 dk: adım uzunluğu 0,49 m, kadans 71 → yürüyüşte makul sınırda, ama kovalar hareketle örtüşmüyorsa gizlenir
        let few = StepMetrics(steps: 50, seconds: 600, distance: 700)            // az adım
        XCTAssertNil(few.plausible(run: false))
        let tooLongStride = StepMetrics(steps: 400, seconds: 600, distance: 1000) // 2,5 m adım, yürüyüş
        XCTAssertNil(tooLongStride.plausible(run: false))
        let short = StepMetrics(steps: 150, seconds: 60, distance: 120)           // 1 dk: yetersiz
        XCTAssertNil(short.plausible(run: false))
        let run = StepMetrics(steps: 900, seconds: 300, distance: 900)            // 180 adım/dk, 1 m
        XCTAssertNotNil(run.plausible(run: true))
        XCTAssertNil(run.plausible(run: false))                                   // yürüyüşte 180 kadans olmaz
    }
}
