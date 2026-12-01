import XCTest
@testable import KrovaCore

final class MotionGuardTests: XCTestCase {
    func testWalkThenCar() {
        var g = VehicleGuard(kind: .walk)
        var hit: Double?
        for t in 0..<60 { XCTAssertNil(g.add(t: Double(t), speed: 1.4)) }
        for t in 60..<140 { if let h = g.add(t: Double(t), speed: 14), hit == nil { hit = h } }
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit ?? 0, 60, accuracy: 1)
    }
    func testSpikeIgnored() {
        var g = VehicleGuard(kind: .run)
        for t in 0..<100 { XCTAssertNil(g.add(t: Double(t), speed: t % 30 == 0 ? 25 : 3)) }
    }
    func testSlowTrafficAfterCarStillFlagsOnce() {
        var g = VehicleGuard(kind: .bike)
        var n = 0
        for t in 0..<120 { if g.add(t: Double(t), speed: 20) != nil { n += 1 } }
        XCTAssertEqual(n, 1)
    }
    func testDriveNeverFlags() {
        var g = VehicleGuard(kind: .car)
        for t in 0..<100 { XCTAssertNil(g.add(t: Double(t), speed: 30)) }
    }
    func testBikeNormalSpeedNoFlag() {
        var g = VehicleGuard(kind: .bike)
        for t in 0..<200 { XCTAssertNil(g.add(t: Double(t), speed: 9)) }
    }
    func testResetAllowsAgain() {
        var g = VehicleGuard(kind: .walk)
        var n = 0
        for t in 0..<60 { if g.add(t: Double(t), speed: 14) != nil { n += 1 } }
        g.reset()
        for t in 100..<160 { if g.add(t: Double(t), speed: 14) != nil { n += 1 } }
        XCTAssertEqual(n, 2)
    }
    func testIdle() {
        var i = IdleTracker()
        let f = Fix(t: 0, lat: 41, lon: 29, hAcc: 5, speed: 0)
        i.add(f)
        var g = f; g.t = 300; g.lat += 0.0001   // ≈ 11 m
        i.add(g)
        XCTAssertEqual(i.idleSeconds(now: 600), 600, accuracy: 0.1)
        g.t = 700; g.lat += 0.001               // ≈ 111 m
        i.add(g)
        XCTAssertEqual(i.idleSeconds(now: 760), 60, accuracy: 0.1)
        i.restart(at: 800)
        XCTAssertEqual(i.idleSeconds(now: 830), 30, accuracy: 0.1)
    }
}
