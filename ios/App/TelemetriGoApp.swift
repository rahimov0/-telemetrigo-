import SwiftUI
import Combine

@main
struct TelemetriGoApp: App {
    @StateObject private var model = AppModel()
    @AppStorage("appearance") private var appearance = "system"   // system | dark | light
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model)
                .onAppear { FlyoverAd.shared.gatherConsent {} }
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil).tint(Theme.accent)
        }
    }
}

extension Color {
    /// Koyu/açık temada farklı değer alan renk
    init(dark: UIColor, light: UIColor) { self.init(UIColor { $0.userInterfaceStyle == .dark ? dark : light }) }
}

enum Theme {
    /// Yüzen sekme çubuğunun kapladığı yükseklik (içteki ekranların alt boşluğu için)
    static let tabBarSpace: CGFloat = 74
    static let accent = Color(dark: UIColor(white: 0.98, alpha: 1), light: UIColor(white: 0.07, alpha: 1))
    static let acc = Color(red: 1, green: 0.353, blue: 0.122)         // #FF5A1F (yalnızca aktivite vurgusu)
    static let onAcc = Color(red: 0.10, green: 0.04, blue: 0.01)
    static let text = Color(dark: UIColor(white: 0.98, alpha: 1), light: UIColor(white: 0.07, alpha: 1))
    static let text2 = Color(dark: UIColor(white: 0.72, alpha: 1), light: UIColor(red: 0.36, green: 0.36, blue: 0.40, alpha: 1))
    static let text3 = Color(dark: UIColor(white: 0.55, alpha: 1), light: UIColor(red: 0.50, green: 0.50, blue: 0.55, alpha: 1))
    static let bg = Color(dark: .black, light: UIColor(red: 0.949, green: 0.949, blue: 0.969, alpha: 1))
    static let card = Color(dark: UIColor(red: 0.11, green: 0.11, blue: 0.118, alpha: 1), light: .white)
    static let card2 = Color(dark: UIColor(red: 0.173, green: 0.173, blue: 0.18, alpha: 1), light: UIColor(red: 0.898, green: 0.898, blue: 0.918, alpha: 1))
    static let line = Color(dark: UIColor.white.withAlphaComponent(0.08), light: UIColor.black.withAlphaComponent(0.08))
    /// Grafik çubuklarının boş zemini
    static let track = Color(dark: UIColor.white.withAlphaComponent(0.07), light: UIColor.black.withAlphaComponent(0.06))
    static let ok = Color(dark: UIColor(red: 0.31, green: 0.9, blue: 0.55, alpha: 1), light: UIColor(red: 0.1, green: 0.6, blue: 0.32, alpha: 1))
    static let mid = Color(dark: UIColor(red: 1, green: 0.82, blue: 0.25, alpha: 1), light: UIColor(red: 0.74, green: 0.52, blue: 0.0, alpha: 1))
    static let err = Color(dark: UIColor(red: 1, green: 0.3, blue: 0.37, alpha: 1), light: UIColor(red: 0.86, green: 0.15, blue: 0.25, alpha: 1))
}

/// Kayıt ve GoPro'yu birlikte yöneten model
final class AppModel: ObservableObject {
    let gopro = GoProManager()
    let rec = Recorder()
    let activity = ActivityRecorder()
    let health = HealthManager()
    let profile = ProfileStore()
    let explore = ExploreStore()
    let postSyncer = PostSyncer()
    let account = MainActor.assumeIsolated { AccountStore() }
    private var bag = Set<AnyCancellable>()
    @Published var tab = Int(QA.value("-qaTab") ?? "") ?? 0   // 0 Özet · 1 Keşif · 2 Profil (QA: -qaTab N)
    @Published var socialBadge = 0   // okunmamış bildirim sayısı (Profil sekmesinde nokta)
    @Published var useGoPro = true
    @Published var pendingGpx: (name: String, text: String)?
    @Published var busy = false
    @Published var videoRoute: VideoRoute?   // video editörü (aktivite detayından)
    @Published var closeRecordFlow = 0       // artınca kayıt ekranları kapanır (GoPro oturumu videoya aktarılırken)
    /// Keşif (ortak harita) sekmesi açık mı: sunucudaki app_config'ten gelir, son değer cihazda saklanır
    @Published var exploreOn = UserDefaults.standard.bool(forKey: "exploreOn") || QA.has("-qaExplore") {
        didSet { UserDefaults.standard.set(exploreOn, forKey: "exploreOn"); if !exploreOn && tab == 1 { tab = 0 } }
    }

    /// Sunucu ayarlarını oku (oturum gerekmez). Ağ yoksa son bilinen değer kalır.
    func loadConfig() {
        Task { @MainActor in
            var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/app_config"), resolvingAgainstBaseURL: false)!
            c.queryItems = [URLQueryItem(name: "select", value: "key,value")]
            var req = URLRequest(url: c.url!); req.setValue(Backend.key, forHTTPHeaderField: "apikey")
            struct Row: Decodable { let key: String; let value: Bool? }
            guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode ?? 0 < 300,
                  let rows = try? JSONDecoder().decode([Row].self, from: d) else { return }
            if let v = rows.first(where: { $0.key == "explore_enabled" })?.value { exploreOn = v || QA.has("-qaExplore") }
        }
    }

