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

/// Sekme sırası (QA: -qaTab N)
enum AppTab {
    static let summary = 0, feed = 1, profile = 2
}

/// Kayıt ve GoPro'yu birlikte yöneten model
final class AppModel: ObservableObject {
    let gopro = GoProManager()
    let rec = Recorder()
    let activity = ActivityRecorder()
    let health = HealthManager()
    let profile = ProfileStore()
    let postSyncer = PostSyncer()
    let account = MainActor.assumeIsolated { AccountStore() }
    private var bag = Set<AnyCancellable>()
    @Published var tab = Int(QA.value("-qaTab") ?? "") ?? AppTab.summary
    @Published var socialBadge = 0   // okunmamış bildirim sayısı (Profil sekmesinde nokta)
    @Published var useGoPro = true
    @Published var pendingGpx: (name: String, text: String)?
    @Published var busy = false
    @Published var videoRoute: VideoRoute?   // video editörü (aktivite detayından)
    @Published var feedLoaded = false        // Akış bir kez açılınca canlı kalır (sekme geçişinde yeniden kurulmasın)
    @Published var closeRecordFlow = 0       // artınca kayıt ekranları kapanır (GoPro oturumu videoya aktarılırken)
    @Published var recordTap = 0             // sekme çubuğundaki kayıt düğmesi (Özet'teki kayıt ekranını açar)
    @Published var detailOpen = false        // Özet'te aktivite ayrıntısı açık: sekme çubuğu gizlenir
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
    var body: some View {
        // Sekmeler canlı kalır (Akış ilk açılışta kurulur). Yüzen sekme çubuğu içeriğin üstünde durur (alt kenar payı değil): içerik
        // çubuğun arkasına kadar uzanır ve yarı saydam çubuğun içinden görünür. Her ekran son satırlarını çubuğun altında bırakmamak
        // için kendi alt boşluğunu `Theme.tabBarSpace` ile verir.
        ZStack {
            page(AppTab.summary) { ActivityTab(act: model.activity, health: model.health) }
            page(AppTab.feed) { if model.tab == AppTab.feed || model.feedLoaded { FeedTab(account: model.account).onAppear { model.feedLoaded = true } } }
            page(AppTab.profile) { ProfileTab(act: model.activity, health: model.health, store: model.profile, account: model.account) }
        }
        .overlay(alignment: .bottom) {
            if !(model.detailOpen && model.tab == AppTab.summary) {
                FloatingTabBar(selection: $model.tab, badge: model.socialBadge, act: model.activity) {
                    model.tab = AppTab.summary; model.recordTap += 1
                }
                .environment(\.colorScheme, scheme)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: model.detailOpen)
        // Dil değişince bütün ekran ağacı yeniden kurulur: tek tek ekranların yenilenmesine güvenilmez (sekmeler canlı kalıyor, bazı alt görünümler eski metinde takılabiliyordu)
        .id(langPref)
        .background(Theme.bg.ignoresSafeArea())
        .overlay(alignment: .top) { UpdateBanner() }
        .fullScreenCover(item: $model.videoRoute) { VideoCover(v: $0).environmentObject(model) }
    }
    private func page<V: View>(_ i: Int, @ViewBuilder _ v: () -> V) -> some View {
        v().opacity(model.tab == i ? 1 : 0).allowsHitTesting(model.tab == i).accessibilityHidden(model.tab != i)
    }
}

/// Yüzen sekme çubuğu: solda sekmeler (kapsül), sağda kayıt düğmesi (uygulamanın ana eylemi, içeriğin üstüne binmez)
struct FloatingTabBar: View {
    @Binding var selection: Int
    var badge = 0
    @ObservedObject var act: ActivityRecorder
    var onRecord: () -> Void
    @AppStorage("lang") private var langPref = "auto"
    private var items: [(String, String)] { [(L("Özet"), "chart.bar.fill"), (L("Akış"), "rectangle.stack.fill"), (L("Profil"), "person.crop.circle.fill")] }
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(items.indices, id: \.self) { i in
                    Button {
                        if selection != i { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                        selection = i
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: items[i].1).font(.system(size: 20, weight: .semibold))
                                .overlay(alignment: .topTrailing) {
                                    if i == AppTab.profile && badge > 0 { Circle().fill(Color.red).frame(width: 10, height: 10).overlay(Circle().stroke(Theme.bg, lineWidth: 2)).offset(x: 6, y: -2) }
                                }
                            Text(items[i].0).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(selection == i ? Theme.text : Theme.text3)
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(selection == i ? Theme.bg.opacity(0.55) : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                    }.buttonStyle(.plain)
                    .accessibilityLabel(items[i].0)
                    .accessibilityAddTraits(selection == i ? .isSelected : [])
                }
            }
            .padding(5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))

            recordButton
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 4)
    }

    private var recordButton: some View {
        let idle = act.state == .idle
        return Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred(); onRecord()
        } label: {
            ZStack {
                Circle().fill(idle ? Theme.err : act.type.color)
                if idle { Circle().fill(.white).frame(width: 22, height: 22) }       // evrensel "kayıt" işareti
                else { Image(systemName: "waveform.path.ecg").font(.system(size: 22, weight: .bold)).foregroundStyle(.white) }
            }
            .frame(width: 64, height: 64)
            .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1))
            .shadow(color: (idle ? Theme.err : act.type.color).opacity(0.35), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(idle ? L("Kayda başla") : L("Kayda dön"))
    }
}
