import XCTest
@testable import KrovaCore

final class FlyoverTests: XCTestCase {
    private func line(north: Bool) -> [FlyoverTrack.Input] {
        (0..<50).map { i in
            let d = Double(i) * 0.0002
            return FlyoverTrack.Input(lat: 41 + (north ? d : 0), lon: 29 + (north ? 0 : d), t: Double(i) * 5, ele: Double(i))
        }
    }
    func testHeadingNorthAndEast() {
        let n = FlyoverTrack(points: line(north: true))!, e = FlyoverTrack(points: line(north: false))!
        XCTAssertEqual(n.state(at: 0.5).heading, 0, accuracy: 3)
        XCTAssertEqual(e.state(at: 0.5).heading, 90, accuracy: 3)
    }
    func testEndpointsAndDistance() {
        let t = FlyoverTrack(points: line(north: true))!
        XCTAssertEqual(t.state(at: 0).dist, 0, accuracy: 0.001)
        XCTAssertEqual(t.state(at: 1).dist, t.totalDistance, accuracy: 0.5)
        XCTAssertEqual(t.totalDistance, 49 * 0.0002 * 111_195, accuracy: 60)
        XCTAssertEqual(t.state(at: 1).time, 245, accuracy: 1)
    }
    func testSpeedAndPath() {
        let t = FlyoverTrack(points: line(north: true))!
        XCTAssertEqual(t.speed(at: 0.7), 0.0002 * 111_195 / 5, accuracy: 0.6)
        XCTAssertGreaterThan(t.path(upTo: 0.5).count, 100)
        XCTAssertNil(FlyoverTrack(points: [.init(lat: 1, lon: 1, t: 0)]))
    }
    func testGainAccumulates() {
        let t = FlyoverTrack(points: line(north: true))!
        XCTAssertGreaterThan(t.state(at: 1).gain, 40)
    }

    func testMovingSkipsPausesAndScaleMatchesTotals() {
        // 0–24 arası 5 sn aralık, sonra 120 sn duraklama, sonra yine 5 sn aralık
        let pts = (0..<50).map { i in FlyoverTrack.Input(lat: 41 + Double(i) * 0.0002, lon: 29, t: Double(i) * 5 + (i >= 25 ? 120 : 0), ele: Double(i)) }
        let t = FlyoverTrack(points: pts)!
        XCTAssertEqual(t.state(at: 1).time, 365, accuracy: 1)
        XCTAssertEqual(t.state(at: 1).moving, 240, accuracy: 1)     // 125 sn'lik boşluk sayılmaz
        let k = t.scale(distance: t.totalDistance * 1.1, moving: 300, gain: 60)
        XCTAssertEqual(t.state(at: 1).dist * k.dist, t.totalDistance * 1.1, accuracy: 0.5)
        XCTAssertEqual(t.state(at: 1).moving * k.moving, 300, accuracy: 0.5)
        XCTAssertEqual(t.state(at: 1).gain * k.gain, 60, accuracy: 0.5)
        XCTAssertEqual(t.scale(distance: t.totalDistance * 5, moving: 0, gain: 0).dist, 1)   // saçma oran yok sayılır
    }
}
