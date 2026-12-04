import SwiftUI

/// Profil sekmesinde hesap kartının altı: oyuncu ara, takip istekleri, takipçi/takip listeleri
struct SocialBar: View {
    @ObservedObject var account: AccountStore
    @State private var search = false
    @State private var list: ListKind?
    @State private var pending = 0
    enum ListKind: String, Identifiable { case requests, followers, following; var id: String { rawValue } }

    var body: some View {
        if account.signedIn && account.profile != nil {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button { search = true } label: { Label(L("Oyuncu ara"), systemImage: "magnifyingglass").frame(maxWidth: .infinity) }.buttonStyle(GhostButton(height: 44))
                    Button { list = .requests } label: {
                        Label(pending > 0 ? LF("İstekler (%d)", pending) : L("İstekler"), systemImage: "person.badge.clock").frame(maxWidth: .infinity)
                    }.buttonStyle(GhostButton(height: 44))
                }
                HStack(spacing: 10) {
                    Button { list = .followers } label: { Text(L("Takipçilerim")).frame(maxWidth: .infinity) }.buttonStyle(GhostButton(height: 44))
                    Button { list = .following } label: { Text(L("Takip ettiklerim")).frame(maxWidth: .infinity) }.buttonStyle(GhostButton(height: 44))
                }
            }
            .task { pending = await account.followList("requests").count }
            .sheet(isPresented: $search) { PlayerSearchSheet(account: account).modifier(AppearanceScheme()) }
            .sheet(item: $list, onDismiss: { Task { pending = await account.followList("requests").count } }) { k in
                FollowListSheet(account: account, kind: k.rawValue).modifier(AppearanceScheme())
            }
        }
    }
}

private struct Dot: View {
    let hex: String
    var body: some View { Circle().fill(Color(hex: hex)).frame(width: 34, height: 34) }
}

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
                Text(L("Oyuncu ara")).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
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
                                Dot(hex: h.color)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(h.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                                    Text(h.visibility == "open" ? L("Açık profil") : L("Kapalı profil")).font(.caption).foregroundStyle(Theme.text2)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.text3)
                            }.padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }.buttonStyle(.plain)
                    }
                    if hits.isEmpty && searched && q.trimmingCharacters(in: .whitespaces).count >= 2 {
                        Text(L("Sonuç yok. Yalnızca adını haritada gösteren oyuncular aranabilir.")).font(.footnote).foregroundStyle(Theme.text2).multilineTextAlignment(.center).padding(.top, 20)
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
                                    Dot(hex: e.color)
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
    @State private var items: [(RemotePost, URL)] = []
    @State private var loaded = false
    @State private var big: URL?
    private let cols = [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)]

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack { Spacer(); Button(L("Kapat")) { dismiss() }.foregroundStyle(Theme.acc) }
                if let s = sum {
                    Circle().fill(Color(hex: s.color)).frame(width: 84, height: 84)
                        .overlay(Text(String(s.display_name.prefix(1)).uppercased()).font(.largeTitle.weight(.bold)).foregroundStyle(.white))
                    Text(s.display_name).font(.title2.weight(.bold)).foregroundStyle(Theme.text)
                    HStack(spacing: 0) {
                        stat(s.posts, L("gönderi")); stat(s.followers, L("takipçi")); stat(s.following, L("takip")); stat(s.cells, L("alan"))
                    }.padding(.vertical, 14).background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    if uid != account.userIdValue {
                        Button {
                            Task {
                                if status == nil { await account.follow(uid) } else { await account.unfollow(uid) }
                                status = await account.followStatus(uid)
                                sum = await account.summary(uid); await loadPosts()
                            }
                        } label: {
                            Text(status == "accepted" ? L("Takiptesin") : status == "pending" ? L("İstek gönderildi") : L("Takip et")).frame(maxWidth: .infinity)
                        }.buttonStyle(AccButton(height: 46))
                    }
                    if s.can_see {
                        if items.isEmpty && loaded {
                            Text(L("Henüz gönderi yok")).font(.footnote).foregroundStyle(Theme.text2).padding(.top, 16)
                        }
                        LazyVGrid(columns: cols, spacing: 2) {
                            ForEach(items, id: \.0.id) { it in
                                Button { big = it.1 } label: {
                                    Color.clear.aspectRatio(1, contentMode: .fit)
                                        .overlay(AsyncImage(url: it.1) { ph in
                                            if let i = ph.image { i.resizable().scaledToFill() } else { Theme.card }
                                        })
                                        .clipped().contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: "lock.fill").font(.title2).foregroundStyle(Theme.text3)
                            Text(L("Bu profil kapalı")).font(.headline).foregroundStyle(Theme.text)
                            Text(L("Gönderileri görmek için takip isteği gönder; kabul edilirse görünür.")).font(.footnote).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                        }.padding(.top, 20)
                    }
                } else if loaded {
                    Text(L("Profil bulunamadı")).foregroundStyle(Theme.text2).padding(.top, 40)
                } else { ProgressView().padding(.top, 40) }
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .task {
            sum = await account.summary(uid); status = sum?.follow_status
            await loadPosts(); loaded = true
        }
        .fullScreenCover(item: Binding(get: { big.map { BigImage(url: $0) } }, set: { big = $0?.url })) { b in
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                AsyncImage(url: b.url) { ph in if let i = ph.image { i.resizable().scaledToFit() } else { ProgressView() } }
                Button { big = nil } label: { Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white.opacity(0.8)).padding() }
            }
        }
    }
    private func stat(_ n: Int, _ l: String) -> some View {
        VStack(spacing: 2) { Text("\(n)").font(.headline).foregroundStyle(Theme.text); Text(l).font(.caption).foregroundStyle(Theme.text2) }.frame(maxWidth: .infinity)
    }
    private func loadPosts() async {
        guard sum?.can_see == true else { items = []; return }
        let posts = await account.fetchPosts(of: uid)
        var out: [(RemotePost, URL)] = []
        for p in posts { if let u = await account.signedURL(p.media_path) { out.append((p, u)) } }
        items = out
    }
}
private struct BigImage: Identifiable { let url: URL; var id: String { url.absoluteString } }
