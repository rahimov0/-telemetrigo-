import Foundation
import SwiftyH3

/// Uber H3 altıgen ızgarasına tek giriş noktası. Uygulamanın geri kalanı yalnızca `UInt64` hücre kimliği kullanır;
/// H3 kütüphanesi başka bir şeyle değiştirilmek istenirse yalnızca bu dosya değişir.
public enum HexGrid {
    /// Hücre çözünürlüğü: 12 ≈ 9,4 m kenar (≈ 19 m genişlik), ≈ 307 m². Sokak genişliğine yakın; GPS izi hücrelerde net okunur.
    /// (11 ≈ 43 m genişlikle kaba kalıyordu.) Değiştirilirse `ExploreRules.version` artırılır ve tüm geçmiş rotalardan yeniden hesaplanır.
    public static let resolution: Int = 12

    private static var res: H3Cell.Resolution { H3Cell.Resolution(rawValue: Int32(resolution)) ?? .res12 }

    /// Konumun hücresi; geçersiz koordinatta nil
    public static func cell(lat: Double, lon: Double) -> UInt64? {
        guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        let p = H3LatLng(latitudeDegs: lat, longitudeDegs: lon)
        guard let c = try? p.cell(at: res) else { return nil }
        return c.id
    }

    public static func isValid(_ id: UInt64) -> Bool { H3Cell(id).isValid }

    /// Hücre merkezi (derece)
    public static func center(_ id: UInt64) -> (lat: Double, lon: Double)? {
        guard let c = try? H3Cell(id).center else { return nil }
        return (c.latitudeDegs, c.longitudeDegs)
    }

    /// Hücre köşeleri (derece), çizim için
    public static func boundary(_ id: UInt64) -> [(lat: Double, lon: Double)] {
        guard let b = try? H3Cell(id).boundary else { return [] }
        return b.map { ($0.latitudeDegs, $0.longitudeDegs) }
    }

    /// İki hücre arasındaki ızgara uzaklığı (komşu = 1); hesaplanamazsa nil
    public static func distance(_ a: UInt64, _ b: UInt64) -> Int? {
        guard let d = try? H3Cell(a).gridDistance(to: H3Cell(b)) else { return nil }
        return Int(d)
    }

    /// a'dan b'ye ardışık komşu hücrelerle en kısa yol (ikisi dahil); hesaplanamazsa yalnızca uçlar
    public static func path(from a: UInt64, to b: UInt64) -> [UInt64] {
        if a == b { return [a] }
        guard let p = try? H3Cell(a).path(to: H3Cell(b)), !p.isEmpty else { return [a, b] }
        return p.map(\.id)
    }

    /// Üst (daha iri) çözünürlükteki hücre: mahalle/ilçe özetleri için
    public static func parent(_ id: UInt64, resolution r: Int) -> UInt64? {
        guard let res = H3Cell.Resolution(rawValue: Int32(r)), let p = try? H3Cell(id).parent(at: res) else { return nil }
        return p.id
    }

    /// Komşu hücreler (kendisi hariç, en çok 6)
    public static func neighbors(_ id: UInt64) -> [UInt64] {
        guard let d = try? H3Cell(id).gridDisk(distance: 1) else { return [] }
        return d.map(\.id).filter { $0 != id }
    }

    /// Merkezden `radius` ızgara adımı içindeki tüm hücreler (merkez dahil)
    public static func disk(_ id: UInt64, radius: Int) -> [UInt64] {
        guard radius >= 0, let d = try? H3Cell(id).gridDisk(distance: Int32(radius)) else { return [id] }
        return d.map(\.id)
    }
}
