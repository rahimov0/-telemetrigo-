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

/// Uygulama modeli
final class AppModel: ObservableObject {
    let activity = ActivityRecorder()
    let health = HealthManager()
    let profile = ProfileStore()
    let postSyncer = PostSyncer()
    let account = MainActor.assumeIsolated { AccountStore() }
    private var bag = Set<AnyCancellable>()
    @Published var tab = Int(QA.value("-qaTab") ?? "") ?? AppTab.summary
    @Published var signedIn = false          // Akış sekmesi yalnızca giriş yapılınca görünür
    @Published var socialBadge = 0   // okunmamış bildirim sayısı (Profil sekmesinde nokta)
    @Published var pendingGpx: (name: String, text: String)?
    @Published var videoRoute: VideoRoute?   // video editörü (aktivite detayından)
    @Published var feedLoaded = false        // Akış bir kez açılınca canlı kalır (sekme geçişinde yeniden kurulmasın)
    @Published var closeRecordFlow = 0       // artınca kayıt ekranları kapanır
    @Published var detailOpen = false        // Özet'te aktivite ayrıntısı açık: sekme çubuğu gizlenir
    /// Video editörünü aç. `lead` verilirse o aktivitenin verisi videoya hazır bağlanır.
    func openVideo(mode: String, lead: Activity?) { videoRoute = VideoRoute(mode: mode, lead: lead) }

    init() {
        activity.onAutoFinish = { [weak self] a in
            guard let self else { return }
            self.health.save(a, points: self.activity.readPoints(a.id))
        }
        MainActor.assumeIsolated { account.onOwner = { [weak self] uid in self?.profile.switchOwner(uid) } }
        signedIn = MainActor.assumeIsolated { account.signedIn }
        let signedPub = MainActor.assumeIsolated { account.$signedIn }
        signedPub.receive(on: DispatchQueue.main).sink { [weak self] v in
            guard let self else { return }
            let was = self.signedIn
            self.signedIn = v
            if was && !v { self.feedLoaded = false; if self.tab == AppTab.feed { self.tab = AppTab.summary } }
        }.store(in: &bag)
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
            page(AppTab.feed) { if model.signedIn && (model.tab == AppTab.feed || model.feedLoaded) { FeedTab(account: model.account).onAppear { model.feedLoaded = true } } }
            page(AppTab.profile) { ProfileTab(act: model.activity, health: model.health, store: model.profile, account: model.account) }
        }
        .overlay(alignment: .bottom) {
            if !(model.detailOpen && model.tab == AppTab.summary) {
                FloatingTabBar(selection: $model.tab, badge: model.socialBadge, showFeed: model.signedIn)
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

/// Yuvarlak, yarı saydam, yüzen sekme çubuğu
struct FloatingTabBar: View {
    @Binding var selection: Int
    var badge = 0
    var showFeed = true
    @AppStorage("lang") private var langPref = "auto"
    /// (başlık, simge, sekme no): çıkış yapılmışken Akış sekmesi yoktur
    private var items: [(String, String, Int)] {
        var l: [(String, String, Int)] = [(L("Özet"), "chart.bar.fill", AppTab.summary)]
        if showFeed { l.append((L("Akış"), "rectangle.stack.fill", AppTab.feed)) }
        l.append((L("Profil"), "person.crop.circle.fill", AppTab.profile))
        return l
    }
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(items.indices, id: \.self) { i in
                    Button {
                        if selection != items[i].2 { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                        selection = items[i].2
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: items[i].1).font(.system(size: 20, weight: .semibold))
                                .overlay(alignment: .topTrailing) {
                                    if items[i].2 == AppTab.profile && badge > 0 { Circle().fill(Color.red).frame(width: 10, height: 10).overlay(Circle().stroke(Theme.bg, lineWidth: 2)).offset(x: 6, y: -2) }
                                }
                            Text(items[i].0).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(selection == items[i].2 ? Theme.text : Theme.text3)
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(selection == items[i].2 ? Theme.bg.opacity(0.55) : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                    }.buttonStyle(.plain)
                    .accessibilityLabel(items[i].0)
                    .accessibilityAddTraits(selection == items[i].2 ? .isSelected : [])
                }
            }
            .padding(5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 4)
    }
}
