import Foundation

/// Bir aktivitenin harita paylaşım seçimi. Aktivite ile birlikte saklanır; varsayılan "kapalı" (gizlilik varsayılan).
public enum ShareMode: String, Codable, CaseIterable, Sendable {
    /// Haritaya hiçbir şey işlenmez
    case off
    /// Yalnızca kendi Keşif haritanda (cihazda)
    case personal
    /// Ortak haritaya da işlenir (hesap gerektirir; sunucu aşamasında)
    case shared

    /// Kendi Keşif haritasına sayılır mı
    public var countsForExplore: Bool { self != .off }
}

/// Keşif hücre kuralları. Kural değişirse `version` artırılır; saklanan hücreler geçmiş rotalardan yeniden üretilir.
public enum ExploreRules {
    public static let version = 4   // 1: çözünürlük 10, 2: çözünürlük 11, 3: (hatalı build, 11 kaldı), 4: çözünürlük 12

    /// Kişisel Keşif haritasına her tür işlenebilir (spor ve sürüş); sürüş ayrı bir katmandır.
    public static func eligible(_ kind: ActivityKind) -> Bool { true }
    /// Ortak harita / alan oyununa yalnızca yürüyerek yapılanlar girer. Bisiklet ve sürüş çok daha geniş alan kaplayacağından adil olmaz.
    public static func competes(_ kind: ActivityKind) -> Bool { kind == .walk || kind == .run || kind == .hike }
    /// Bir seçimin bu tür için geçerli hâli: yarışmayan türde "herkese açık" kişisele düşer
    public static func clamp(_ mode: ShareMode, _ kind: ActivityKind) -> ShareMode { mode == .shared && !competes(kind) ? .personal : mode }

    /// İki ardışık nokta arası bu kadardan (m) uzaksa (tünel, sinyal kaybı) aradaki hücreler doldurulmaz
    public static let maxGapFill = 250.0

    /// Art arda bu kadar nokta reddedilirse son kabul edilen nokta bırakılıp yeni konum esas alınır (gerçek ışınlanma: uçuş, sinyal sonrası)
    public static let maxConsecutiveRejects = 3
    /// Kuşatma sınırları (3. aşama; sunucuda ayar olacak): iz uzunluğu ve içerideki en çok hücre (≈ 0,25 km²)
    public static let maxLoopCells = 120
    public static let maxEnclosedCells = 810

    /// Sıçrama eşiği (m/s): bu hızın üstü gerçek hareket sayılmaz. Türün makul üst hızından cömert; yalnızca bariz sıçramaları eler.
    public static func jumpSpeed(_ kind: ActivityKind) -> Double { kind.maxPlausibleSpeed * 1.6 }
}

/// Bir hücrenin ziyaret kaydı
public struct CellVisit: Codable, Equatable, Sendable {
    public var first: Double   // ilk girilen an (epoch sn)
    public var last: Double    // son girilen an
    public var hits: Int       // kaç ayrı girişte geçildi
    public init(first: Double, last: Double, hits: Int) { self.first = first; self.last = last; self.hits = hits }
}

