import SwiftUI
import MapKit
import Combine
import KrovaCore

/// Keşif: yürünen yerlerin altıgen hücre haritası. Kaynak veri her zaman aktivitelerin rota noktalarıdır;
/// hücreler bunlardan türetilir ve önbelleğe yazılır (kural sürümü değişirse önbellek atılıp yeniden üretilir).
final class ExploreStore: ObservableObject {
    @Published private(set) var cells: [UInt64: CellVisit] = [:]
    @Published private(set) var activityCount = 0
    @Published private(set) var busy = false

    private var items: [String: [String: CellVisit]] = [:]   // aktivite → hücre (onaltılık) → ziyaret
    private var inFlight = Set<String>()
    private var lodCache: [Int: [UInt64: Agg]] = [:]
    private var centerCache: [UInt64: (lat: Double, lon: Double)] = [:]

    struct Agg { var count: Int; var last: Double }

    private struct Cache: Codable { var version: Int; var items: [String: [String: CellVisit]] }
    /// Aktiviteler klasörüne yazılmaz: orası yalnızca aktivite kayıtlarını okur
    private static let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("kesif-onbellek.json")

    init() {
        if let d = try? Data(contentsOf: Self.url), let c = try? JSONDecoder().decode(Cache.self, from: d), c.version == ExploreRules.version {
            items = c.items
        }
        rebuild()
    }

    // MARK: İstatistikler
    var cellCount: Int { cells.count }
    var areaKm2: Double { ExploreEngine.areaKm2(cellCount: cells.count) }
    var newThisWeek: Int {
        let since = Date().timeIntervalSince1970 - 7 * 86_400
        return cells.values.reduce(0) { $0 + ($1.first >= since ? 1 : 0) }
    }

    // MARK: Eşitleme
    /// Aktivite listesi ya da paylaşım seçimi değişince çağrılır: kapatılanlar çıkar, yeni olanlar rotadan hesaplanır
    func sync(_ acts: [Activity], read: @escaping @Sendable (String) -> [TrackPoint]) {
        let wanted = acts.filter { $0.end != nil && ExploreRules.eligible($0.type.kind) && $0.shareMode.countsForExplore }
        let ids = Set(wanted.map(\.id))
        var changed = false
        for k in Array(items.keys) where !ids.contains(k) { items[k] = nil; changed = true }
        activityCount = wanted.count
        let missing = wanted.filter { items[$0.id] == nil && !inFlight.contains($0.id) }
        if changed { rebuild(); save() }
        guard !missing.isEmpty else { return }
        for a in missing { inFlight.insert(a.id) }
        busy = true
        let jobs = missing.map { ($0.id, $0.type.kind) }
        Task.detached(priority: .utility) {
            var done: [(String, [String: CellVisit])] = []
            for (id, kind) in jobs {
                let fixes = read(id).map { Fix(t: $0.t, lat: $0.la, lon: $0.lo, hAcc: $0.ha, speed: $0.sp ?? -1) }
                let c = ExploreEngine.cells(from: fixes, kind: kind)
                done.append((id, Dictionary(uniqueKeysWithValues: c.map { (String($0.key, radix: 16), $0.value) })))
            }
            await MainActor.run { [done] in self.apply(done) }
        }
    }

    private func apply(_ done: [(String, [String: CellVisit])]) {
        for (id, c) in done { items[id] = c; inFlight.remove(id) }
        busy = !inFlight.isEmpty
        rebuild(); save()
    }

    private func rebuild() {
        var all: [UInt64: CellVisit] = [:]
        for (_, m) in items {
            let part = Dictionary(uniqueKeysWithValues: m.compactMap { (k, v) in UInt64(k, radix: 16).map { ($0, v) } })
            ExploreEngine.merge(&all, part)
        }
        lodCache = [:]
        cells = all
    }

