import SwiftUI

/// Akış gönderisi: takip edilen birinin son 24 saatteki paylaşımı
struct FeedPost: Decodable, Identifiable {
    let id: String; let user_id: String; let display_name: String; let username: String?; let color: String
    let media_path: String; let caption: String?; let created_at: String
    let activity_kind: String?; let distance_km: Double?; let duration_s: Int?; let likes: Int; let liked: Bool
    var asRemote: RemotePost {
        RemotePost(id: id, media_path: media_path, caption: caption, created_at: created_at, activity_kind: activity_kind,
                   distance_km: distance_km, duration_s: duration_s, likes: likes, liked: liked)
    }
}
struct SuggestedPlayer: Decodable, Identifiable { let id: String; let display_name: String; let username: String?; let color: String; let followers: Int }

extension AccountStore {
    func homeFeed() async -> [FeedPost]? { await rpcCall("rest/v1/rpc/home_feed", [:], as: [FeedPost].self) }
    func suggestedPlayers() async -> [SuggestedPlayer] { await rpcCall("rest/v1/rpc/suggested_players", ["n": 5], as: [SuggestedPlayer].self) ?? [] }
}

/// Görülen gönderiler (cihazda): ekranda 1 sn kalan gönderi görüldü sayılır, bir sonraki açılışta akıştan kalkar
enum FeedSeen {
    private static let key = "feedSeen"
    static func load() -> [String: Double] { UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:] }
    static func mark(_ id: String) {
        var d = load(); guard d[id] == nil else { return }
        d[id] = Date().timeIntervalSince1970
        let cut = Date().timeIntervalSince1970 - 3 * 86_400   // 24 saatten eski kayıtların tutulmasına gerek yok
        d = d.filter { $0.value > cut }
        UserDefaults.standard.set(d, forKey: key)
    }
}

struct FeedTab: View {
    @ObservedObject var account: AccountStore
    @EnvironmentObject var model: AppModel
    @State private var posts: [FeedPost] = []
    @State private var urls: [String: URL] = [:]
    @State private var suggestions: [SuggestedPlayer] = []
    @State private var followed: Set<String> = []
    @State private var loaded = false
    @State private var failed = false      // ilk yükleme ağ hatasıyla bitti
    @State private var following = 0
    @State private var openUid: OpenUid?
    @State private var likes: [String: Int] = [:]
    @State private var liked: [String: Bool] = [:]

