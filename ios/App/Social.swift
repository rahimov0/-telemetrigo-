import SwiftUI

enum ListKind: String, Identifiable { case requests, followers, following; var id: String { rawValue } }

struct PlayerSearchSheet: View {
    @ObservedObject var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var hits: [PlayerHit] = []
    @State private var searched = false
    @State private var open: PlayerHit?
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(L("Kullanıcı ara")).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                Spacer()
                SheetCloseButton { dismiss() }
            }
            TextField(L("Ad yaz (en az 2 harf)"), text: $q).textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).foregroundStyle(Theme.text)
                .task(id: q) {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    if Task.isCancelled { return }
                    hits = q.trimmingCharacters(in: .whitespaces).count >= 2 ? await account.searchPlayers(q) : []
                    searched = true
                }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(hits) { h in
                        Button { open = h } label: {
                            HStack(spacing: 12) {
                                AvatarView(uid: h.id, name: h.display_name, color: h.color, size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(h.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                                    Text((h.username.map { "@" + $0 + " · " } ?? "") + (h.visibility == "open" ? L("Açık profil") : L("Kapalı profil"))).font(.caption).foregroundStyle(Theme.text2)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.text3)
                            }.padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }.buttonStyle(.plain)
                    }
                    if hits.isEmpty && searched && q.trimmingCharacters(in: .whitespaces).count >= 2 {
                        Text(L("Sonuç yok. Yalnızca adını gösteren kullanıcılar bulunur.")).font(.footnote).foregroundStyle(Theme.text2).multilineTextAlignment(.center).padding(.top, 20)
                    }
                }
            }
        }
        .padding(16).background(Theme.bg.ignoresSafeArea())
        .sheet(item: $open) { h in PlayerProfileView(account: account, uid: h.id, username: h.username).modifier(AppearanceScheme()) }
    }
}

struct FollowListSheet: View {
    @ObservedObject var account: AccountStore
    @State private var kind: String
    @Environment(\.dismiss) private var dismiss
    @State private var items: [FollowEntry] = []
    @State private var loaded = false
    @State private var open: FollowEntry?
    @State private var act: Act?
    @State private var busyId: String?

    init(account: AccountStore, kind: String) { self.account = account; _kind = State(initialValue: kind) }