    /// Video editörünü aç. `lead` verilirse o aktivitenin verisi videoya hazır bağlanır.
    func openVideo(mode: String, lead: Activity?) { videoRoute = VideoRoute(mode: mode, lead: lead) }

    init() {
        gopro.onEncodingChange = { [weak self] on, t in
            self?.rec.mark(on ? "camstart" : "camstop", at: t)
        }
        activity.onAutoFinish = { [weak self] a in
            guard let self else { return }
            self.health.save(a, points: self.activity.readPoints(a.id))
        }
        // Keşif hücreleri aktivite listesine ve paylaşım seçimlerine göre kendiliğinden güncellenir
        let rec = activity
        activity.$activities.receive(on: DispatchQueue.main).sink { [weak self] acts in
            self?.explore.sync(acts, read: { id in rec.readPoints(id) })
        }.store(in: &bag)
        // Herkese açık hücreler değişince ya da hesap hazır olunca sunucuyla eşitle
        let profilePub = MainActor.assumeIsolated { account.$profile }
        // Profil gönderileri: kilitsizler yüklenir, kilitlenenler sunucudan kalkar
        Publishers.CombineLatest4(profile.$posts, profile.$avatar, profile.$cover, profilePub)
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _, _, _, _ in
                guard let self else { return }
                Task { @MainActor in
                    await self.postSyncer.run(store: self.profile, account: self.account) { [weak self] id in
                        guard let a = self?.activity.activities.first(where: { $0.id == id }) else { return nil }
                        return (a.distance / 1000, Int(a.moving))
                    }
                }
            }.store(in: &bag)
        // Okunmamış bildirim noktası: periyodik ve sekme değişince tazelenir
        Publishers.Merge(Timer.publish(every: 90, on: .main, in: .common).autoconnect().map { _ in () }, $tab.map { _ in () })
            .sink { [weak self] _ in self?.refreshSocialBadge() }.store(in: &bag)
        Publishers.CombineLatest(explore.$sharedRevision, profilePub)
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] _, _ in
                guard let self, UserDefaults.standard.bool(forKey: "legacyShared") else { return }   // eski ortak harita (Sezon 1 öncesi) kapalı
                let acts = self.explore.sharedActivities
                Task { await self.account.syncShared(acts) }
            }.store(in: &bag)
        // Profil haritası: takipçilerin göreceği kaba hücreler (başı/sonu gizli) değişince sunucuya yazılır
        Publishers.CombineLatest(explore.$revision, profilePub)
            .debounce(for: .seconds(4), scheduler: DispatchQueue.main)
            .sink { [weak self] _, _ in
                guard let self else { return }
                let cells = self.explore.followerCells()
                Task { await self.account.syncPersonal(cells) }
            }.store(in: &bag)
        // Sikke: biten GPS spor aktiviteleri sunucuya gönderilir (sunucu km'yi doğrular, aynı aktiviteyi iki kez saymaz)
        Publishers.CombineLatest(activity.$activities, profilePub)
            .debounce(for: .seconds(3), scheduler: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.awardCoins() }.store(in: &bag)
        loadConfig()
    }

    private var coinBusy = false
    /// Sezon 1 başlangıcı (2026-11-29): öncesindeki aktiviteler sikke vermez
    static let seasonStart = Date(timeIntervalSince1970: 1_795_910_400)
    func awardCoins() {
        Task { @MainActor in
            guard account.signedIn, account.profile != nil, !coinBusy else { return }
            var done = Set(UserDefaults.standard.stringArray(forKey: "coinDone") ?? [])
            let todo = activity.activities.filter { a in
                a.end != nil && a.manual != true && a.start >= Self.seasonStart && !done.contains(a.id)
                    && [.walk, .run, .hike, .bike].contains(a.type.kind)
            }
            guard !todo.isEmpty else { return }
            coinBusy = true
            defer { coinBusy = false }
            for a in todo.prefix(20) {
                // En az 3 sn aralıklı noktalar (rota biçimi korunur, istek küçük kalır)
                var pts: [[Double]] = [], last = -1.0
                for p in activity.readPoints(a.id) where p.t - last >= 3 { pts.append([p.t, p.la, p.lo]); last = p.t }
                if await account.award(id: a.id, kind: a.type.kind.rawValue, points: pts) {
                    done.insert(a.id); UserDefaults.standard.set(Array(done), forKey: "coinDone")
                }
            }
            NotificationCenter.default.post(name: .walletChanged, object: nil)
        }
    }

    func refreshSocialBadge() {
        Task { @MainActor in
            guard account.signedIn, account.profile != nil else { socialBadge = 0; return }
            let seen = UserDefaults.standard.double(forKey: "notifSeen")
            socialBadge = await account.notifications().filter { ($0.date?.timeIntervalSince1970 ?? 0) > seen }.count
        }
    }

    var recording: Bool { rec.current != nil }

    func startAll() {
        rec.start(); gopro.reconnectWhileRecording = true
        if useGoPro && gopro.isReady && !gopro.encoding {
            gopro.syncClock()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.rec.mark("camcmd", at: Date())
                self?.gopro.shutter(true)
            }
        }
    }
    func stopAll() {
        busy = true
        if gopro.isReady && gopro.encoding {
            gopro.shutter(false)
            // kameranın "kayıt bitti" bildirimini bekle (en fazla 3 sn), sonra GPS'i kapat
            waitUntil = Date().addingTimeInterval(3)
            waitForCamera()
        } else { finish() }
    }
    private var waitUntil = Date()
    private func waitForCamera() {
        if !gopro.encoding || Date() >= waitUntil { finish(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.waitForCamera() }
    }
    /// Kayıt bitince kamerayla bağlantıyı kes: kamera kendi uyku/kapanma süresine dönsün, kendiliğinden uyanmasın
    private func finish() { rec.stop(); busy = false; gopro.reconnectWhileRecording = false; gopro.disconnect() }

    func useInVideo(_ s: Session) {
        pendingGpx = (s.gpxName, rec.gpxText(s))
        closeRecordFlow += 1   // açık kayıt ekranları kapanır, sonra video editörü açılır (iki ekran aynı anda sunulamaz)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self, self.videoRoute == nil else { return }
            self.openVideo(mode: "live", lead: nil)
        }
    }
}