public enum ExploreEngine {
    /// Rotadan ziyaret edilen hücreler. Uygun olmayan türde boş döner.
    /// - Doğruluğu kötü noktalar atılır, sıçramalar atılır, ardışık noktalar arası komşu hücrelerle doldurulur.
    public static func cells(from fixes: [Fix], kind: ActivityKind) -> [UInt64: CellVisit] {
        guard ExploreRules.eligible(kind) else { return [:] }
        var out: [UInt64: CellVisit] = [:]
        var prev: Fix?
        var prevCell: UInt64?
        var rejects = 0
        let jump = ExploreRules.jumpSpeed(kind)

        func enter(_ c: UInt64, _ t: Double) {
            if var v = out[c] { v.last = max(v.last, t); out[c] = v } else { out[c] = CellVisit(first: t, last: t, hits: 1) }
        }
        func hit(_ c: UInt64, _ t: Double) {
            if var v = out[c] { v.last = max(v.last, t); v.hits += 1; out[c] = v } else { out[c] = CellVisit(first: t, last: t, hits: 1) }
        }

        for f in fixes {
            guard f.hAcc >= 0, f.hAcc <= kind.maxAccuracy, f.lat.isFinite, f.lon.isFinite else { continue }
            guard let c = HexGrid.cell(lat: f.lat, lon: f.lon) else { continue }
            guard let p = prev, let pc = prevCell else {
                prev = f; prevCell = c; hit(c, f.t); continue
            }
            let dt = f.t - p.t, d = meters(p, f)
            if dt <= 0 { continue }
            if d / dt > jump && d > 30 {
                rejects += 1
                if rejects < ExploreRules.maxConsecutiveRejects { continue }
                // Gerçek ışınlanma: yeni konumdan devam, aradaki boşluk doldurulmaz
                rejects = 0; prev = f; prevCell = c; hit(c, f.t); continue
            }
            rejects = 0
            if c != pc {
                if d <= ExploreRules.maxGapFill {
                    let path = HexGrid.path(from: pc, to: c)
                    // Ara hücrelerin zamanı doğrusal dağıtılır
                    for (i, cell) in path.enumerated() where i > 0 {
                        let t = p.t + dt * Double(i) / Double(max(1, path.count - 1))
                        if i == path.count - 1 { hit(cell, f.t) } else { hit(cell, t) }
                    }
                } else { hit(c, f.t) }
            } else { enter(c, f.t) }
            prev = f; prevCell = c
        }
        return out
    }

    /// Kuşatma: kapalı bir izin (hücre kümesi) tamamen çevrelediği, izde olmayan iç hücreler.
    /// İz çok uzunsa, içi çok genişse ya da iz kapalı değilse (dışarıdan her hücreye ulaşılıyorsa) boş döner.
    public static func enclosedCells(path: Set<UInt64>) -> Set<UInt64> {
        guard path.count >= 6, path.count <= ExploreRules.maxLoopCells, let seed = path.first else { return [] }
        // Çalışma alanı: izdeki en uzak hücreye göre bir halka payı bırakılmış disk
        var r = 0
        for c in path { r = max(r, HexGrid.distance(seed, c) ?? 0) }
        r = r * 2 + 2
        guard r <= 2 * ExploreRules.maxLoopCells / 2 + 2 else { return [] }
        let area = Set(HexGrid.disk(seed, radius: r))
        // Dış sınırdaki (halka) iz dışı hücrelerden başlayıp iz hücrelerine çarpmadan ulaşılabilenler "dış"tır
        var outside = Set<UInt64>()
        var queue: [UInt64] = []
        for c in area where !path.contains(c) {
            let ns = HexGrid.neighbors(c)
            if ns.count < 6 || ns.contains(where: { !area.contains($0) }) { outside.insert(c); queue.append(c) }
        }
        var i = 0
        while i < queue.count {
            let c = queue[i]; i += 1
            for n in HexGrid.neighbors(c) where area.contains(n) && !path.contains(n) && !outside.contains(n) {
                outside.insert(n); queue.append(n)
            }
        }
        let inside = area.subtracting(path).subtracting(outside)
        return inside.count <= ExploreRules.maxEnclosedCells ? inside : []
    }

    /// Hücre kümelerini birleştirir (ilk ziyaret en erken, son ziyaret en geç, girişler toplanır)
    public static func merge(_ into: inout [UInt64: CellVisit], _ add: [UInt64: CellVisit]) {
        for (k, v) in add {
            if var e = into[k] { e.first = min(e.first, v.first); e.last = max(e.last, v.last); e.hits += v.hits; into[k] = e }
            else { into[k] = v }
        }
    }

    /// Kaba alan (km²): hücre sayısı × ortalama hücre alanı
    public static func areaKm2(cellCount n: Int) -> Double { Double(n) * 0.00030710 }   // çözünürlük 12 ortalama ≈ 307,1 m²
}
