import SwiftUI
import MapKit
import KrovaCore

struct LayerHex: Identifiable { let id: UInt64; let coords: [CLLocationCoordinate2D]; let color: Color; let strong: Bool }
struct LayerDot: Identifiable { let id: UInt64; let coord: CLLocationCoordinate2D; let color: Color }

/// Kayıt ekranının arkasındaki Keşif katmanı: "Sadece ben" iken kendi keşfettiğin yerler, "Herkese açık" iken herkesin alanları.
/// Böylece nereye yürüyeceğini görerek yola çıkarsın. "Kapalı"da düz harita.
@MainActor final class RecordLayerModel: ObservableObject {
    @Published var hexes: [LayerHex] = []
    @Published var dots: [LayerDot] = []
    private var task: Task<Void, Never>?
    private var cache: [UInt64: [CLLocationCoordinate2D]] = [:]

    private func coords(_ id: UInt64) -> [CLLocationCoordinate2D] {
        if let c = cache[id] { return c }
        let c = HexGrid.boundary(id).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        cache[id] = c
        return c
    }

    func update(region r: MKCoordinateRegion?, mode: ShareMode, group: ActivityGroup = .sport, store: ExploreStore, account: AccountStore) {
        task?.cancel()
        guard let r, mode != .off else { hexes = []; dots = []; return }
        let span = r.span.latitudeDelta
        let mine = account.profile.map { Color(hex: $0.color) } ?? Color(red: 0.18, green: 0.78, blue: 0.72)
        if mode == .shared, account.signedIn { shared(r, span, account, mine) } else { personal(r, span, store, mine, group) }
    }

    private func personal(_ r: MKCoordinateRegion, _ span: Double, _ store: ExploreStore, _ tint: Color, _ group: ActivityGroup) {
        let pad = 1.25, now = Date().timeIntervalSince1970
        func inView(_ id: UInt64) -> Bool {
            guard let c = store.center(id) else { return false }
            return abs(c.lat - r.center.latitude) <= r.span.latitudeDelta / 2 * pad && abs(c.lon - r.center.longitude) <= r.span.longitudeDelta / 2 * pad
        }
        if span <= 0.03 {
            let visible = store.cells(in: group).filter { inView($0.key) }
            if visible.count <= 3000 {
                dots = []
                hexes = visible.map { LayerHex(id: $0.key, coords: coords($0.key), color: tint, strong: now - $0.value.last < 7 * 86_400) }
                return
            }
        }
        var res = span < 0.05 ? 12 : span < 0.2 ? 11 : span < 0.5 ? 10 : span < 1 ? 9 : span < 3 ? 7 : 5
        var visible = store.lod(res, in: group).filter { inView($0.key) }
        while visible.count > 1500, res > 3 { res -= 1; visible = store.lod(res, in: group).filter { inView($0.key) } }
        hexes = []
        dots = visible.compactMap { id, _ in store.center(id).map { LayerDot(id: id, coord: CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon), color: tint) } }
    }

    private func shared(_ r: MKCoordinateRegion, _ span: Double, _ account: AccountStore, _ tint: Color) {
        guard span <= 0.4 else { hexes = []; dots = []; return }
        var parents = Set<UInt64>()
        for i in 0...9 { for j in 0...9 {
            let la = r.center.latitude + (Double(i) / 9 - 0.5) * r.span.latitudeDelta * 1.2
            let lo = r.center.longitude + (Double(j) / 9 - 0.5) * r.span.longitudeDelta * 1.2
            if let c = HexGrid.cell(lat: la, lon: lo), let p = HexGrid.parent(c, resolution: 7) { parents.insert(p) }
        } }
        let list = Array(parents.prefix(60))
        task = Task {
            let res = await account.fetchOthers(parents: list)
            if Task.isCancelled { return }
            func col(_ o: AccountStore.OtherCell) -> Color { Color(hex: o.profiles?.color ?? "#9CA3AF") }
            if span <= 0.03, res.count <= 3000 {
                dots = []
                hexes = res.map { LayerHex(id: UInt64(bitPattern: $0.cell), coords: coords(UInt64(bitPattern: $0.cell)), color: col($0), strong: $0.shielded) }
            } else {
                hexes = []
                dots = res.prefix(1500).compactMap { o in
                    let id = UInt64(bitPattern: o.cell)
                    return HexGrid.center(id).map { LayerDot(id: id, coord: CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon), color: col(o)) }
                }
            }
        }
    }
}