struct RootView: View {
    @AppStorage("lang") private var langPref = "auto"
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    var body: some View {
        // Özet ve Profil canlı kalır. Yüzen sekme çubuğu içeriğin üstünde durur (alt kenar payı değil): içerik çubuğun arkasına kadar
        // uzanır ve yarı saydam çubuğun içinden görünür. Her ekran son satırlarını çubuğun altında bırakmamak için kendi alt boşluğunu
        // `Theme.tabBarSpace` ile verir. Keşif haritası yalnızca açıkken kurulur (gizliyken harita çalışmasın).
        ZStack {
            page(0) { ActivityTab(act: model.activity, health: model.health) }
            page(1) { if model.tab == 1 && model.exploreOn { TerritoryView(account: model.account).environment(\.colorScheme, .dark) } }
            page(2) { ProfileTab(act: model.activity, health: model.health, store: model.profile, account: model.account) }
        }
        .overlay(alignment: .bottom) { FloatingTabBar(selection: $model.tab, badge: model.socialBadge, shown: model.exploreOn ? [0, 1, 2] : [0, 2]).environment(\.colorScheme, model.tab == 1 ? .dark : scheme) }   // harita her zaman koyu: çubuk da okunur kalsın
        // Dil değişince bütün ekran ağacı yeniden kurulur: tek tek ekranların yenilenmesine güvenilmez (sekmeler canlı kalıyor, bazı alt görünümler eski metinde takılabiliyordu)
        .id(langPref)
        .background(Theme.bg.ignoresSafeArea())
        .overlay(alignment: .top) { UpdateBanner() }
        .fullScreenCover(item: $model.videoRoute) { VideoCover(v: $0).environmentObject(model) }
        .onChange(of: phase) { _, p in if p == .active { model.loadConfig() } }
    }
    private func page<V: View>(_ i: Int, @ViewBuilder _ v: () -> V) -> some View {
        v().opacity(model.tab == i ? 1 : 0).allowsHitTesting(model.tab == i).accessibilityHidden(model.tab != i)
    }
}

/// Yuvarlak, yarı saydam, yüzen sekme çubuğu
struct FloatingTabBar: View {
    @Binding var selection: Int
    var badge = 0
    var shown: [Int] = [0, 1, 2]
    @AppStorage("lang") private var langPref = "auto"
    private var items: [(String, String)] { [(L("Özet"), "chart.bar.fill"), (L("Keşif"), "map.fill"), (L("Profil"), "person.crop.circle.fill")] }
    var body: some View {
        HStack(spacing: 4) {
            ForEach(shown, id: \.self) { i in
                Button {
                    if selection != i { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                    selection = i
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: items[i].1).font(.system(size: 20, weight: .semibold))
                            .overlay(alignment: .topTrailing) {
                                if i == 2 && badge > 0 { Circle().fill(Color.red).frame(width: 10, height: 10).overlay(Circle().stroke(Theme.bg, lineWidth: 2)).offset(x: 6, y: -2) }
                            }
                        Text(items[i].0).font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(selection == i ? Theme.text : Theme.text3)
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .background(selection == i ? Theme.bg.opacity(0.55) : Color.clear, in: Capsule())
                }.buttonStyle(.plain)
                .accessibilityLabel(items[i].0)
            }
        }
        .padding(5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
        .padding(.horizontal, shown.count == 2 ? 70 : 40).padding(.top, 6).padding(.bottom, 4)
    }
}
