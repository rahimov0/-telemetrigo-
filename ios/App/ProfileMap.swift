import SwiftUI
import MapKit
import KrovaCore

/// Profil haritası: gidilen yerlerin altıgen haritası. Kendi profilinde ince (res 12) hücreler,
/// başkasının profilinde takipçilere açılan kaba (res 10) hücreler gösterilir. Uzaklaştıkça hücreler birleşir.
struct HexMapPanel: View {
    let sport: Set<UInt64>
    let drive: Set<UInt64>
    let baseRes: Int
    var tint: Color
    var note: String? = nil
    var emptyTitle: String
    var emptyText: String
    var loading = false

    @State private var group: ActivityGroup = .sport
    @State private var camera: MapCameraPosition = .automatic
    @State private var region: MKCoordinateRegion?
    @State private var hexes: [LayerHex] = []
    @State private var lods: [Int: Set<UInt64>] = [:]
    @State private var centers: [UInt64: CLLocationCoordinate2D] = [:]
    @State private var shapes: [UInt64: [CLLocationCoordinate2D]] = [:]

    private var base: Set<UInt64> { group == .sport ? sport : drive }
    /// H3 ortalama hücre alanı (km²)
    private var areaKm2: Double {
        let per: [Int: Double] = [12: 0.0003071, 11: 0.0021496, 10: 0.0150475, 9: 0.1053325]
        return Double(base.count) * (per[baseRes] ?? 0.0003071)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !sport.isEmpty && !drive.isEmpty {
                PillTabs(selection: $group, options: [(.sport, L("Spor")), (.drive, L("Sürüş"))])
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity).frame(height: 300)
            } else if base.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "map").font(.system(size: 34)).foregroundStyle(Theme.text3)
                    Text(emptyTitle).font(.headline).foregroundStyle(Theme.text)
                    Text(emptyText).font(.subheadline).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(.vertical, 36).padding(.horizontal, 20)
            } else {
                map
                HStack(spacing: 6) {
                    Image(systemName: "hexagon.fill").foregroundStyle(tint)
                    Text(LF("Yaklaşık %@ km²", Fmt.num(areaKm2, areaKm2 < 10 ? 2 : 1))).foregroundStyle(Theme.text)
                    Spacer()
                    Text(group == .sport ? L("Spor") : L("Sürüş")).foregroundStyle(Theme.text3)
                }.font(.footnote.weight(.semibold)).padding(.horizontal, 4)
                if let note { Text(note).font(.caption).foregroundStyle(Theme.text3).padding(.horizontal, 4) }
            }
        }
        .onAppear { if sport.isEmpty && !drive.isEmpty { group = .drive }; reset() }
        .onChange(of: group) { _, _ in reset() }
        .onChange(of: sport.count + drive.count * 7) { _, _ in reset() }
    }

    private var map: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom]) {
            ForEach(hexes) { h in
                MapPolygon(coordinates: h.coords).foregroundStyle(h.color.opacity(0.42)).stroke(h.color.opacity(0.85), lineWidth: 0.8)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .environment(\.colorScheme, .dark)
        .onMapCameraChange(frequency: .onEnd) { ctx in region = ctx.region; draw() }
        .frame(height: 420)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func reset() {
        lods = [:]; hexes = []
        guard let b = bounds(base) else { return }
        region = b
        camera = .region(b)
        draw()
    }

    private func center(_ id: UInt64) -> CLLocationCoordinate2D? {
        if let c = centers[id] { return c }
        guard let c = HexGrid.center(id) else { return nil }
        let v = CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon); centers[id] = v; return v
    }
    private func shape(_ id: UInt64) -> [CLLocationCoordinate2D] {
        if let s = shapes[id] { return s }
        let s = HexGrid.boundary(id).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        shapes[id] = s; return s
    }
    private func lod(_ res: Int) -> Set<UInt64> {
        if res >= baseRes { return base }
        if let c = lods[res] { return c }
        let s = Set(base.compactMap { HexGrid.parent($0, resolution: res) })
        lods[res] = s; return s
    }
    private func bounds(_ cells: Set<UInt64>) -> MKCoordinateRegion? {
        var a = 90.0, b = -90.0, c = 180.0, d = -180.0
        for id in cells { guard let p = center(id) else { continue }; a = min(a, p.latitude); b = max(b, p.latitude); c = min(c, p.longitude); d = max(d, p.longitude) }
        guard a <= b else { return nil }
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (a + b) / 2, longitude: (c + d) / 2),
                                  span: MKCoordinateSpan(latitudeDelta: max(0.012, (b - a) * 1.35), longitudeDelta: max(0.012, (d - c) * 1.35)))
    }

    /// Görünen bölgede, yakınlığa göre uygun çözünürlükte en çok ~1500 altıgen çiz
    private func draw() {
        guard let r = region else { return }
        let span = r.span.latitudeDelta
        var res = min(baseRes, span < 0.03 ? 12 : span < 0.08 ? 11 : span < 0.3 ? 10 : span < 0.8 ? 9 : span < 2.5 ? 8 : span < 8 ? 7 : 6)
        func inView(_ id: UInt64) -> Bool {
            guard let c = center(id) else { return false }
            return abs(c.latitude - r.center.latitude) <= r.span.latitudeDelta * 0.65 && abs(c.longitude - r.center.longitude) <= r.span.longitudeDelta * 0.65
        }
        var visible = lod(res).filter(inView)
        while visible.count > 1500, res > 4 { res -= 1; visible = lod(res).filter(inView) }
        hexes = visible.map { LayerHex(id: $0, coords: shape($0), color: tint, strong: false) }
    }
}

/// Kendi profilindeki harita sekmesi
struct MyProfileMap: View {
    @ObservedObject var store: ExploreStore
    @ObservedObject var account: AccountStore
    var body: some View {
        HexMapPanel(sport: Set(store.cells(in: .sport).keys), drive: Set(store.cells(in: .drive).keys), baseRes: HexGrid.resolution,
                    tint: account.profile.map { Color(hex: $0.color) } ?? Theme.acc,
                    note: account.profile != nil ? L("Takipçilerin bu haritanın kaba hâlini görür. Ev ve iş konumun görünmesin diye her aktivitenin ilk ve son 300 metresi onlara gösterilmez.") : nil,
                    emptyTitle: L("Henüz harita yok"),
                    emptyText: L("GPS ile kaydettiğin aktivitelerde geçtiğin yerler burada birikir. Elle girilen aktiviteler haritaya işlenmez."))
    }
}

/// Başkasının profilindeki harita sekmesi (takipçiye açılan kaba hücreler)
struct PlayerProfileMap: View {
    @ObservedObject var account: AccountStore
    let uid: String
    let color: String
    @State private var sport = Set<UInt64>()
    @State private var drive = Set<UInt64>()
    @State private var loaded = false
    var body: some View {
        HexMapPanel(sport: sport, drive: drive, baseRes: ExploreStore.followerRes, tint: Color(hex: color),
                    emptyTitle: L("Henüz harita yok"), emptyText: L("Bu kişinin paylaşılmış bir haritası yok."), loading: !loaded)
            .task(id: uid) {
                let rows = await account.personalCells(of: uid)
                sport = Set(rows.filter { $0.grp == 0 }.map(\.cell)); drive = Set(rows.filter { $0.grp == 1 }.map(\.cell)); loaded = true
            }
    }
}