    private struct OpenUid: Identifiable { let id: String; let username: String? }
    private var signedIn: Bool { account.signedIn && account.profile != nil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                Text(L("Akış")).font(.largeTitle.weight(.bold)).foregroundStyle(Theme.text).padding(.horizontal, 16).padding(.top, 8)
                if !signedIn {
                    empty("person.2", L("Akışı görmek için hesap aç"), L("Profil sekmesinden Apple ile giriş yap. Takip ettiklerinin paylaşımları burada görünür."))
                } else if !loaded {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                } else if failed && posts.isEmpty {
                    empty("wifi.slash", L("Bağlantı yok"), L("Akış yüklenemedi. Aşağı çekerek yenile."))
                } else {
                    ForEach(posts) { p in card(p) }
                    if posts.isEmpty {
                        if following == 0 {
                            empty("person.badge.plus", L("Henüz kimseyi takip etmiyorsun"), L("Takip ettiğin kişilerin son 24 saatteki paylaşımları burada görünür."))
                        } else {
                            empty("checkmark.circle", L("Hepsini gördün"), L("Son 24 saatte takip ettiklerinin yeni paylaşımı yok. Eskilerine profillerinden bakabilirsin."))
                        }
                    }
                    if posts.isEmpty && !suggestions.isEmpty { suggestionList }
                }
            }
            .padding(.bottom, 24 + Theme.tabBarSpace)
        }
        .refreshable { await load() }
        .background(Theme.bg.ignoresSafeArea())
        .task(id: account.profile?.id) { await load() }
        .onChange(of: model.tab) { _, t in if t == AppTab.feed { Task { await load() } } }
        .sheet(item: $openUid, onDismiss: { Task { await load() } }) { u in PlayerProfileView(account: account, uid: u.id, username: u.username).modifier(AppearanceScheme()) }
    }

    private func load() async {
        guard signedIn else { return }
        guard let all = await account.homeFeed() else { failed = true; loaded = true; return }   // ağ hatası: eldeki akış kalsın
        failed = false
        let seen = FeedSeen.load()
        let fresh = all.filter { seen[$0.id] == nil }
        let paths = fresh.map(\.media_path)
        let signed = await account.signedURLs(paths)
        following = await account.followList("following").count
        posts = fresh; urls = signed; likes = [:]; liked = [:]
        suggestions = fresh.isEmpty ? await account.suggestedPlayers() : []
        loaded = true
    }

    // MARK: Gönderi kartı
    private func card(_ p: FeedPost) -> some View {
        let isLiked = liked[p.id] ?? p.liked
        let count = likes[p.id] ?? p.likes
        return VStack(alignment: .leading, spacing: 10) {
            Button { openUid = OpenUid(id: p.user_id, username: p.username) } label: {
                HStack(spacing: 10) {
                    AvatarView(uid: p.user_id, name: p.display_name, color: p.color, size: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                        if let d = isoDate(p.created_at) {
                            Text(d.formatted(.relative(presentation: .named).locale(AppLang.locale))).font(.caption).foregroundStyle(Theme.text2)
                        }
                    }
                    Spacer()
                }
            }.buttonStyle(.plain).padding(.leading, 16).padding(.trailing, 52)
            .overlay(alignment: .trailing) {
                PostReportMenu(account: account, ownerId: p.user_id, postId: p.id) { Task { await load() } }.padding(.trailing, 8)
            }
            AsyncImage(url: urls[p.media_path]) { ph in
                if let i = ph.image { i.resizable().scaledToFit() }
                else { Rectangle().fill(Theme.card).aspectRatio(4.0 / 5.0, contentMode: .fit).overlay(ProgressView()) }
            }
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 12)
            .onTapGesture(count: 2) { toggle(p, onlyLike: true) }
            HStack(spacing: 8) {
                Button { toggle(p, onlyLike: false) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isLiked ? "heart.fill" : "heart").font(.system(size: 23, weight: .semibold)).foregroundStyle(isLiked ? Color.red : Theme.text)
                        Text("\(count)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    }
                }.buttonStyle(.plain).accessibilityLabel(L("Beğen"))
                Spacer()
            }.padding(.horizontal, 16)
            PostStatChips(p: p.asRemote).padding(.horizontal, 16)
            if let c = p.caption, !c.isEmpty { Text(c).font(.subheadline).foregroundStyle(Theme.text).padding(.horizontal, 16) }
        }
        .task(id: p.id) {
            // Ekranda 1 sn kaldıysa görüldü (kart hemen kaybolmaz; bir sonraki açılışta akıştan çıkar)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled { FeedSeen.mark(p.id) }
        }
    }

    private func toggle(_ p: FeedPost, onlyLike: Bool) {
        let was = liked[p.id] ?? p.liked
        if onlyLike && was { return }
        let now = !was, before = likes[p.id] ?? p.likes
        liked[p.id] = now; likes[p.id] = max(0, before + (now ? 1 : -1))
        Task { if !(await account.setLike(p.id, on: now)) { liked[p.id] = was; likes[p.id] = before } }
    }

    // MARK: Öneriler
    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Takip edebileceğin kişiler")).font(.headline).foregroundStyle(Theme.text)
            ForEach(suggestions) { s in
                HStack(spacing: 12) {
                    Button { openUid = OpenUid(id: s.id, username: s.username) } label: {
                        HStack(spacing: 12) {
                            AvatarView(uid: s.id, name: s.display_name, color: s.color, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                Text(s.username.map { "@" + $0 + " · " } ?? "").font(.caption).foregroundStyle(Theme.text2)
                                + Text(LF("%d takipçi", s.followers)).font(.caption).foregroundStyle(Theme.text2)
                            }
                        }
                    }.buttonStyle(.plain)
                    Spacer()
                    if followed.contains(s.id) {
                        Text(L("Takip ediliyor")).font(.footnote.weight(.semibold)).foregroundStyle(Theme.text2)
                    } else {
                        Button {
                            followed.insert(s.id)
                            Task { if !(await account.follow(s.id)) { followed.remove(s.id) } }
                        } label: { Text(L("Takip et")) }.buttonStyle(FollowStyle(filled: true))
                    }
                }
                .padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }.padding(.horizontal, 16)
    }

    private func empty(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(Theme.text3)
            Text(title).font(.headline).foregroundStyle(Theme.text)
            Text(text).font(.subheadline).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.vertical, 40).padding(.horizontal, 24)
    }
}
