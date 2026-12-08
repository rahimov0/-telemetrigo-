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
}
