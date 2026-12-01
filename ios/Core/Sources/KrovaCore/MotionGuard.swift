import Foundation

public extension ActivityKind {
    /// Bu hızın (m/s) sürekli üstü, türün gerçekçi sınırını aşar: araca binilmiş demektir. Sürüş türlerinde yok.
    var vehicleSpeed: Double? {
        switch self {
        case .walk, .hike: return 2.8      // ≈ 10 km/s
        case .run: return 6.5              // ≈ 23 km/s
        case .bike: return 15.0            // ≈ 54 km/s
        case .motorcycle, .car: return nil
        }
    }
    /// Bu kadar süre (sn) yerinde durduysa "kayıt hâlâ açık" uyarısı verilir
    var idleNotifyAfter: Double { group == .drive ? 1200 : 600 }
    /// Uyarıya cevap gelmezse bu kadar süre (sn) sonra kayıt otomatik biter
    var idleFinishAfter: Double { group == .drive ? 3600 : 1800 }
}

/// Aktivite sırasında araç hızı tespiti: son 40 sn'nin ortanca hızı türün sınırını aşarsa araç sayılır.
/// Tek seferlik GPS sıçramaları ortancayı bozmaz. Tespit edilince araç hızının başladığı an döner.
public struct VehicleGuard: Sendable {
    public let limit: Double?
    private var samples: [(t: Double, v: Double)] = []
    private var aboveSince: Double?
    private var flagged = false
    public static let window = 40.0

    public init(kind: ActivityKind) { limit = kind.vehicleSpeed }

    public mutating func reset() { samples = []; aboveSince = nil; flagged = false }

    /// Geçerli (Doppler) hız örneği ekler. Araç hızı yeni tespit edildiyse başlangıç anını (epoch sn) döndürür.
    public mutating func add(t: Double, speed v: Double) -> Double? {
        guard let limit, v >= 0 else { return nil }
        samples.append((t, v))
        samples.removeAll { t - $0.t > Self.window }
        let sorted = samples.map(\.v).sorted()
        let median = sorted[sorted.count / 2]
        if v > limit, aboveSince == nil { aboveSince = t }
        if v <= limit, median <= limit { aboveSince = nil }
        guard !flagged, samples.count >= 6, let first = samples.first, t - first.t >= 25, median > limit else { return nil }
        flagged = true
        return aboveSince ?? first.t
    }
}

/// Hareketsizlik takibi: son "yerinden oynama" noktasından beri geçen süre.
public struct IdleTracker: Sendable {
    public let radius: Double
    private var anchor: Fix?
    public private(set) var anchorTime: Double?

    public init(radius: Double = 30) { self.radius = radius }

    /// İyi doğruluklu konum ekler: demirden `radius` metreden fazla uzaklaştıysa demir yenilenir.
    public mutating func add(_ f: Fix) {
        guard let a = anchor else { anchor = f; anchorTime = f.t; return }
        if meters(a, f) > radius { anchor = f; anchorTime = f.t }
    }
    /// Cevap sonrası sayacı şimdiden başlat
    public mutating func restart(at t: Double) { if var a = anchor { a.t = t; anchor = a }; anchorTime = t }
    public func idleSeconds(now: Double) -> Double { anchorTime.map { max(0, now - $0) } ?? 0 }
}
