import XCTest
@testable import KrovaCore

final class ExploreTests: XCTestCase {
    /// Doğuya doğru düz yürüyüş: lat 41, 1 sn aralık
    private func line(meters m: Double, speed v: Double = 1.4, lat: Double = 41.0, lon: Double = 29.0, t0: Double = 1_000_000, hAcc: Double = 8) -> [Fix] {
        let secs = Int(m / v)
        let perDeg = 111_320.0 * cos(lat * .pi / 180)
        return (0...secs).map { i in
            Fix(t: t0 + Double(i), lat: lat, lon: lon + (Double(i) * v) / perDeg, hAcc: hAcc, speed: v)
        }
    }

    func testHexGridBasics() {
        // H3 belgelerindeki örnek: (37.3615593, -122.0553238) çözünürlük 5'te 85283473fffffff
        guard let c = HexGrid.cell(lat: 37.3615593, lon: -122.0553238) else { return XCTFail("hücre yok") }
        XCTAssertTrue(HexGrid.isValid(c))
        XCTAssertEqual(HexGrid.parent(c, resolution: 5), 0x85283473fffffff)
        let center = HexGrid.center(c)!
        XCTAssertEqual(HexGrid.cell(lat: center.lat, lon: center.lon), c)
        XCTAssertEqual(HexGrid.boundary(c).count, 6)
        XCTAssertNil(HexGrid.cell(lat: 95, lon: 0))
        XCTAssertNil(HexGrid.cell(lat: .nan, lon: 0))
    }

    func testStraightWalkCoversContiguousCells() {
        let cells = ExploreEngine.cells(from: line(meters: 1000), kind: .walk)
        // 1 km / ≈19 m hücre genişliği ≈ 50 hücre
        XCTAssertTrue((36...100).contains(cells.count), "hücre sayısı \(cells.count)")
        // Her hücrenin en az bir komşusu vardır: kopuk ada yok
        let ids = Array(cells.keys)
        for a in ids {
            XCTAssertTrue(ids.contains { $0 != a && HexGrid.distance(a, $0) == 1 }, "komşusuz hücre")
        }
    }

    func testOnlyOnFootCompetes() {
        for k in [ActivityKind.walk, .run, .hike] { XCTAssertTrue(ExploreRules.competes(k)) }
        for k in [ActivityKind.bike, .motorcycle, .car] { XCTAssertFalse(ExploreRules.competes(k)) }
    }

    func testSharedIsClampedForNonCompetingKinds() {
        XCTAssertEqual(ExploreRules.clamp(.shared, .bike), .personal)
        XCTAssertEqual(ExploreRules.clamp(.shared, .car), .personal)
        XCTAssertEqual(ExploreRules.clamp(.shared, .run), .shared)
        XCTAssertEqual(ExploreRules.clamp(.off, .bike), .off)
        XCTAssertEqual(ExploreRules.clamp(.personal, .walk), .personal)
    }

    func testDrivingBuildsPersonalCells() {
        XCTAssertFalse(ExploreEngine.cells(from: line(meters: 1000, speed: 14), kind: .car).isEmpty)
        XCTAssertFalse(ExploreEngine.cells(from: line(meters: 1000, speed: 14), kind: .motorcycle).isEmpty)
    }

    func testBadAccuracyPointsAreIgnored() {
        var pts = line(meters: 600)
        // ortadaki noktaları 80 m doğrulukla işaretle ve uzağa kaydır
        for i in 200..<260 { pts[i].hAcc = 80; pts[i].lat += 0.05 }
        let cells = ExploreEngine.cells(from: pts, kind: .walk)
        let far = HexGrid.cell(lat: 41.05, lon: 29.002)!
        XCTAssertNil(cells[far])
        XCTAssertTrue(cells.count >= 8)
    }

    func testSingleGpsJumpIsRejected() {
        var pts = line(meters: 600)
        pts[150].lat += 0.045   // ≈ 5 km tek nokta sıçraması
        let cells = ExploreEngine.cells(from: pts, kind: .walk)
        let farCell = HexGrid.cell(lat: pts[150].lat, lon: pts[150].lon)!
        XCTAssertNil(cells[farCell], "sıçrama noktası hücre üretmemeli")
        XCTAssertTrue(cells.count >= 8 && cells.count <= 70)
    }