    private func save() {
        let c = Cache(version: ExploreRules.version, items: items)
        let url = Self.url
        Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(c) { try? d.write(to: url, options: .atomic) } }
    }

    // MARK: Çizim yardımcıları
    func center(_ id: UInt64) -> (lat: Double, lon: Double)? {
        if let c = centerCache[id] { return c }
        guard let c = HexGrid.center(id) else { return nil }
        centerCache[id] = c; return c
    }

    /// Daha iri çözünürlükte gruplanmış hücreler (uzaktan bakınca binlerce altıgen çizilmesin)
    func lod(_ res: Int) -> [UInt64: Agg] {
        if res >= HexGrid.resolution { return cells.mapValues { Agg(count: 1, last: $0.last) } }
        if let c = lodCache[res] { return c }
        var out: [UInt64: Agg] = [:]
        for (id, v) in cells {
            guard let p = HexGrid.parent(id, resolution: res) else { continue }
            if var a = out[p] { a.count += 1; a.last = max(a.last, v.last); out[p] = a } else { out[p] = Agg(count: 1, last: v.last) }
        }
        lodCache[res] = out
        return out
    }

    /// Tüm hücreleri kapsayan bölge (yoksa nil)
    var bounds: MKCoordinateRegion? {
        var minLa = 90.0, maxLa = -90.0, minLo = 180.0, maxLo = -180.0
        for id in cells.keys {
            guard let c = center(id) else { continue }
            minLa = min(minLa, c.lat); maxLa = max(maxLa, c.lat); minLo = min(minLo, c.lon); maxLo = max(maxLo, c.lon)
        }
        guard minLa <= maxLa else { return nil }
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (minLa + maxLa) / 2, longitude: (minLo + maxLo) / 2),
                                  span: MKCoordinateSpan(latitudeDelta: max(0.01, (maxLa - minLa) * 1.4), longitudeDelta: max(0.01, (maxLo - minLo) * 1.4)))
    }
}

extension Activity {
    /// Harita paylaşım seçimi. Bu özellikten önce kaydedilmiş aktivitelerde yoktur: "sadece ben" sayılır (yalnızca cihazda).
    var shareMode: ShareMode { share ?? .personal }
}

// MARK: Keşif ekranı

private struct HexItem: Identifiable {
    let id: UInt64
    let coords: [CLLocationCoordinate2D]
    let fresh: Bool
}
/// Uzaktan bakışta altıgenler çok küçüldüğünden her grup sabit boyutlu bir nokta olarak gösterilir (altıgenler hiçbir zaman büyümez)
private struct DotItem: Identifiable {
    let id: UInt64
    let coord: CLLocationCoordinate2D
    let fresh: Bool
}

struct ExploreView: View {
    @AppStorage("lang") private var langPref = "auto"
    @ObservedObject var store: ExploreStore
    @Environment(\.dismiss) private var dismiss
    @State private var cam: MapCameraPosition = .automatic
    @State private var region: MKCoordinateRegion?
    @State private var items: [HexItem] = []
    @State private var dots: [DotItem] = []
    @State private var boundaryCache: [UInt64: [CLLocationCoordinate2D]] = [:]

    private let tint = Color(red: 0.18, green: 0.78, blue: 0.72)

