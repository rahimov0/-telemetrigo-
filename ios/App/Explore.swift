import SwiftUI
import MapKit
import Combine
import KrovaCore

/// Keşif: yürünen yerlerin altıgen hücre haritası. Kaynak veri her zaman aktivitelerin rota noktalarıdır;
/// hücreler bunlardan türetilir ve önbelleğe yazılır (kural sürümü değişirse önbellek atılıp yeniden üretilir).
final class ExploreStore: ObservableObject {
    /// Ekranda gösterilen katmanın hücreleri (spor ya da sürüş)
    @Published private(set) var cells: [UInt64: CellVisit] = [:]
    /// Gösterilen katman: spor (yürüyüş, koşu, tırmanış, bisiklet) ya da sürüş (motor, araç). Sürüş yalnızca kişiseldir.
    @Published var layer: ActivityGroup = .sport { didSet { if layer != oldValue { lodCache = [:]; cells = layer == .sport ? sportCells : driveCells } } }
    @Published private(set) var hasDrive = false
    @Published private(set) var groupOf: [String: ActivityGroup] = [:]
    var activityCount: Int { groupOf.values.filter { $0 == layer }.count }
    private var sportCells: [UInt64: CellVisit] = [:]
    private var driveCells: [UInt64: CellVisit] = [:]
    @Published private(set) var busy = false
    /// Herkese açık aktivitelerin hücre kümesi değiştikçe artar (sunucu eşitlemesi bunu izler)
    @Published private(set) var sharedRevision = 0
    /// Hücre kümesi her yeniden kurulduğunda artar (profil haritası eşitlemesi izler)
    @Published private(set) var revision = 0
    private var sharedIDs = Set<String>()

    private var items: [String: [String: CellVisit]] = [:]   // aktivite → hücre (onaltılık) → ziyaret
    private var inFlight = Set<String>()
    private var lodCache: [Int: [UInt64: Agg]] = [:]
    private var lodCacheOther: [Int: [UInt64: Agg]] = [:]
    private var centerCache: [UInt64: (lat: Double, lon: Double)] = [:]

    struct Agg { var count: Int; var last: Double }

    private struct Cache: Codable { var version: Int; var items: [String: [String: CellVisit]] }
    /// Aktiviteler klasörüne yazılmaz: orası yalnızca aktivite kayıtlarını okur
    private static let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("kesif-onbellek.json")

    init() {
        if let d = try? Data(contentsOf: Self.url), let c = try? JSONDecoder().decode(Cache.self, from: d), c.version == ExploreRules.version {
            items = c.items
        }
        if QA.has("-qaSeedMap") { qaSeed() }
        rebuild()
    }

    /// QA (yalnızca simülatör denetimi): İstanbul'da örnek bir koşu ve bir motor sürüşü hücreleri
    private func qaSeed() {
        func track(_ pts: [(Double, Double)], speed: Double, kind: ActivityKind) -> [String: CellVisit] {
            var fixes: [Fix] = [], t = Date().timeIntervalSince1970 - 86_400
            for i in 1..<pts.count {
                let (a, b) = (pts[i - 1], pts[i])
                let d = Self.meters((a.0, a.1), (b.0, b.1)), n = max(1, Int(d / (speed * 2)))
                for k in 0..<n {
                    let f = Double(k) / Double(n)
                    fixes.append(Fix(t: t, lat: a.0 + (b.0 - a.0) * f, lon: a.1 + (b.1 - a.1) * f, hAcc: 5, speed: speed)); t += 2
                }
            }
            return Dictionary(uniqueKeysWithValues: ExploreEngine.cells(from: fixes, kind: kind).map { (String($0.key, radix: 16), $0.value) })
        }
        let run = [(40.9905, 29.0230), (40.9870, 29.0280), (40.9820, 29.0330), (40.9770, 29.0360), (40.9730, 29.0420), (40.9760, 29.0480), (40.9820, 29.0450), (40.9880, 29.0380), (40.9905, 29.0230)]
        let moto = [(41.0080, 28.9780), (41.0250, 28.9740), (41.0420, 29.0050), (41.0650, 29.0330), (41.0850, 29.0560), (41.1050, 29.0560)]
        items["qa-run"] = track(run, speed: 3, kind: .run)
        items["qa-moto"] = track(moto, speed: 15, kind: .motorcycle)
        groupOf["qa-run"] = .sport; groupOf["qa-moto"] = .drive
    }

