import SwiftUI
import MapKit
import KrovaCore

extension Notification.Name { static let walletChanged = Notification.Name("walletChanged") }

/// Sezon 1 kuralları (sunucu aynısını denetler; burada yalnızca düğme metni ve ön kontrol için)
enum Season {
    static let res = 9            // altıgen boyutu: kenar ~174 m (sokak bloğu)
    static let parentRes = 6      // görünen bölgeyi okumak için üst hücre
    static let freeCost = 1
    static let attackCost = 3
    static let gold = Color(red: 1.0, green: 0.78, blue: 0.24)
    static let phosphor = Color(red: 0.0, green: 0.86, blue: 0.62)   // boş altıgen kenarı: fosforlu yeşil
    static func cell(_ c: CLLocationCoordinate2D) -> UInt64? {
        HexGrid.cell(lat: c.latitude, lon: c.longitude).flatMap { HexGrid.parent($0, resolution: res) }
    }
}

/// Su maskesi: görünen bölgenin küçük, yazısız bir harita görüntüsü alınır; bir noktanın altındaki renk suyun
/// mavisiyse orası su sayılır. Ek veri indirmeden her şehirde çalışır.
final class WaterMask {
    private var snap: MKMapSnapshotter.Snapshot?
    private var px: [UInt8] = []
    private var w = 0, h = 0
    private var task: MKMapSnapshotter?

    func update(_ r: MKCoordinateRegion) async {
        let o = MKMapSnapshotter.Options()
        // ekranın biraz dışını da kapsa: kenardaki altıgenler de denetlensin
        o.region = MKCoordinateRegion(center: r.center, span: MKCoordinateSpan(latitudeDelta: r.span.latitudeDelta * 1.5, longitudeDelta: r.span.longitudeDelta * 1.5))
        o.size = CGSize(width: 360, height: max(200, min(900, 360 * r.span.latitudeDelta / max(r.span.longitudeDelta, 0.0001) * 1.3)))
        o.mapType = .standard
        o.pointOfInterestFilter = .excludingAll
        o.showsBuildings = false
        o.traitCollection = UITraitCollection(traitsFrom: [UITraitCollection(userInterfaceStyle: .light), UITraitCollection(displayScale: 1)])
        task?.cancel()
        let sn = MKMapSnapshotter(options: o); task = sn
        guard let shot = try? await sn.start(), let cg = shot.image.cgImage else { return }
        let W = cg.width, H = cg.height
        // Piksel çözme ana iş parçacığını meşgul etmesin
        let decoded: [UInt8]? = await Task.detached(priority: .utility) {
            var buf = [UInt8](repeating: 0, count: W * H * 4)
            let ok = buf.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H)); return true
            }
            return ok ? buf : nil
        }.value
        guard let buf = decoded else { return }
        snap = shot; px = buf; w = W; h = H
        if QA.has("-qaWaterDump"), let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            // QA: maskenin gördüğü görüntü ve su oranı
            try? shot.image.pngData()?.write(to: docs.appendingPathComponent("water.png"))
            var water = 0, total = 0
            for y in stride(from: 0, to: H, by: 4) { for x in stride(from: 0, to: W, by: 4) {
                let i = (y * W + x) * 4; total += 1
                let r = Int(buf[i]), g = Int(buf[i + 1]), b = Int(buf[i + 2])
                if b > 195 && b - r > 30 && g > r && b >= g { water += 1 }
            } }
            let mid = ((H / 2) * W + W / 2) * 4
            let info = "size \(W)x\(H) imgpt \(shot.image.size) water \(water)/\(total) mid rgb \(buf[mid]) \(buf[mid+1]) \(buf[mid+2]) tl \(buf[0]) \(buf[1]) \(buf[2])\n"
            try? info.data(using: .utf8)?.write(to: docs.appendingPathComponent("water.txt"))
        }
    }

    /// nil: bilinmiyor (görüntü yok ya da nokta dışarıda)
    func isWater(_ c: CLLocationCoordinate2D) -> Bool? {
        guard let snap, !px.isEmpty else { return nil }
        let p = snap.point(for: c)
        let sx = CGFloat(w) / snap.image.size.width, sy = CGFloat(h) / snap.image.size.height
        let x = Int(p.x * sx), y = Int(p.y * sy)
        guard x >= 0, y >= 0, x < w, y < h else { return nil }
        let i = (y * w + x) * 4, r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
        return b > 195 && b - r > 30 && g > r && b >= g   // Apple açık haritasında su: açık mavi
    }
    /// Altıgen suda mı: merkez ve köşelere doğru 6 nokta; karada en az 2 nokta varsa kıyı altıgeni de kalır
    func hexIsWater(_ id: UInt64, _ shape: [CLLocationCoordinate2D]) -> Bool {
        guard let c = HexGrid.center(id) else { return false }
        let center = CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon)
        var pts = [center]
        for v in shape.prefix(6) {
            pts.append(CLLocationCoordinate2D(latitude: (v.latitude + c.lat) / 2, longitude: (v.longitude + c.lon) / 2))
            pts.append(CLLocationCoordinate2D(latitude: v.latitude * 0.8 + c.lat * 0.2, longitude: v.longitude * 0.8 + c.lon * 0.2))
        }
        var land = 0, known = 0
        for p in pts { if let wtr = isWater(p) { known += 1; if !wtr { land += 1 } } }
        // 13 noktanın en az 4'ü karadaysa (kıyı altıgeni) kalır; çoğu sudaysa gizlenir
        return known >= 7 && land < 4
    }
}