    var body: some View {
        ZStack(alignment: .bottom) {
            Map(position: $cam) {
                UserAnnotation()
                ForEach(items) { it in
                    MapPolygon(coordinates: it.coords)
                        .foregroundStyle(tint.opacity(it.fresh ? 0.55 : 0.38))
                        .stroke(tint.opacity(0.8), lineWidth: 0.8)
                }
                ForEach(dots) { d in
                    Annotation("", coordinate: d.coord, anchor: .center) {
                        Circle().fill(tint.opacity(d.fresh ? 0.95 : 0.7)).frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 0.5))
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .environment(\.colorScheme, .dark)
            .onMapCameraChange(frequency: .onEnd) { ctx in region = ctx.region; refresh() }
            .ignoresSafeArea()

            VStack(spacing: 12) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                            .frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
                    }.accessibilityLabel(L("Kapat"))
                    Spacer()
                    if store.busy { ProgressView().tint(Theme.text).padding(10).background(.ultraThinMaterial, in: Circle()) }
                    Button { if let b = store.bounds { withAnimation { cam = .region(b) } } } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                            .frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
                    }.accessibilityLabel(L("Hepsini göster"))
                    Button { withAnimation { cam = .userLocation(fallback: .automatic) } } label: {
                        Image(systemName: "location.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                            .frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
                    }.accessibilityLabel(L("Konumum"))
                }.padding(.horizontal, 16).padding(.top, 8)
                Spacer()
                statsPanel
            }
        }
        .background(Theme.bg)
        .onAppear { cam = .userLocation(fallback: store.bounds.map { .region($0) } ?? .automatic); refresh() }
        .onChange(of: store.cells.count) { _, _ in boundaryCache = [:]; refresh() }
    }

    private var statsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L("Keşif"), systemImage: "map.fill").font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                Spacer()
                Text(LF("%d aktivite", store.activityCount)).font(.caption.weight(.semibold)).foregroundStyle(Theme.text2)
            }
            if store.cellCount == 0 {
                Text(store.busy ? L("Rotalar işleniyor…") : L("Henüz keşfedilmiş yer yok. Aktivite kaydedince yürüdüğün yerler burada açılır; her aktivite için haritaya işlensin mi diye seçebilirsin.")).font(.subheadline).foregroundStyle(Theme.text2)
            } else {
                HStack(alignment: .top) {
                    StatCell(label: L("Keşfedilen alan"), value: Fmt.num(Units.imperial ? store.areaKm2 * 0.386102 : store.areaKm2, store.areaKm2 < 10 ? 2 : 1), unit: Units.imperial ? "mi²" : "km²", tint: tint, big: true)
                    StatCell(label: L("Hücre"), value: store.cellCount.formatted(.number.locale(AppLang.locale)), big: true)
                    StatCell(label: L("Bu hafta yeni"), value: "+\(store.newThisWeek)", tint: Theme.acc, big: true)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    /// Altıgenler her zaman aynı gerçek boyutta (≈ 43 m) çizilir; yalnızca yakından bakınca görünürler.
    /// Uzaktan bakınca altıgen yerine sabit boyutlu noktalar gösterilir, böylece harita küçüldükçe işaretler büyümez.
    private func refresh() {
        guard let r = region else { items = []; dots = []; return }
        let span = r.span.latitudeDelta
        let pad = 1.25
        func inView(_ id: UInt64) -> Bool {
            guard let c = store.center(id) else { return false }
            return abs(c.lat - r.center.latitude) <= r.span.latitudeDelta / 2 * pad && abs(c.lon - r.center.longitude) <= r.span.longitudeDelta / 2 * pad
        }
        let now = Date().timeIntervalSince1970
        if span <= 0.05 {
            let visible = store.cells.filter { inView($0.key) }
            if visible.count <= 3000 {
                dots = []
                items = visible.map { id, v in
                    let coords: [CLLocationCoordinate2D]
                    if let c = boundaryCache[id] { coords = c } else {
                        coords = HexGrid.boundary(id).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                        boundaryCache[id] = coords
                    }
                    return HexItem(id: id, coords: coords, fresh: now - v.last < 7 * 86_400)
                }
                return
            }
        }
        // Nokta kipi: gruplama çözünürlüğü uzaklığa göre; en fazla ~1200 nokta
        var res = span < 0.5 ? 9 : span < 3 ? 7 : 5
        var visible = store.lod(res).filter { inView($0.key) }
        while visible.count > 1200, res > 3 {
            res -= 2
            visible = store.lod(res).filter { inView($0.key) }
        }
        items = []
        dots = visible.compactMap { id, agg in
            guard let c = store.center(id) else { return nil }
            return DotItem(id: id, coord: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon), fresh: now - agg.last < 7 * 86_400)
        }
    }
}

/// Özet'te Keşif özet kartı
struct ExploreCard: View {
    @ObservedObject var store: ExploreStore
    let open: () -> Void
    private let tint = Color(red: 0.18, green: 0.78, blue: 0.72)
    var body: some View {
        Button(action: open) {
            Panel {
                HStack(spacing: 12) {
                    Image(systemName: "map.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(tint)
                        .frame(width: 42, height: 42).background(tint.opacity(0.16), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Keşif")).font(.headline).foregroundStyle(Theme.text)
                        Text(store.cellCount == 0 ? L("Yürüdüğün yerler haritada açılır")
                             : LF("%@ keşfedildi · bu hafta +%d", "\(Fmt.num(Units.imperial ? store.areaKm2 * 0.386102 : store.areaKm2, store.areaKm2 < 10 ? 2 : 1)) \(Units.imperial ? "mi²" : "km²")", store.newThisWeek))
                            .font(.subheadline).foregroundStyle(Theme.text2)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.text3)
                }
            }
        }.buttonStyle(.plain)
    }
}