    /// Herkese açık aktivitelerde geçilen hücreler (yalnızca bunlar sunucuya gider)
    /// Her herkese açık aktivite için hücreler: [onaltılık kimlik, ilk, son geçiş]. Sunucu doğrular ve kuşatmayı kendisi hesaplar.
    var sharedActivities: [(id: String, cells: [[Any]])] {
        sharedIDs.sorted().map { id in
            (id, (items[id] ?? [:]).map { [$0.key, $0.value.first, $0.value.last] as [Any] })
        }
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
        var newGroups = Dictionary(uniqueKeysWithValues: wanted.map { ($0.id, $0.type.kind.group) })
        if QA.has("-qaSeedMap") { newGroups["qa-run"] = .sport; newGroups["qa-moto"] = .drive }
        let groupsChanged = newGroups != groupOf
        groupOf = newGroups
        // Yalnızca yürüyerek yapılanlar ortak haritaya gider (shareMode bisiklet ve sürüşte "herkese açık"ı zaten kişisele indirir)
        let newShared = Set(wanted.filter { $0.shareMode == .shared && ExploreRules.competes($0.type.kind) }.map(\.id))
        if newShared != sharedIDs { sharedIDs = newShared; sharedRevision += 1 }
        var changed = groupsChanged
        for k in Array(items.keys) where !ids.contains(k) && !k.hasPrefix("qa-") { items[k] = nil; changed = true }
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
        sharedRevision += 1
        busy = !inFlight.isEmpty
        rebuild(); save()
    }

    private func rebuild() {
        var sport: [UInt64: CellVisit] = [:], drive: [UInt64: CellVisit] = [:]
        for (id, m) in items {
            let part = Dictionary(uniqueKeysWithValues: m.compactMap { (k, v) in UInt64(k, radix: 16).map { ($0, v) } })
            if groupOf[id] == .drive { ExploreEngine.merge(&drive, part) } else { ExploreEngine.merge(&sport, part) }
        }
        lodCache = [:]; lodCacheOther = [:]
        sportCells = sport; driveCells = drive
        hasDrive = !drive.isEmpty
        if layer == .drive && drive.isEmpty { layer = .sport }
        cells = layer == .sport ? sport : drive
        revision += 1
    }

    /// Takipçilere gösterilecek profil haritası: kaba çözünürlük (res 10, ~15 bin m²) ve her aktivitenin başı/sonu
    /// (ilk ve son geçilen hücreye 300 m'den yakın olanlar) çıkarılmış. Ev/iş konumu böylece görünmez.
    static let followerRes = 10
    func followerCells() -> [(cell: Int64, grp: Int16)] {
        var out = Set<String>(), list: [(Int64, Int16)] = []
        for (id, m) in items {
            let grp: Int16 = groupOf[id] == .drive ? 1 : 0
            let cells = m.compactMap { (k, v) in UInt64(k, radix: 16).map { ($0, v) } }
            guard let start = cells.min(by: { $0.1.first < $1.1.first })?.0, let end = cells.max(by: { $0.1.last < $1.1.last })?.0,
                  let s = center(start), let e = center(end) else { continue }
            for (c, _) in cells {
                guard let p = center(c) else { continue }
                if Self.meters(p, s) < 300 || Self.meters(p, e) < 300 { continue }
                guard let parent = HexGrid.parent(c, resolution: Self.followerRes) else { continue }
                let key = "\(grp)-\(parent)"
                if out.insert(key).inserted { list.append((Int64(bitPattern: parent), grp)) }
            }
        }
        return list.sorted { ($0.1, $0.0) < ($1.1, $1.0) }
    }
    private static func meters(_ a: (lat: Double, lon: Double), _ b: (lat: Double, lon: Double)) -> Double {
        let dLat = (b.lat - a.lat) * .pi / 180, dLon = (b.lon - a.lon) * .pi / 180
        let x = sin(dLat / 2) * sin(dLat / 2) + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 6_371_000 * 2 * atan2(sqrt(x), sqrt(1 - x))
    }