final class ShapeCache { var map: [UInt64: [CLLocationCoordinate2D]] = [:] }

private struct TerrHex: Identifiable { let id: UInt64; let coords: [CLLocationCoordinate2D]; let color: Color; let mine: Bool; let shielded: Bool }

/// Arena: sikkeyle altıgen alma oyunu. Sade beyaz harita üstünde parlak kenarlı altıgenler.
struct TerritoryView: View {
    @AppStorage("lang") private var langPref = "auto"
    @ObservedObject var account: AccountStore
    @AppStorage("terrHelpSeen") private var helpSeen = false
    @State private var camera: MapCameraPosition = .userLocation(fallback: .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 40.99, longitude: 29.03), span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04))))
    @State private var region: MKCoordinateRegion?
    @State private var cells: [UInt64: AccountStore.TCell] = [:]
    @State private var owned: [TerrHex] = []
    @State private var grid: [TerrHex] = []
    @State private var shapes = ShapeCache()   // gözlenmeyen önbellek: doldurulurken ekranı yeniden çizdirmez
    @State private var wallet: AccountStore.Wallet?
    @State private var selected: UInt64?
    @State private var busy = false
    @State private var note: String?
    @State private var showBoard = false
    @State private var showHelp = false
    @State private var loadTask: Task<Void, Never>?
    @State private var water = WaterMask()
    @State private var maskTask: Task<Void, Never>?
    private let loc = CLLocationManager()

    private var myColor: Color { account.profile.map { Color(hex: $0.color) } ?? Theme.acc }
    private var signedIn: Bool { account.signedIn && account.profile != nil }

    var body: some View {
        ZStack(alignment: .top) {
            map.ignoresSafeArea()
            hud.padding(.horizontal, 16).padding(.top, 8)
            VStack { Spacer(); bottom.padding(.horizontal, 16).padding(.bottom, Theme.tabBarSpace + 10) }
        }
        .task { loc.requestWhenInUseAuthorization(); await refreshWallet(); if (!helpSeen && !QA.has("-qaNoHelp")) || QA.has("-qaHelp") { showHelp = true } }
        .onReceive(NotificationCenter.default.publisher(for: .walletChanged)) { _ in Task { await refreshWallet() } }
        .task(id: account.profile?.id) { await refreshWallet(); reload() }   // giriş sonradan tamamlanınca sikke ve altıgenler gelsin
        .sheet(isPresented: $showHelp, onDismiss: { helpSeen = true }) { TerritoryHelp().presentationDetents([.medium, .large]).modifier(AppearanceScheme()) }
        .sheet(isPresented: $showBoard) { TerritoryBoard(account: account).presentationDetents([.medium, .large]).modifier(AppearanceScheme()) }
    }

    // MARK: Harita
    private var map: some View {
        MapReader { proxy in
            Map(position: $camera, bounds: MapCameraBounds(minimumDistance: 700, maximumDistance: 11_000), interactionModes: [.pan, .zoom]) {
                ForEach(grid) { h in
                    MapPolygon(coordinates: h.coords).foregroundStyle(Season.phosphor.opacity(0.035)).stroke(Season.phosphor.opacity(0.8), lineWidth: 1.3)
                }
                ForEach(owned) { h in
                    MapPolygon(coordinates: h.coords).foregroundStyle(h.color.opacity(h.shielded ? 0.42 : 0.28)).stroke(h.color.opacity(0.30), lineWidth: 8)
                    MapPolyline(coordinates: h.coords + [h.coords[0]]).stroke(h.color, style: StrokeStyle(lineWidth: h.mine ? 2.6 : 2, lineCap: .round, lineJoin: .round))
                }
                if let s = selected, let c = shapes.map[s] ?? shape(s) {
                    MapPolyline(coordinates: c + [c[0]]).stroke(Color.black.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                }
                UserAnnotation()
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false))
            .environment(\.colorScheme, .light)   // beyaz, sade harita: altıgenler öne çıksın
            .mapControls { }
            .onMapCameraChange(frequency: .onEnd) { ctx in region = ctx.region; reload() }
            .onTapGesture { p in
                guard let c = proxy.convert(p, from: .local), let id = Season.cell(c) else { return }
                if cells[id] == nil, water.isWater(c) == true { return }   // su altıgeni yok
                withAnimation(.easeOut(duration: 0.15)) { selected = selected == id ? nil : id; note = nil }
            }
        }
    }

    private func shade(_ r: MKCoordinateRegion) -> [CLLocationCoordinate2D] {
        let la = r.span.latitudeDelta * 3, lo = r.span.longitudeDelta * 3, c = r.center
        return [CLLocationCoordinate2D(latitude: c.latitude - la, longitude: c.longitude - lo), CLLocationCoordinate2D(latitude: c.latitude - la, longitude: c.longitude + lo),
                CLLocationCoordinate2D(latitude: c.latitude + la, longitude: c.longitude + lo), CLLocationCoordinate2D(latitude: c.latitude + la, longitude: c.longitude - lo)]
    }
    private func shape(_ id: UInt64) -> [CLLocationCoordinate2D]? {
        let s = HexGrid.boundary(id).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        return s.count > 2 ? s : nil
    }
    private func cachedShape(_ id: UInt64) -> [CLLocationCoordinate2D] {
        if let s = shapes.map[id] { return s }
        let s = shape(id) ?? []; shapes.map[id] = s; return s
    }

    /// Görünen bölge: üst hücreleri bul, altıgenleri sunucudan oku; yakınken boş ızgarayı da çiz
    private func reload() {
        guard let r = region else { return }
        rebuildGrid(r)   // hemen çiz; su maskesi gelince sudakiler ayıklanır
        maskTask?.cancel()
        maskTask = Task { await water.update(r); if !Task.isCancelled { rebuildGrid(r) } }
        var parents = Set<UInt64>()
        for i in 0...7 { for j in 0...7 {
            let c = CLLocationCoordinate2D(latitude: r.center.latitude + (Double(i) / 7 - 0.5) * r.span.latitudeDelta * 1.3,
                                           longitude: r.center.longitude + (Double(j) / 7 - 0.5) * r.span.longitudeDelta * 1.3)
            if let p = HexGrid.cell(lat: c.latitude, lon: c.longitude).flatMap({ HexGrid.parent($0, resolution: Season.parentRes) }) { parents.insert(p) }
        } }
        loadTask?.cancel()
        loadTask = Task {
            let list: [AccountStore.TCell]?
            if QA.has("-qaTerritory") { list = qaCells(r) } else if signedIn { list = await account.territoryCells(parents: Array(parents)) } else { list = [] }
            guard !Task.isCancelled, let list else { return }
            cells = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            rebuildOwned(); rebuildGrid(r)
            if QA.has("-qaSelect"), selected == nil, let c = Season.cell(r.center) {   // QA: komşu bir boş altıgeni seç
                selected = HexGrid.disk(c, radius: 3).first { cells[$0] == nil && HexGrid.neighbors($0).contains { cells[$0]?.mine == true } }
                if QA.has("-qaClaim"), let s = selected { await claim(s) }   // QA: uçtan uca gerçek alım
            }
        }
    }
    private func rebuildOwned() {
        owned = cells.values.compactMap { c in
            let s = cachedShape(c.id); guard s.count > 2 else { return nil }
            return TerrHex(id: c.id, coords: s, color: c.mine ? myColor : Color(hex: c.color), mine: c.mine, shielded: c.shielded)
        }
    }
    private func rebuildGrid(_ r: MKCoordinateRegion) {
        // Boş ızgara yalnızca yakınken çizilir (en çok ~217 altıgen): çok sayıda çokgen haritayı ve dokunuşları yavaşlatıyordu
        guard r.span.latitudeDelta < 0.035, let center = Season.cell(r.center) else { grid = []; return }
        let meters = max(r.span.latitudeDelta * 111_000, r.span.longitudeDelta * 111_000 * cos(r.center.latitude * .pi / 180))
        let radius = min(8, Int(meters / 2 / 300) + 1)
        grid = HexGrid.disk(center, radius: radius).compactMap { id in
            if cells[id] != nil { return nil }   // sahipli olanlar zaten çiziliyor
            let s = cachedShape(id); guard s.count > 2, !water.hexIsWater(id, s) else { return nil }
            return TerrHex(id: id, coords: s, color: Season.phosphor, mine: false, shielded: false)
        }
    }

    // MARK: Üst bilgi
    private var hud: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                ZStack {
                    Circle().fill(Season.gold).frame(width: 22, height: 22).shadow(color: Season.gold.opacity(0.7), radius: 6)
                    Image(systemName: "hexagon.fill").font(.system(size: 10, weight: .heavy)).foregroundStyle(Color.black.opacity(0.65))
                }
                Text(wallet.map { "\($0.balance)" } ?? "–").font(.headline.weight(.heavy)).monospacedDigit().foregroundStyle(.white)
                Text(L("sikke")).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
            }
            .padding(.horizontal, 12).frame(height: 40).background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().stroke(Season.gold.opacity(0.35), lineWidth: 1))
            HStack(spacing: 6) {
                Image(systemName: "hexagon.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(myColor).shadow(color: myColor, radius: 5)
                Text(wallet.map { "\($0.cells)" } ?? "–").font(.headline.weight(.bold)).monospacedDigit().foregroundStyle(.white)
            }
            .padding(.horizontal, 12).frame(height: 40).background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
            Spacer()
            glass("trophy.fill") { showBoard = true }.accessibilityLabel(L("Sıralama"))
            glass("questionmark") { showHelp = true }.accessibilityLabel(L("Nasıl oynanır"))
        }
        .environment(\.colorScheme, .dark)
    }
    private func glass(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                .frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle()).overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
        }.buttonStyle(.plain)
    }

    // MARK: Alt kart
    @ViewBuilder private var bottom: some View {
        if !signedIn && !QA.has("-qaTerritory") {
            card {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Oynamak için hesap aç")).font(.headline).foregroundStyle(.white)
                    Text(L("Profil sekmesinden Apple ile giriş yap. Yürüdüğün, koştuğun her km sana sikke kazandırır.")).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                }
            }
        } else if let s = selected {
            selectedCard(s)
        }
    }

    private func selectedCard(_ id: UInt64) -> some View {
        let c = cells[id]
        let mine = c?.mine == true
        let hasNeighbor = HexGrid.neighbors(id).contains { cells[$0]?.mine == true }
        let first = (wallet?.cells ?? 0) == 0
        let cost = c == nil ? Season.freeCost : Season.attackCost
        let enough = (wallet?.balance ?? 0) >= cost
        let reason: String? = mine ? nil
            : c?.shielded == true ? LF("Kalkanlı · %@ sonra alınabilir", remaining(c?.shieldUntil))
            : (!first && !hasNeighbor) ? L("Yalnızca kendi alanına komşu altıgenleri alabilirsin")
            : !enough ? LF("Yetersiz sikke · %d gerekli", cost) : nil
        return card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "hexagon.fill").font(.system(size: 22, weight: .bold))
                        .foregroundStyle(c.map { $0.mine ? myColor : Color(hex: $0.color) } ?? .white.opacity(0.35))
                        .shadow(color: c.map { $0.mine ? myColor : Color(hex: $0.color) } ?? .clear, radius: 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mine ? L("Senin alanın") : c.map { $0.name.isEmpty ? L("Anonim oyuncu") : $0.name } ?? L("Boş altıgen")).font(.headline).foregroundStyle(.white)
                        Text(c.map { $0.shielded ? LF("Kalkan · %@", remaining($0.shieldUntil)) : L("Kalkan yok") } ?? (first ? L("İlk altıgenini istediğin yere koyabilirsin") : L("Sahibi yok"))).font(.caption).foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    Button { withAnimation { selected = nil } } label: { Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.7)).frame(width: 28, height: 28).background(Color.white.opacity(0.1), in: Circle()) }.buttonStyle(.plain)
                }
                if !mine {
                    Button { Task { await claim(id) } } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView().tint(.black) }
                            Text(c == nil ? L("Al") : L("Saldır ve al")).font(.headline)
                            Spacer()
                            HStack(spacing: 4) { Circle().fill(Color.black.opacity(0.7)).frame(width: 8, height: 8); Text("\(cost)").font(.headline.weight(.heavy)).monospacedDigit() }
                        }
                        .foregroundStyle(.black).padding(.horizontal, 18).frame(height: 50)
                        .background(reason == nil ? Season.gold : Color.white.opacity(0.25), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: reason == nil ? Season.gold.opacity(0.55) : .clear, radius: 12)
                    }.buttonStyle(.plain).disabled(reason != nil || busy)
                }
                if let t = note ?? reason { Text(t).font(.footnote).foregroundStyle(.white.opacity(0.75)) }
            }
        }
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
            .environment(\.colorScheme, .dark)
    }

    private func remaining(_ d: Date?) -> String {
        guard let d else { return "" }
        let s = max(0, Int(d.timeIntervalSinceNow)), h = s / 3600, m = (s % 3600) / 60
        return h > 0 ? LF("%d sa %d dk", h, m) : LF("%d dk", max(1, m))
    }

    // MARK: İşlemler
    private func refreshWallet() async {
        if QA.has("-qaTerritory") { wallet = AccountStore.Wallet(earned: 19, spent: 5, balance: 14, cells: 5, km: 14.3); return }
        guard signedIn else { wallet = nil; return }
        if let w = await account.wallet() { wallet = w }
    }
    private func claim(_ id: UInt64) async {
        busy = true; defer { busy = false }
        guard let r = await account.claim(id) else { note = L("Bağlantı yok"); return }
        if r.ok == true {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            note = r.took == true ? L("Alan senin! 24 saat kalkanlı.") : L("Altıgen senin! 24 saat kalkanlı.")
            await refreshWallet(); reload()
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            switch r.error {
            case "own": note = L("Bu altıgen zaten senin")
            case "shield": note = L("Bu altıgen kalkanlı, şimdi alınamaz")
            case "coins": note = LF("Yetersiz sikke · %d gerekli", r.cost ?? Season.freeCost)
            case "adjacent": note = L("Yalnızca kendi alanına komşu altıgenleri alabilirsin")
            default: note = L("Alınamadı. Tekrar dene.")
            }
            reload()
        }
    }

    /// QA (yalnızca simülatör): örnek sahipli altıgenler
    private func qaCells(_ r: MKCoordinateRegion) -> [AccountStore.TCell] {
        guard let c = Season.cell(r.center) else { return [] }
        let ring = HexGrid.disk(c, radius: 2)
        let future = ISO8601DateFormatter().string(from: Date().addingTimeInterval(9 * 3600))
        let past = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-60))
        return ring.enumerated().compactMap { i, id in
            guard i % 3 != 2 else { return nil }
            let mine = i < 5
            return AccountStore.TCell(cell: String(Int64(bitPattern: id)), owner: mine ? "me" : "x", name: mine ? "Sen" : "Ayşe", color: mine ? "#F97316" : "#22D3EE", shield_until: i % 2 == 0 ? future : past, mine: mine)
        }
    }
}

