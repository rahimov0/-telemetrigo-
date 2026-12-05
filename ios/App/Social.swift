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
                Button(L("Kapat")) { dismiss() }.foregroundStyle(Theme.acc)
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
        .sheet(item: $open) { h in PlayerProfileView(account: account, uid: h.id).modifier(AppearanceScheme()) }
    }
}

struct FollowListSheet: View {
    @ObservedObject var account: AccountStore
    let kind: String
    @Environment(\.dismiss) private var dismiss
    @State private var items: [FollowEntry] = []
    @State private var loaded = false
    @State private var open: FollowEntry?
    private var title: String { kind == "requests" ? L("Takip istekleri") : kind == "followers" ? L("Takipçilerim") : L("Takip ettiklerim") }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(title).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                Spacer()
                Button(L("Kapat")) { dismiss() }.foregroundStyle(Theme.acc)
            }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items) { e in
                        HStack(spacing: 12) {
                            Button { if e.map_label == "name" { open = e } } label: {
                                HStack(spacing: 12) {
                                    AvatarView(uid: e.map_label == "name" ? e.id : nil, name: e.map_label == "name" ? e.display_name : L("Anonim oyuncu"), color: e.color, size: 44)
                                    Text(e.map_label == "name" ? e.display_name : L("Anonim oyuncu")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                                    Spacer()
                                }
                            }.buttonStyle(.plain)
                            if kind == "requests" {
                                Button(L("Kabul")) { Task { if await account.respond(to: e.id, accept: true) { items.removeAll { $0.id == e.id } } } }
                                    .buttonStyle(AccButton(height: 36))
                                Button(L("Sil")) { Task { if await account.respond(to: e.id, accept: false) { items.removeAll { $0.id == e.id } } } }
                                    .buttonStyle(GhostButton(height: 36))
                            } else if kind == "followers" {
                                Button(L("Çıkar")) { Task { if await account.respond(to: e.id, accept: false) { items.removeAll { $0.id == e.id } } } }
                                    .buttonStyle(GhostButton(height: 36))
                            }
                        }.padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    if items.isEmpty && loaded {
                        Text(kind == "requests" ? L("Bekleyen istek yok.") : L("Liste boş.")).font(.footnote).foregroundStyle(Theme.text2).padding(.top, 20)
                    }
                }
            }
        }
        .padding(16).background(Theme.bg.ignoresSafeArea())
        .task { items = await account.followList(kind); loaded = true }
        .sheet(item: $open) { e in PlayerProfileView(account: account, uid: e.id).modifier(AppearanceScheme()) }
    }
}