    /// Belirli bir katmanın hücreleri (kayıt ekranı, kendi türünün katmanını gösterir)
    func cells(in g: ActivityGroup) -> [UInt64: CellVisit] { g == .sport ? sportCells : driveCells }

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
    func lod(_ res: Int, in g: ActivityGroup? = nil) -> [UInt64: Agg] {
        let group = g ?? layer
        let src = cells(in: group)
        if res >= HexGrid.resolution { return src.mapValues { Agg(count: 1, last: $0.last) } }
        let isShown = group == layer
        if let c = (isShown ? lodCache[res] : lodCacheOther[res]) { return c }
        var out: [UInt64: Agg] = [:]
        for (id, v) in src {
            guard let p = HexGrid.parent(id, resolution: res) else { continue }
            if var a = out[p] { a.count += 1; a.last = max(a.last, v.last); out[p] = a } else { out[p] = Agg(count: 1, last: v.last) }
        }
        if isShown { lodCache[res] = out } else { lodCacheOther[res] = out }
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
    var shareMode: ShareMode { ExploreRules.clamp(share ?? .personal, type.kind) }
}

// MARK: Keşif ekranı

private struct HexItem: Identifiable {
    let id: UInt64
    let coords: [CLLocationCoordinate2D]
    let fresh: Bool
}
private struct OtherHex: Identifiable {
    let id: UInt64
    let coords: [CLLocationCoordinate2D]
    let color: Color
    let shielded: Bool
    let enclosed: Bool
}
private struct OtherDot: Identifiable {
    let id: UInt64
    let coord: CLLocationCoordinate2D
    let color: Color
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
    @State private var cam: MapCameraPosition = .automatic
    @State private var region: MKCoordinateRegion?
    @State private var items: [HexItem] = []
    @State private var dots: [DotItem] = []
    @State private var boundaryCache: [UInt64: [CLLocationCoordinate2D]] = [:]
    @State private var showAll = false
    @State private var others: [UInt64: AccountStore.OtherCell] = [:]
    @State private var otherHex: [OtherHex] = []
    @State private var otherDots: [OtherDot] = []
    @State private var selected: AccountStore.OtherCell?
    @State private var zoomHint = false
    @State private var othersLoaded = false
    @State private var stats: MyStats?
    @State private var arena = false
    @State private var showMapSettings = false
    @State private var unread = 0
    @AppStorage("feedSeen") private var feedSeen = 0.0
    @State private var fetchTask: Task<Void, Never>?

    @ObservedObject var account: AccountStore
    /// Girişliyse seçtiğin harita rengi; değilse varsayılan turkuaz
    private var tint: Color { account.profile.map { Color(hex: $0.color) } ?? Color(red: 0.18, green: 0.78, blue: 0.72) }

