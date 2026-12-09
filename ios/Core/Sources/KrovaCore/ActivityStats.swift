import Foundation

/// Kayıttan okunan tek ölçüm (konum filtresi uygulanmış olmalı).
public struct TrackSample: Sendable {
    public let t: Double, lat: Double, lon: Double
    public let alt: Double?, speed: Double?
    public init(t: Double, lat: Double, lon: Double, alt: Double?, speed: Double?) {
        self.t = t; self.lat = lat; self.lon = lon; self.alt = alt; self.speed = speed
    }
}

/// Bir km (ya da mil) bölümü. `full` değilse kaydın sonundaki eksik bölümdür.
public struct SplitRow: Sendable, Identifiable, Equatable {
    public let id: Int
    public let length: Double      // m
    public let time: Double        // hareket süresi, sn
    public let gain: Double?       // bu bölümdeki yükseliş, m (yükseklik verisi yoksa nil)
    public let full: Bool
}

public struct ProfilePoint: Sendable, Equatable {
    public let distance: Double    // m
    public let alt: Double         // m
}

/// Aktivite ayrıntısındaki türetilmiş değerler tek kaynaktan hesaplanır.
/// Bölüm mesafe ve süreleri kaydın toplamlarına (uygulamanın ölçtüğü mesafe ve hareket süresi) eşitlenir,
/// bölüm yükselişleri toplam yükselişe eşitlenir; böylece ekrandaki hiçbir değer birbirini yalanlamaz.
public struct ActivityStats: Sendable {
    public let splits: [SplitRow]
    public let profile: [ProfilePoint]
    public let descent: Double?
    public let minAlt: Double?, maxAlt: Double?

    public static let empty = ActivityStats(splits: [], profile: [], descent: nil, minAlt: nil, maxAlt: nil)

    /// En hızlı tam bölüm (en az iki tam bölüm varsa anlamlıdır; tek bölümde de döner)
    public var fastest: SplitRow? { splits.filter(\.full).min { $0.time < $1.time } }

    /// - Parameters:
    ///   - unit: bölüm uzunluğu (1000 m ya da 1609.344 m)
    ///   - stopSpeed: bunun altındaki hızda konum titremesi mesafeye eklenmez (m/s)
    public static func compute(_ s: [TrackSample], totalDistance: Double, movingTime: Double, totalGain: Double,
                               unit: Double, stopSpeed: Double) -> ActivityStats {
        let n = s.count
        guard n > 1, unit > 0 else { return .empty }

        // 1) Ham birikimli mesafe ve hareket süresi
        var d = [Double](repeating: 0, count: n), m = [Double](repeating: 0, count: n)
        for i in 1..<n {
            let dt = s[i].t - s[i - 1].t
            let seg = haversine(s[i - 1].lat, s[i - 1].lon, s[i].lat, s[i].lon)
            let v = s[i].speed ?? seg / max(dt, 0.1)
            var dd = 0.0, mm = 0.0
            if dt > 0 && dt < 30 {          // daha uzun boşluk: duraklama ya da sinyal kaybı
                mm = dt
                if v >= stopSpeed { dd = seg }
            }
            d[i] = d[i - 1] + dd; m[i] = m[i - 1] + mm
        }

        // 2) Toplamlara eşitle (oran makul değilse ham değer kalır)
        if d[n - 1] > 0, totalDistance > 0 {
            let k = totalDistance / d[n - 1]
            if k > 0.5 && k < 2 { for i in 0..<n { d[i] *= k } }
        }
        if m[n - 1] > 0, movingTime > 0 {
            let k = movingTime / m[n - 1]
            if k > 0.3 && k < 3 { for i in 0..<n { m[i] *= k } }
        }

        // 3) Yumuşatılmış yükseklik (yalnızca yükseklik olan noktalar, ±5 komşu ortalaması)
        let idx = s.indices.filter { s[$0].alt != nil }
        var alt = [Double?](repeating: nil, count: n)
        if idx.count > 10 {
            let raw = idx.map { s[$0].alt! }
            for (j, i) in idx.enumerated() {
                let a = max(0, j - 5), b = min(raw.count - 1, j + 5)
                alt[i] = raw[a...b].reduce(0, +) / Double(b - a + 1)
            }
        }
        let hasAlt = idx.count > 10

        // 4) Bölümler: sınırlar doğrusal ara değerle bulunur, böylece bölüm süreleri toplam süreye eşit olur
        var rows: [(len: Double, time: Double, gain: Double)] = []
        var k = 1, startM = 0.0, gain = 0.0, ref: Double? = nil, rawGain = 0.0
        for i in 1..<n {
            if let x = alt[i] {
                if let r = ref {
                    if x - r >= 2 { gain += x - r; rawGain += x - r; ref = x } else if r - x >= 2 { ref = x }
                } else { ref = x }
            }
            while d[i] >= Double(k) * unit, d[i] > d[i - 1] {
                let f = (Double(k) * unit - d[i - 1]) / (d[i] - d[i - 1])
                let tm = m[i - 1] + f * (m[i] - m[i - 1])
                rows.append((unit, tm - startM, gain))
                startM = tm; gain = 0; k += 1
            }
        }
        let rest = d[n - 1] - Double(k - 1) * unit
        if rest >= unit * 0.05 { rows.append((rest, m[n - 1] - startM, gain)) }

        let gk = rawGain > 0 ? totalGain / rawGain : 0
        let splits = rows.enumerated().map { j, r in
            SplitRow(id: j + 1, length: r.len, time: max(0, r.time), gain: hasAlt ? r.gain * gk : nil, full: r.len >= unit - 0.5)
        }

        // 5) Profil (en çok ~300 nokta), iniş ve rakım
        var profile: [ProfilePoint] = []
        let step = max(1, idx.count / 300)
        for (j, i) in idx.enumerated() where j % step == 0 || j == idx.count - 1 {
            if let a = alt[i] { profile.append(ProfilePoint(distance: d[i], alt: a)) }
        }
        let alts = alt.compactMap { $0 }
        var descent: Double? = nil
        if hasAlt, let first = alts.first, let last = alts.last {
            descent = max(0, totalGain - (last - first))   // yükseliş − iniş = net değişim
        }
        return ActivityStats(splits: splits, profile: hasAlt ? profile : [], descent: descent,
                             minAlt: hasAlt ? alts.min() : nil, maxAlt: hasAlt ? alts.max() : nil)
    }