    private enum Act: Identifiable {
        case remove(FollowEntry), unfollow(FollowEntry), block(FollowEntry)
        var entry: FollowEntry { switch self { case .remove(let e), .unfollow(let e), .block(let e): return e } }
        var id: String { switch self { case .remove(let e): return "r" + e.id; case .unfollow(let e): return "u" + e.id; case .block(let e): return "b" + e.id } }
        var title: String { switch self { case .remove: return L("Takipçi çıkarılsın mı?"); case .unfollow: return L("Takipten çıkılsın mı?"); case .block: return L("Bu oyuncu engellensin mi?") } }
        var button: String { switch self { case .remove: return L("Çıkar"); case .unfollow: return L("Takibi bırak"); case .block: return L("Engelle") } }
    }
    private var title: String { kind == "requests" ? L("Takip istekleri") : L("Takip") }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(title).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                Spacer()
                SheetCloseButton { dismiss() }
            }
            if kind != "requests" {
                PillTabs(selection: $kind, options: [("followers", L("Takipçiler")), ("following", L("Takip edilenler"))])
            }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items) { e in row(e) }
                    if items.isEmpty && loaded {
                        Text(kind == "requests" ? L("Bekleyen istek yok.") : L("Liste boş.")).font(.footnote).foregroundStyle(Theme.text2).padding(.top, 20)
                    }
                }
            }
        }
        .padding(16).background(Theme.bg.ignoresSafeArea())
        .task(id: kind) { loaded = false; items = await account.followList(kind); loaded = true }
        .sheet(item: $open) { e in PlayerProfileView(account: account, uid: e.id, username: e.username).modifier(AppearanceScheme()) }
        .confirmationDialog(act?.title ?? "", isPresented: Binding(get: { act != nil }, set: { if !$0 { act = nil } }), titleVisibility: .visible, presenting: act) { a in
            Button(a.button, role: .destructive) { Task { await perform(a) } }
        }
    }

    private func row(_ e: FollowEntry) -> some View {
        HStack(spacing: 12) {
            Button { open = e } label: {
                HStack(spacing: 12) {
                    AvatarView(uid: e.map_label == "name" ? e.id : nil, name: e.display_name, color: e.color, size: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(e.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                        if let u = e.username, !u.isEmpty { Text("@" + u).font(.footnote).foregroundStyle(Theme.text2).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).layoutPriority(1)
            trailing(e)
        }
        .padding(.vertical, 8).padding(.horizontal, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder private func trailing(_ e: FollowEntry) -> some View {
        HStack(spacing: 6) {
            if kind == "requests" {
                Button(L("Kabul")) { Task { if await account.respond(to: e.id, accept: true) { items.removeAll { $0.id == e.id } } } }
                    .buttonStyle(PillButton(filled: true))
                Button(L("Sil")) { Task { if await account.respond(to: e.id, accept: false) { items.removeAll { $0.id == e.id } } } }
                    .buttonStyle(PillButton(filled: false))
            } else {
                let state = kind == "followers" ? e.mine : e.status
                if kind == "followers" && state == nil {
                    Button(L("Takip et")) { Task { await followBack(e) } }.buttonStyle(PillButton(filled: true)).disabled(busyId == e.id)
                } else {
                    Button(state == "pending" ? L("İstek gönderildi") : L("Takiptesin")) { act = .unfollow(e) }.buttonStyle(PillButton(filled: false))
                }
                moreMenu(e, remove: kind == "followers")
            }
        }.fixedSize()
    }

    private func moreMenu(_ e: FollowEntry, remove: Bool) -> some View {
        Menu {
            if remove { Button(role: .destructive) { act = .remove(e) } label: { Label(L("Takipçiyi çıkar"), systemImage: "person.fill.xmark") } }
            Button(role: .destructive) { act = .block(e) } label: { Label(L("Engelle"), systemImage: "nosign") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text2).frame(width: 28, height: 32).contentShape(Rectangle())
        }.accessibilityLabel(L("Diğer"))
    }

    private func perform(_ a: Act) async {
        let e = a.entry
        switch a {
        case .remove:
            if await account.respond(to: e.id, accept: false) { items.removeAll { $0.id == e.id } }
        case .unfollow:
            if await account.unfollow(e.id) {
                if kind == "following" { items.removeAll { $0.id == e.id } }
                else if let i = items.firstIndex(where: { $0.id == e.id }) { items[i].mine = nil }
            }
        case .block:
            if await account.block(e.id) { items.removeAll { $0.id == e.id } }
        }
    }
    private func followBack(_ e: FollowEntry) async {
        busyId = e.id; defer { busyId = nil }
        await account.follow(e.id)
        let st = await account.followStatus(e.id)
        if let i = items.firstIndex(where: { $0.id == e.id }) { items[i].mine = st }
    }
}

/// Başka bir oyuncunun profili: Instagram mantığı. Açık profilde herkes, kapalıda yalnızca onaylı takipçiler gönderileri görür.
struct PlayerProfileView: View {
    @ObservedObject var account: AccountStore
    let uid: String
    var username: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var sum: PlayerSummary?
    @State private var status: String?
    @State private var items: [PostItem] = []
    @State private var loaded = false
    @State private var viewer: ViewerStart?
    @State private var showMap = false
    @State private var confirmUnfollow = false
    @State private var reportOpen = false
    @State private var showAvatar = false
    @State private var blockOpen = false
    @State private var busy = false
    @State private var note: String?
    private let cols = [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)]
    private var isMe: Bool { uid == account.userIdValue }
    private var shownName: String { sum?.display_name ?? "" }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let s = sum {
                    header(s)
                    if let n = note { Text(n).font(.footnote).foregroundStyle(Theme.text2).padding(.horizontal, 16) }
                    if s.can_see {
                        HStack(spacing: 0) {
                            ForEach([false, true], id: \.self) { m in
                                Button { withAnimation(.easeOut(duration: 0.15)) { showMap = m } } label: {
                                    VStack(spacing: 8) {
                                        Image(systemName: m ? "map" : "square.grid.3x3").font(.system(size: 20, weight: .semibold)).foregroundStyle(showMap == m ? Theme.text : Theme.text3)
                                        Rectangle().fill(showMap == m ? Theme.text : Color.clear).frame(height: 2)
                                    }.frame(maxWidth: .infinity).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityLabel(m ? L("Harita") : L("Gönderiler"))
                            }
                        }.padding(.horizontal, 16).padding(.top, 4)
                        if showMap { PlayerProfileMap(account: account, uid: uid, color: s.color).padding(.horizontal, 16) } else {
                        if items.isEmpty && loaded {
                            VStack(spacing: 8) {
                                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 30)).foregroundStyle(Theme.text3)
                                Text(L("Henüz gönderi yok")).font(.headline).foregroundStyle(Theme.text)
                            }.padding(.top, 24)
                        }
                        grid.padding(.horizontal, 16)
                        }
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: "lock.fill").font(.title2).foregroundStyle(Theme.text3)
                            Text(L("Bu profil kapalı")).font(.headline).foregroundStyle(Theme.text)
                            Text(L("Gönderileri görmek için takip isteği gönder; kabul edilirse görünür.")).font(.footnote).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                        }.padding(.top, 24).padding(.horizontal, 36)
                    }
                } else {
                    topBar.padding(.horizontal, 16).padding(.top, topInset + 6)
                    if loaded { Text(L("Profil bulunamadı")).foregroundStyle(Theme.text2).padding(.top, 40) }
                    else { ProgressView().padding(.top, 40) }
                }
            }
            .padding(.bottom, 16)
        }
        .ignoresSafeArea(edges: .top)
        .background(GeometryReader { g in Color.clear.onAppear { topInset = g.safeAreaInsets.top }.onChange(of: g.safeAreaInsets.top) { _, v in topInset = v } })
        .background(Theme.bg.ignoresSafeArea())
        .task { await reload() }
        .fullScreenCover(isPresented: $showAvatar) { AvatarViewer(uid: uid, local: nil, name: shownName, color: sum?.color ?? "#3A3A3C", pick: nil).modifier(AppearanceScheme()) }
        .fullScreenCover(item: $viewer) { v in
            PostViewer(account: account, ownerId: uid, ownerName: shownName, ownerColor: sum?.color ?? "#3A3A3C", items: items, start: v.index)
                .modifier(AppearanceScheme())
        }
        .confirmationDialog(L("Şikâyet nedeni"), isPresented: $reportOpen, titleVisibility: .visible) {
            ForEach([L("Uygunsuz ad"), L("Sahte konum / hile"), L("Taciz"), L("Diğer")], id: \.self) { r in
                Button(r) { Task { note = await account.report(uid, reason: r) ? L("Şikâyetin alındı. Teşekkürler.") : L("Şikâyet gönderilemedi.") } }
            }
        }
        .alert(L("Bu oyuncu engellensin mi?"), isPresented: $blockOpen) {
            Button(L("Engelle"), role: .destructive) { Task { if await account.block(uid) { dismiss() } else { note = L("Engellenemedi.") } } }
            Button(L("Vazgeç"), role: .cancel) {}
        } message: { Text(L("Birbirinizin alanlarını ve profillerini göremezsiniz.")) }
        .confirmationDialog(status == "pending" ? L("Takip isteği geri çekilsin mi?") : L("Takipten çıkılsın mı?"), isPresented: $confirmUnfollow, titleVisibility: .visible) {
            Button(status == "pending" ? L("İsteği geri çek") : L("Takibi bırak"), role: .destructive) { Task { await toggleFollow() } }
        }
    }

    @State private var topInset: CGFloat = 54
    private func glassCircle(_ name: String, size: CGFloat = 14) -> some View {
        Image(systemName: name).font(.system(size: size, weight: .bold)).foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(Color.black.opacity(0.28), in: Circle())
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.5))
    }
    private var topBar: some View {
        HStack(spacing: 8) {
            Text(sum?.username.map { "@" + $0 } ?? shownName).font(.title3.weight(.bold)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 6, y: 1).lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 4)
            if !isMe && sum != nil {
                Menu {
                    Button(role: .destructive) { blockOpen = true } label: { Label(L("Engelle"), systemImage: "nosign") }
                    Button { reportOpen = true } label: { Label(L("Şikâyet et"), systemImage: "flag") }
                } label: { glassCircle("ellipsis", size: 15) }.accessibilityLabel(L("Diğer"))
            }
            Button { dismiss() } label: { glassCircle("xmark", size: 13) }.buttonStyle(.plain).accessibilityLabel(L("Kapat"))
        }
    }

    private func header(_ s: PlayerSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .top) {
                ProfileHero(coverUID: uid, avatarUID: uid, name: shownName, color: s.color, onAvatarTap: { showAvatar = true }) {
                    HStack(spacing: 0) {
                        stat(s.posts, L("gönderi")); divider; stat(s.followers, L("takipçi")); divider; stat(s.following, L("takip"))
                    }
                }
                .fullBleed(topInset)
                topBar.padding(.horizontal, 16).padding(.top, topInset + 6)
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(shownName).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                    if let u = s.username, !u.isEmpty { Text("@" + u).font(.subheadline).foregroundStyle(Theme.text2) }
                }
                Spacer(minLength: 8)
                if !isMe { followButton(s) }
            }.padding(.horizontal, 20)
            VStack(alignment: .leading, spacing: 6) {
                if let b = s.bio, !b.isEmpty { Text(b).font(.subheadline).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 12) {
                    Label(s.visibility == "open" ? L("Açık profil") : L("Kapalı profil"), systemImage: s.visibility == "open" ? "globe" : "lock.fill")
                    Label(LF("%d alan", s.cells), systemImage: "hexagon.fill")
                }.font(.footnote).foregroundStyle(Theme.text3)
            }.padding(.horizontal, 20)
        }
    }
    private var divider: some View { Rectangle().fill(Theme.text3.opacity(0.25)).frame(width: 1, height: 22) }

    @ViewBuilder private func followButton(_ s: PlayerSummary) -> some View {
        Button {
            if status == nil { Task { await toggleFollow() } } else { confirmUnfollow = true }
        } label: {
            HStack(spacing: 6) {
                if busy { ProgressView().tint(status == nil ? Theme.onAcc : Theme.text) }
                else if status == "accepted" { Image(systemName: "checkmark") }
                else if status == "pending" { Image(systemName: "clock") }
                Text(status == "accepted" ? L("Takiptesin") : status == "pending" ? L("İstek gönderildi") : (s.visibility == "closed" ? L("İstek gönder") : L("Takip et")))
            }
        }
        .buttonStyle(FollowStyle(filled: status == nil)).disabled(busy)
    }

    private var grid: some View {
        LazyVGrid(columns: cols, spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                Button { viewer = ViewerStart(index: i) } label: {
                    Color.clear.aspectRatio(3.0 / 4.0, contentMode: .fit)
                        .overlay(AsyncImage(url: it.thumb) { ph in
                            if let img = ph.image { img.resizable().scaledToFill() } else { Theme.card }
                        })
                        .clipped().contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func stat(_ n: Int, _ l: String) -> some View {
        VStack(spacing: 1) { Text("\(n)").font(.headline.weight(.bold)).foregroundStyle(Theme.text); Text(l).font(.caption).foregroundStyle(Theme.text2).lineLimit(1) }.frame(maxWidth: .infinity)
    }

    private func reload() async {
        if let s = await account.summary(uid, username: username) { sum = s; status = s.follow_status }   // başarısız istek ekranı boşaltmasın
        await loadPosts(); loaded = true
    }
    private func toggleFollow() async {
        busy = true; defer { busy = false }
        if status == nil { await account.follow(uid) } else { await account.unfollow(uid) }
        status = await account.followStatus(uid)
        sum = await account.summary(uid, username: username); await loadPosts()
    }
    private func loadPosts() async {
        guard sum?.can_see == true else { items = []; return }
        let posts = await account.fetchPosts(of: uid)
        var paths: [String] = []
        for p in posts { paths.append(p.media_path); paths.append(AccountStore.thumbPath(p.media_path)) }
        let urls = await account.signedURLs(paths)
        items = posts.compactMap { p in
            guard let full = urls[p.media_path] else { return nil }
            return PostItem(post: p, thumb: urls[AccountStore.thumbPath(p.media_path)] ?? full, full: full)
        }
    }
}

/// Takip düğmesi: takip etmiyorsan dolu, takip ediyorsan çerçeveli
struct FollowStyle: ButtonStyle {
    var filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold))
            .foregroundStyle(filled ? Theme.onAcc : Theme.text).padding(.horizontal, 18).frame(minHeight: 38)
            .background((filled ? Theme.acc : Color.white.opacity(0.10)).opacity(configuration.isPressed ? 0.7 : 1), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(filled ? 0 : 0.14), lineWidth: 1))
    }
}