    var body: some View {
        ZStack(alignment: .bottom) {
            MapReader { proxy in
            Map(position: $cam) {
                UserAnnotation()
                ForEach(otherHex) { o in
                    MapPolygon(coordinates: o.coords).foregroundStyle(o.color.opacity(o.shielded ? 0.75 : (o.enclosed ? 0.22 : 0.45))).stroke(o.shielded ? Color.white.opacity(0.9) : o.color.opacity(0.9), lineWidth: o.shielded ? 1.4 : 0.8)
                }
                ForEach(otherDots) { d in
                    Annotation("", coordinate: d.coord, anchor: .center) { Circle().fill(d.color.opacity(0.85)).frame(width: 7, height: 7) }
                }
                ForEach(showAll ? [] : items) { it in
                    MapPolygon(coordinates: it.coords)
                        .foregroundStyle(tint.opacity(it.fresh ? 0.55 : 0.38))
                        .stroke(tint.opacity(0.8), lineWidth: 0.8)
                }
                ForEach(showAll ? [] : dots) { d in
                    Annotation("", coordinate: d.coord, anchor: .center) {
                        Circle().fill(tint.opacity(d.fresh ? 0.95 : 0.75)).frame(width: 7, height: 7)
                            
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .environment(\.colorScheme, .dark)
            .onMapCameraChange(frequency: .onEnd) { ctx in region = ctx.region; refresh() }
            .onTapGesture { pt in
                guard showAll, let c = proxy.convert(pt, from: .local), let id = HexGrid.cell(lat: c.latitude, lon: c.longitude), let o = others[id], o.user_id != account.userIdValue else { return }
                selected = o
            }
            }
            .ignoresSafeArea()

            VStack(spacing: 12) {
                HStack(alignment: .top) {
                    if account.signedIn { modeSwitch }
                    Spacer()
                    VStack(spacing: 10) {
                        if store.busy { ProgressView().tint(Theme.text).frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()) }
                        mapButton("arrow.up.left.and.arrow.down.right", L("Hepsini göster")) { if let b = store.bounds { withAnimation { cam = .region(b) } } }
                        mapButton("location.fill", L("Konumum")) { withAnimation { cam = .userLocation(fallback: .automatic) } }
                    }
                }.padding(.horizontal, 16).padding(.top, 8)
                Spacer()
                statsPanel
            }
        }
        .task(id: arena) { await refreshUnread(); if !arena { stats = await account.myStats() } }
        .task(id: showAll) { if showAll { stats = await account.myStats() } }
        .sheet(isPresented: $arena) {
            ArenaSheet(account: account) { id in
                if let c = HexGrid.center(id) {
                    showAll = true
                    withAnimation { cam = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon), span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006))) }
                }
            }.modifier(AppearanceScheme())
        }
        .sheet(isPresented: $showMapSettings) { MapSettingsSheet(account: account).modifier(AppearanceScheme()) }
        .sheet(item: $selected) { o in PlayerCard(account: account, cell: o).presentationDetents([.height(390)]).environment(\.colorScheme, .dark) }
        .background(Theme.bg)
        .onAppear { cam = .userLocation(fallback: store.bounds.map { .region($0) } ?? .automatic); refresh() }
        .onChange(of: store.cells.count) { _, _ in boundaryCache = [:]; refresh() }
        .onChange(of: store.layer) { _, _ in refresh(); if let b = store.bounds { withAnimation { cam = .region(b) } } }
    }

    private var modeSwitch: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { all in
                HStack(spacing: 6) {
                    Image(systemName: all ? "person.2.fill" : "figure.walk").font(.system(size: 13, weight: .bold))
                    Text(all ? L("Herkes") : L("Benim")).font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(showAll == all ? Theme.onAcc : Theme.text)
                .padding(.horizontal, 16).frame(height: 40)
                .background(showAll == all ? tint : Color.clear, in: Capsule())
                .contentShape(Capsule())
                .onTapGesture { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { showAll = all }; refresh() }
            }
        }
        .padding(3).background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
    private func mapButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                .frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.08), lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
    private func tile(_ icon: String, _ value: String, _ label: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(c)
            Text(value).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Theme.text)
            Text(label).font(.caption.weight(.medium)).foregroundStyle(Theme.text2).lineLimit(1)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(c.opacity(0.13), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var statsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showAll { arenaPanel } else { personalPanel }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
        .padding(.horizontal, 12).padding(.bottom, 8 + Theme.tabBarSpace)
    }

    @ViewBuilder private var gearButton: some View {
        if account.profile != nil {
            Button { showMapSettings = true } label: {
                Image(systemName: "gearshape.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    .frame(width: 30, height: 30).background(Color.white.opacity(0.1), in: Circle())
            }.buttonStyle(.plain).accessibilityLabel(L("Harita ayarları"))
        }
    }

    /// "Benim": yalnızca kendi keşfin (hesap gerekmez)
    @ViewBuilder private var personalPanel: some View {
        HStack {
            Label(L("Keşfim"), systemImage: "map.fill").font(.headline).foregroundStyle(Theme.text)
            Spacer()
            Text(LF("%d aktivite", store.activityCount)).font(.caption.weight(.semibold)).foregroundStyle(Theme.text2)
                .padding(.horizontal, 10).frame(height: 26).background(Color.white.opacity(0.08), in: Capsule())
            gearButton
        }
        if store.hasDrive {
            PillTabs(selection: $store.layer, options: [(.sport, L("Spor")), (.drive, L("Sürüş"))])
        }
        if store.cellCount == 0 {
            Text(store.busy ? L("Rotalar işleniyor…") : L("Henüz keşfedilmiş yer yok. Aktivite kaydedince gittiğin yerler burada açılır; her aktivite için haritaya işlensin mi diye seçebilirsin.")).font(.subheadline).foregroundStyle(Theme.text2)
        } else {
            HStack(spacing: 10) {
                tile("map", Fmt.num(Units.imperial ? store.areaKm2 * 0.386102 : store.areaKm2, store.areaKm2 < 10 ? 2 : 1) + (Units.imperial ? " mi²" : " km²"), store.layer == .drive ? L("Gidilen alan") : L("Keşfedilen alan"), tint)
                tile("hexagon.fill", store.cellCount.formatted(.number.locale(AppLang.locale)), L("Hücre"), Color(red: 0.38, green: 0.65, blue: 0.98))
                tile("flame.fill", "+\(store.newThisWeek)", L("Bu hafta yeni"), Theme.acc)
            }
        }
    }

    /// "Herkes": alan oyunu (kendi sahip olduğun alanlar, sıra ve bu bölgedeki hareket)
    @ViewBuilder private var arenaPanel: some View {
        HStack {
            Label(L("Alan oyunu"), systemImage: "hexagon.fill").font(.headline).foregroundStyle(Theme.text)
            Spacer()
            if account.profile != nil {
                Button { arena = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trophy.fill").font(.system(size: 12, weight: .bold))
                        Text(L("Sıralama ve akış")).font(.caption.weight(.semibold))
                        if unread > 0 { Text("\(min(unread, 99))").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18).background(Color.red, in: Capsule()) }
                    }
                    .foregroundStyle(Theme.text).padding(.horizontal, 12).frame(height: 30).background(Color.white.opacity(0.1), in: Capsule())
                }.buttonStyle(.plain)
            }
            gearButton
        }
        if account.profile == nil {
            Text(L("Alan oyununa katılmak için Profil sekmesinden hesabını tamamla.")).font(.subheadline).foregroundStyle(Theme.text2)
        } else {
            HStack(spacing: 10) {
                tile("hexagon.fill", "\(stats?.owned ?? 0)", L("alanın"), tint)
                tile("shield.fill", "\(stats?.shielded ?? 0)", L("kalkanlı"), Color(red: 0.38, green: 0.65, blue: 0.98))
                tile("trophy.fill", stats?.rank.map { "#\($0)" } ?? "–", L("sıran"), Theme.acc)
            }
            Label(regionNote, systemImage: zoomHint ? "plus.magnifyingglass" : "mappin.and.ellipse").font(.footnote).foregroundStyle(Theme.text2)
            if (stats?.owned ?? 0) == 0 {
                Text(L("İlk alanını almak için bir aktiviteyi \"Herkese açık\" kaydet.")).font(.footnote.weight(.semibold)).foregroundStyle(tint)
            }
        }
    }
    /// Görünen bölgede kaç alan ve oyuncu var
    private var regionNote: String {
        if zoomHint { return L("Başkalarının alanlarını görmek için haritayı yakınlaştır") }
        if !othersLoaded { return L("Bölge yükleniyor…") }
        if others.isEmpty { return L("Bu bölgede henüz kimse alan almamış") }
        let players = Set(others.values.map(\.user_id)).count
        return LF("Bu bölgede %d alan, %d oyuncu", others.count, players)
    }

    /// Altıgenler her zaman aynı gerçek boyutta (≈ 43 m) çizilir; yalnızca yakından bakınca görünürler.
    /// Uzaktan bakınca altıgen yerine sabit boyutlu noktalar gösterilir, böylece harita küçüldükçe işaretler büyümez.
    private func refreshUnread() async {
        guard account.signedIn, account.profile != nil else { unread = 0; return }
        let items = await account.feed()
        unread = items.filter { !$0.mine && ($0.date?.timeIntervalSince1970 ?? 0) > feedSeen }.count
    }

    private func refreshOthers() {
        guard showAll, let r = region else { otherHex = []; otherDots = []; zoomHint = false; fetchTask?.cancel(); return }
        let span = r.span.latitudeDelta
        guard span <= 0.4 else { otherHex = []; otherDots = []; others = [:]; zoomHint = true; return }
        zoomHint = false
        othersLoaded = false
        // Görünen alanı kapsayan çözünürlük-7 üst hücreleri
        var parents = Set<UInt64>()
        for i in 0...9 { for j in 0...9 {
            let la = r.center.latitude + (Double(i) / 9 - 0.5) * r.span.latitudeDelta * 1.2
            let lo = r.center.longitude + (Double(j) / 9 - 0.5) * r.span.longitudeDelta * 1.2
            if let c = HexGrid.cell(lat: la, lon: lo), let p = HexGrid.parent(c, resolution: 7) { parents.insert(p) }
        } }
        fetchTask?.cancel()
        let list = Array(parents.prefix(60))
        fetchTask = Task {
            let res = await account.fetchOthers(parents: list)
            if Task.isCancelled { return }
            var map: [UInt64: AccountStore.OtherCell] = [:]
            for o in res { map[UInt64(bitPattern: o.cell)] = o }
            others = map
            othersLoaded = true
            func color(_ o: AccountStore.OtherCell) -> Color { Color(hex: o.profiles?.color ?? "#9CA3AF") }
            if span <= 0.03, map.count <= 3000 {
                otherDots = []
                otherHex = map.map { id, o in
                    let coords = HexGrid.boundary(id).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                    return OtherHex(id: id, coords: coords, color: color(o), shielded: o.shielded, enclosed: o.enclosed)
                }
            } else {
                otherHex = []
                otherDots = map.prefix(1500).compactMap { id, o in
                    guard let c = HexGrid.center(id) else { return nil }
                    return OtherDot(id: id, coord: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon), color: color(o))
                }
            }
        }
    }

    private func refresh() {
        refreshOthers()
        guard let r = region else { items = []; dots = []; return }
        let span = r.span.latitudeDelta
        let pad = 1.25
        func inView(_ id: UInt64) -> Bool {
            guard let c = store.center(id) else { return false }
            return abs(c.lat - r.center.latitude) <= r.span.latitudeDelta / 2 * pad && abs(c.lon - r.center.longitude) <= r.span.longitudeDelta / 2 * pad
        }
        let now = Date().timeIntervalSince1970
        if span <= 0.03 {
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
        // Uzak görünüm: her hücre sabit boyutlu bir nokta; komşu noktalar birbirine değdiği için yürünen yol kesintisiz iz gibi görünür.
        // Çok fazla hücre varsa en ince çözünürlükten başlayıp nokta sayısı ~1500'e inene kadar kademeli birleştirilir.
        var res = span < 0.05 ? 12 : span < 0.2 ? 11 : span < 0.5 ? 10 : span < 1 ? 9 : span < 3 ? 7 : 5
        var visible = store.lod(res).filter { inView($0.key) }
        while visible.count > 1500, res > 3 {
            res -= 1
            visible = store.lod(res).filter { inView($0.key) }
        }
        items = []
        dots = visible.compactMap { id, agg in
            guard let c = store.center(id) else { return nil }
            return DotItem(id: id, coord: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon), fresh: now - agg.last < 7 * 86_400)
        }
    }
}