    static func haversine(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
        let r = Double.pi / 180
        let x = pow(sin((la2 - la1) * r / 2), 2) + cos(la1 * r) * cos(la2 * r) * pow(sin((lo2 - lo1) * r / 2), 2)
        return 2 * 6_371_008.8 * asin(min(1, x.squareRoot()))
    }
}

/// Dakikalık adım toplamı (Sağlık'tan; iPhone ve Watch çift sayımı Apple tarafından ayıklanmış).
public struct StepBucket: Sendable, Equatable {
    public let start: Double, end: Double, count: Double   // sn (epoch), sn, adım
    public init(start: Double, end: Double, count: Double) { self.start = start; self.end = end; self.count = count }
}

/// Kadans ve adım uzunluğu: adımlar ve mesafe YALNIZCA hareket halindeki aralıklarda ölçülür.
/// (Duraklama, bekleme ya da ayakta durma sırasında sayılan adımlar mesafeyle eşleşmediği için değerleri bozar.)
public struct StepMetrics: Sendable, Equatable {
    public let steps: Double          // hareket aralıklarındaki adım
    public let seconds: Double        // hareket aralıklarının toplamı
    public let distance: Double       // aynı aralıklardaki mesafe
    public var cadence: Double { seconds > 0 ? steps / (seconds / 60) : 0 }
    public var stride: Double { steps > 0 ? distance / steps : 0 }

    /// Hız eşiğinin üstünde ilerlenen aralıklar ve her birindeki mesafe.
    public static func movingIntervals(_ s: [TrackSample], stopSpeed: Double) -> [(a: Double, b: Double, dist: Double)] {
        var out: [(a: Double, b: Double, dist: Double)] = []
        guard s.count > 1 else { return out }
        for i in 1..<s.count {
            let dt = s[i].t - s[i - 1].t
            guard dt > 0, dt < 30 else { continue }
            let seg = ActivityStats.haversine(s[i - 1].lat, s[i - 1].lon, s[i].lat, s[i].lon)
            let v = s[i].speed ?? seg / dt
            if v >= stopSpeed { out.append((s[i - 1].t, s[i].t, seg)) }
        }
        return out
    }

    /// Her adım kovası, hareket aralıklarıyla örtüştüğü oranda sayılır.
    public static func compute(buckets: [StepBucket], moving: [(a: Double, b: Double, dist: Double)]) -> StepMetrics {
        var steps = 0.0, secs = 0.0, dist = 0.0
        for m in moving { secs += m.b - m.a; dist += m.dist }
        for bk in buckets where bk.end > bk.start {
            var mv = 0.0
            for m in moving { mv += max(0, min(bk.end, m.b) - max(bk.start, m.a)) }
            steps += bk.count * min(1, mv / (bk.end - bk.start))
        }
        return StepMetrics(steps: steps, seconds: secs, distance: dist)
    }

    /// Makul değilse nil: yürüyüş ve koşu için kadans 60–230 adım/dk, adım uzunluğu 0,3–2,5 m ve en az 2 dk hareket.
    public func plausible(run: Bool) -> (cadence: Double, stride: Double)? {
        guard seconds >= 120, steps >= 100, distance >= 100 else { return nil }
        let c = cadence, st = stride
        guard (60...230).contains(c), (0.3...2.5).contains(st) else { return nil }
        // Yürüyüş tipinde kadans 160'ı, adım 1,5 m'yi geçmez: aşıyorsa veri yanlış eşleşmiştir
        if !run && (c > 160 || st > 1.5) { return nil }
        return (c, st)
    }
}