/// Başka bir oyuncunun profili: Instagram mantığı. Açık profilde herkes, kapalıda yalnızca onaylı takipçiler gönderileri görür.
struct PlayerProfileView: View {
    @ObservedObject var account: AccountStore
    let uid: String
    @Environment(\.dismiss) private var dismiss
    @State private var sum: PlayerSummary?
    @State private var status: String?
    @State private var items: [PostItem] = []
    @State private var loaded = false
    @State private var viewer: ViewerStart?
    @State private var confirmUnfollow = false
    @State private var reportOpen = false
    @State private var blockOpen = false
    @State private var busy = false
    @State private var note: String?
    private let cols = [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)]
    private var isMe: Bool { uid == account.userIdValue }
    private var shownName: String { sum.map { $0.map_label == "name" || isMe ? $0.display_name : L("Anonim oyuncu") } ?? "" }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                topBar
                if let s = sum {
                    header(s)
                    if !isMe { followButton(s) }
                    if let n = note { Text(n).font(.footnote).foregroundStyle(Theme.text2) }
                    if s.can_see {
                        if s.posts > 0 { SharedStatsCard(s: s) }
                        if items.isEmpty && loaded {
                            VStack(spacing: 8) {
                                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 30)).foregroundStyle(Theme.text3)
                                Text(L("Henüz gönderi yok")).font(.headline).foregroundStyle(Theme.text)
                            }.padding(.top, 24)
                        }
                        grid
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: "lock.fill").font(.title2).foregroundStyle(Theme.text3)
                            Text(L("Bu profil kapalı")).font(.headline).foregroundStyle(Theme.text)
                            Text(L("Gönderileri görmek için takip isteği gönder; kabul edilirse görünür.")).font(.footnote).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                        }.padding(.top, 24).padding(.horizontal, 20)
                    }
                } else if loaded {
                    Text(L("Profil bulunamadı")).foregroundStyle(Theme.text2).padding(.top, 40)
                } else { ProgressView().padding(.top, 40) }
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .task { await reload() }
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

    private var topBar: some View {
        HStack {
            Text(shownName).font(.headline).foregroundStyle(Theme.text).lineLimit(1)
            Spacer()
            if !isMe && sum != nil {
                Menu {
                    Button(role: .destructive) { blockOpen = true } label: { Label(L("Engelle"), systemImage: "nosign") }
                    Button { reportOpen = true } label: { Label(L("Şikâyet et"), systemImage: "flag") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                        .frame(width: 38, height: 38).background(Theme.card, in: Circle())
                }.accessibilityLabel(L("Diğer"))
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                    .frame(width: 38, height: 38).background(Theme.card, in: Circle())
            }.accessibilityLabel(L("Kapat"))
        }
    }

    private func header(_ s: PlayerSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 18) {
                AvatarView(uid: s.map_label == "name" || isMe ? uid : nil, name: shownName, color: s.color, size: 88)
                    .overlay(Circle().stroke(Color(hex: s.color), lineWidth: 3).padding(-4))
                HStack(spacing: 0) {
                    stat(s.posts, L("gönderi")); stat(s.followers, L("takipçi")); stat(s.following, L("takip"))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(shownName).font(.headline).foregroundStyle(Theme.text)
                    Image(systemName: s.visibility == "open" ? "globe" : "lock.fill").font(.caption2).foregroundStyle(Theme.text3)
                }
                if let u = s.username, !u.isEmpty { Text("@" + u).font(.subheadline).foregroundStyle(Theme.text2) }
                if let b = s.bio, !b.isEmpty { Text(b).font(.subheadline).foregroundStyle(Theme.text) }
                Label(LF("%d alan", s.cells), systemImage: "hexagon.fill").font(.footnote).foregroundStyle(Theme.text2)
            }
        }
    }

    @ViewBuilder private func followButton(_ s: PlayerSummary) -> some View {
        Button {
            if status == nil { Task { await toggleFollow() } } else { confirmUnfollow = true }
        } label: {
            HStack(spacing: 6) {
                if busy { ProgressView().tint(status == nil ? Theme.onAcc : Theme.text) }
                else if status == "accepted" { Image(systemName: "checkmark") }
                else if status == "pending" { Image(systemName: "clock") }
                Text(status == "accepted" ? L("Takiptesin") : status == "pending" ? L("İstek gönderildi") : (s.visibility == "closed" ? L("Takip isteği gönder") : L("Takip et")))
            }.frame(maxWidth: .infinity)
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
                        .overlay(alignment: .bottomLeading) {
                            if let d = it.post.distance_km, d > 0 {
                                Text(Fmt.num(d / (Units.distDiv / 1000), 1) + " " + Units.distUnit).font(.caption2.weight(.bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 7).frame(height: 20).background(.black.opacity(0.55), in: Capsule()).padding(6)
                            }
                        }
                        .clipped().contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func stat(_ n: Int, _ l: String) -> some View {
        VStack(spacing: 2) { Text("\(n)").font(.title3.weight(.bold)).foregroundStyle(Theme.text); Text(l).font(.footnote).foregroundStyle(Theme.text2) }.frame(maxWidth: .infinity)
    }

    private func reload() async {
        sum = await account.summary(uid); status = sum?.follow_status
        await loadPosts(); loaded = true
    }
    private func toggleFollow() async {
        busy = true; defer { busy = false }
        if status == nil { await account.follow(uid) } else { await account.unfollow(uid) }
        status = await account.followStatus(uid)
        sum = await account.summary(uid); await loadPosts()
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
        configuration.label.font(.headline)
            .foregroundStyle(filled ? Theme.onAcc : Theme.text).frame(maxWidth: .infinity, minHeight: 46)
            .background((filled ? Theme.acc : Theme.card2).opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