private struct TerritoryHelp: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("Nasıl oynanır")).font(.title2.weight(.bold)).foregroundStyle(Theme.text).padding(.top, 24)
                row("gift.fill", L("5 başlangıç sikkesi"), L("Herkes 5 sikkeyle başlar: hemen ilk altıgenlerini alabilirsin."))
                row("figure.run", L("Hareket et, sikke kazan"), L("GPS ile kaydettiğin yürüyüş, koşu ve tırmanışta her km 1 sikke, bisiklette 2 km 1 sikke. Elle girilen aktiviteler ve sürüşler sikke vermez."))
                row("hexagon.fill", L("Altıgen al"), L("İlk altıgenini haritada istediğin yere koy. Sonra yalnızca kendi alanına komşu altıgenleri alabilirsin. Boş altıgen 1 sikke. Suyun üstünde altıgen yoktur."))
                row("shield.fill", L("24 saat kalkan"), L("Aldığın altıgen 24 saat kimse tarafından alınamaz."))
                row("bolt.fill", L("Saldır"), L("Kalkanı biten bir altıgeni 3 sikkeyle alabilirsin. Kendi alanını da başkaları böyle alabilir."))
                row("trophy.fill", L("Sıralama"), L("En çok altıgeni olan zirvede. Günde en çok 80 sikke kazanılır."))
            }.padding(.horizontal, 20).padding(.bottom, 30)
        }.background(Theme.bg.ignoresSafeArea())
    }
    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: 17, weight: .bold)).foregroundStyle(Season.gold).frame(width: 40, height: 40).background(Season.gold.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Theme.text)
                Text(text).font(.subheadline).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct TerritoryBoard: View {
    @ObservedObject var account: AccountStore
    @State private var rows: [AccountStore.TerrRow] = []
    @State private var loaded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Sıralama")).font(.title2.weight(.bold)).foregroundStyle(Theme.text).padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 12)
            if loaded && rows.isEmpty {
                Text(L("Henüz kimse altıgen almadı. İlk sen ol!")).font(.subheadline).foregroundStyle(Theme.text2).padding(20)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        HStack(spacing: 12) {
                            Text("\(i + 1)").font(.headline.weight(.heavy)).monospacedDigit().foregroundStyle(i < 3 ? Season.gold : Theme.text3).frame(width: 28)
                            Image(systemName: "hexagon.fill").foregroundStyle(Color(hex: r.color)).shadow(color: Color(hex: r.color).opacity(0.6), radius: 4)
                            Text(r.me ? L("Sen") : (r.name.isEmpty ? L("Anonim oyuncu") : r.name)).font(.body.weight(r.me ? .bold : .regular)).foregroundStyle(Theme.text).lineLimit(1)
                            Spacer()
                            Text("\(r.cells)").font(.headline).monospacedDigit().foregroundStyle(Theme.text)
                        }
                        .padding(.horizontal, 14).frame(height: 52)
                        .background(r.me ? Theme.card2 : Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }.padding(.horizontal, 16)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .task { rows = await account.territoryBoard(); loaded = true }
    }
}