extension AccountStore.OtherCell: Identifiable { var id: Int64 { cell } }

/// Haritada bir alana dokununca açılan oyuncu kartı: ad (ya da anonim), takip, engelle, şikâyet
struct PlayerCard: View {
    @ObservedObject var account: AccountStore
    let cell: AccountStore.OtherCell
    @Environment(\.dismiss) private var dismiss
    @State private var status: String?
    @State private var loaded = false
    @State private var reportOpen = false
    @State private var blockOpen = false
    @State private var note: String?
    @State private var profileOpen = false
    @State private var cells: Int?

    private var named: Bool { cell.profiles?.map_label == "name" }
    private var title: String { named ? (cell.profiles?.display_name ?? L("Oyuncu")) : L("Anonim oyuncu") }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                AvatarView(uid: named ? cell.user_id : nil, name: title, color: cell.profiles?.color ?? "#9CA3AF", size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                    Text((named ? (cell.profiles?.visibility == "open" ? L("Açık profil") : L("Kapalı profil")) : L("Kimliğini gizliyor")) + (cell.shielded ? " · " + L("Kalkanlı") : "")).font(.footnote).foregroundStyle(Theme.text2)
                }
                Spacer()
            }
            if let n = cells {
                let km2 = Double(n) * 0.0003071
                Label(LF("%d alan", n) + " · " + Fmt.num(Units.imperial ? km2 * 0.386102 : km2, km2 < 10 ? 2 : 1) + (Units.imperial ? " mi²" : " km²"), systemImage: "hexagon.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if named {
                Button { profileOpen = true } label: { Label(L("Profili gör"), systemImage: "person.crop.square").frame(maxWidth: .infinity) }.buttonStyle(GhostButton(height: 44))
                Button {
                    Task {
                        if status == nil { await account.follow(cell.user_id) } else { await account.unfollow(cell.user_id) }
                        status = await account.followStatus(cell.user_id)
                    }
                } label: {
                    Text(status == "accepted" ? L("Takiptesin") : status == "pending" ? L("İstek gönderildi") : L("Takip et")).frame(maxWidth: .infinity)
                }.buttonStyle(AccButton(height: 46)).disabled(!loaded)
            }
            HStack(spacing: 10) {
                Button { blockOpen = true } label: { Label(L("Engelle"), systemImage: "nosign").frame(maxWidth: .infinity) }.buttonStyle(GhostButton(height: 44))
                Button { reportOpen = true } label: { Label(L("Şikâyet et"), systemImage: "flag").frame(maxWidth: .infinity) }.buttonStyle(GhostButton(height: 44))
            }
            if let n = note { Text(n).font(.footnote).foregroundStyle(Theme.text2) }
            Spacer(minLength: 0)
        }
        .padding(20).background(Theme.bg.ignoresSafeArea())
        .sheet(isPresented: $profileOpen) { PlayerProfileView(account: account, uid: cell.user_id).modifier(AppearanceScheme()) }
        .task {
            cells = await account.summary(cell.user_id)?.cells
            if named { status = await account.followStatus(cell.user_id) }; loaded = true
        }
        .confirmationDialog(L("Şikâyet nedeni"), isPresented: $reportOpen, titleVisibility: .visible) {
            ForEach([L("Uygunsuz ad"), L("Sahte konum / hile"), L("Taciz"), L("Diğer")], id: \.self) { r in
                Button(r) { Task { note = await account.report(cell.user_id, reason: r) ? L("Şikâyetin alındı. Teşekkürler.") : L("Şikâyet gönderilemedi.") } }
            }
        }
        .alert(L("Bu oyuncu engellensin mi?"), isPresented: $blockOpen) {
            Button(L("Engelle"), role: .destructive) { Task { if await account.block(cell.user_id) { dismiss() } else { note = L("Engellenemedi.") } } }
            Button(L("Vazgeç"), role: .cancel) {}
        } message: { Text(L("Birbirinizin alanlarını ve profillerini göremezsiniz.")) }
    }
}