    func testTeleportAfterRepeatedJumpsContinuesFromNewPlace() {
        // 300 m yürü, sonra 5 km öteye "ışınlan" ve orada yürümeye devam et
        var a = line(meters: 300)
        let t0 = a.last!.t + 1
        let b = line(meters: 300, lat: 41.045, t0: t0)
        a.append(contentsOf: b)
        let cells = ExploreEngine.cells(from: a, kind: .walk)
        let nearB = HexGrid.cell(lat: 41.045, lon: 29.003)!
        XCTAssertTrue(cells.keys.contains { HexGrid.distance($0, nearB) ?? 99 <= 8 }, "yeni yerde hücre olmalı")
        // iki bölge arası doldurulmaz: toplam hücre sayısı iki kısa yürüyüşün toplamı kadar
        XCTAssertTrue(cells.count < 80, "arası doldurulmuş: \(cells.count)")
    }

    func testGapFillDoesNotConnectLongSignalLoss() {
        var pts = line(meters: 200)
        let t = pts.last!.t + 90                       // 90 sn sinyal yok (hız makul kalır: ≈ 3,7 m/s)
        pts.append(Fix(t: t, lat: 41.0, lon: pts.last!.lon + 0.004, hAcc: 8, speed: 1.4))   // ≈ 336 m ileride
        let cells = ExploreEngine.cells(from: pts, kind: .walk)
        // 336 m > 250 m: arası doldurulmadığı için son hücrenin komşusu yok
        let last = HexGrid.cell(lat: pts.last!.lat, lon: pts.last!.lon)!
        XCTAssertEqual(cells[last]?.hits, 1)
        let hasNeighbor = cells.keys.contains { $0 != last && HexGrid.distance($0, last) == 1 }
        XCTAssertFalse(hasNeighbor)
    }

    func testRevisitCountsHits() {
        // Gidiş-dönüş: aynı hücrelerden iki kez geçilir
        var pts = line(meters: 400)
        let back = line(meters: 400, t0: pts.last!.t + 1).reversed().enumerated().map { (i, f) -> Fix in
            Fix(t: pts.last!.t + 1 + Double(i), lat: f.lat, lon: f.lon, hAcc: f.hAcc, speed: f.speed)
        }
        pts.append(contentsOf: back)
        let cells = ExploreEngine.cells(from: pts, kind: .walk)
        XCTAssertTrue(cells.values.contains { $0.hits >= 2 })
        for v in cells.values { XCTAssertLessThanOrEqual(v.first, v.last) }
    }

    func testDeterministicAndOrderIndependentMerge() {
        let pts = line(meters: 800)
        let a = ExploreEngine.cells(from: pts, kind: .walk), b = ExploreEngine.cells(from: pts, kind: .walk)
        XCTAssertEqual(a, b)
        var m = a
        ExploreEngine.merge(&m, b)
        XCTAssertEqual(Set(m.keys), Set(a.keys))
        for (k, v) in m { XCTAssertEqual(v.hits, a[k]!.hits * 2) }
    }

    func testShareModeDefaultsAndCoding() throws {
        XCTAssertFalse(ShareMode.off.countsForExplore)
        XCTAssertTrue(ShareMode.personal.countsForExplore)
        XCTAssertTrue(ShareMode.shared.countsForExplore)
        let data = try JSONEncoder().encode(ShareMode.personal)
        XCTAssertEqual(try JSONDecoder().decode(ShareMode.self, from: data), .personal)
    }

    func testCellSizeMatchesResolution() {
        // Çözünürlük 12: hücre genişliği ≈ 19 m (köşe-köşe ≈ 19 m, merkezler arası ≈ 16 m)
        let a = HexGrid.cell(lat: 41.0, lon: 29.0)!
        let nb = HexGrid.cell(lat: 41.0, lon: 29.0 + 0.0003)!   // ≈ 25 m doğuda
        let ca = HexGrid.center(a)!
        let perDeg = 111_320.0 * cos(41.0 * .pi / 180)
        let edge = HexGrid.boundary(a)
        let w = abs(edge[0].lon - edge[3].lon) * perDeg
        XCTAssertTrue((8...30).contains(w), "hücre genişliği \(w) m")
        XCTAssertNotEqual(a, nb)
        _ = ca
    }

    func testEnclosedCellsFillsClosedRingOnly() {
        guard let c = HexGrid.cell(lat: 41.0, lon: 29.0) else { return XCTFail() }
        let ring = Set(HexGrid.disk(c, radius: 5)).subtracting(HexGrid.disk(c, radius: 4))
        let inside = ExploreEngine.enclosedCells(path: ring)
        XCTAssertEqual(inside, Set(HexGrid.disk(c, radius: 4)))
        // Halkada boşluk varsa (açık iz) hiçbir şey kuşatılmaz
        var open = ring; open.remove(ring.first!)
        XCTAssertTrue(ExploreEngine.enclosedCells(path: open).isEmpty)
    }
}
