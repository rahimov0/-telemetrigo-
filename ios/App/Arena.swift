import SwiftUI

/// Alan oyunu: kendi durumun, sıralama ve etkinlik akışı (kimin neyi aldığı)
struct ArenaSheet: View {
    @ObservedObject var account: AccountStore
    var onJump: (UInt64) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("feedSeen") private var feedSeen = 0.0
    @State private var tab = 0
    @State private var stats: MyStats?
    @State private var board: [BoardRow] = []
    @State private var friendsOnly = false
    @State private var feed: [FeedItem] = []
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(L("Alan oyunu")).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                Spacer()
                Button(L("Kapat")) { dismiss() }.foregroundStyle(Theme.acc)
            }
            statsCard
            if let n = account.syncNote { Text(n).font(.footnote).foregroundStyle(Color.orange).multilineTextAlignment(.center) }
            Picker("", selection: $tab) { Text(L("Akış")).tag(0); Text(L("Sıralama")).tag(1) }.pickerStyle(.segmented)
            if tab == 1 {
                Picker("", selection: $friendsOnly) { Text(L("Herkes")).tag(false); Text(L("Arkadaşlar")).tag(true) }.pickerStyle(.segmented)
            }
            ScrollView {
                LazyVStack(spacing: 8) {
                    if loaded && (stats?.owned ?? 0) == 0 && tab == 0 { howTo.padding(.bottom, 6) }
                    if tab == 0 { feedRows } else { boardRows }
                }
            }
        }
        .padding(16).padding(.top, 4).background(Theme.bg.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .task { await load() }
        .task(id: friendsOnly) { board = await account.leaderboard(friends: friendsOnly) }
        .onDisappear { feedSeen = Date().timeIntervalSince1970 }
    }

    private func load() async {
        async let s = account.myStats(); async let f = account.feed(); async let b = account.leaderboard(friends: false)
        stats = await s; feed = await f; board = await b; loaded = true
    }

    private var statsCard: some View {
        let s = stats
        let owned = s?.owned ?? 0
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(owned.formatted(.number.locale(AppLang.locale))).font(.system(size: 44, weight: .heavy, design: .rounded)).foregroundStyle(tint)
                Text(L("alan")).font(.title3.weight(.semibold)).foregroundStyle(Theme.text2)
                Spacer()
                if let r = s?.rank, owned > 0 {
                    Label("#\(r)", systemImage: "trophy.fill").font(.subheadline.weight(.bold)).foregroundStyle(tint)
                        .padding(.horizontal, 12).frame(height: 34).background(tint.opacity(0.18), in: Capsule())
                }
            }
            HStack(spacing: 8) {
                chip("shield.fill", "\(s?.shielded ?? 0)", L("kalkanlı"))
                chip("scribble.variable", "\(s?.enclosed ?? 0)", L("kuşatılan"))
                chip("map", String(format: "%.2f", Double(owned) * 0.0003071), "km²")
            }
            if let n = s?.next_shield, let d = Self.parse(n) {
                Label(LF("Sıradaki kalkan bitişi: %@", d.formatted(.relative(presentation: .named).locale(AppLang.locale))), systemImage: "clock").font(.footnote).foregroundStyle(Theme.text2)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [tint.opacity(0.22), Theme.card], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    private var tint: Color { Color(hex: account.profile?.color ?? "#FF6A1A") }
    private func chip(_ icon: String, _ v: String, _ l: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption.weight(.bold)).foregroundStyle(tint)
            Text(v).font(.subheadline.weight(.bold)).foregroundStyle(Theme.text)
            Text(l).font(.caption).foregroundStyle(Theme.text2)
        }.padding(.horizontal, 10).frame(height: 32).background(Theme.card2, in: Capsule())
    }

    /// Hiç alanı yokken: nasıl oynanır
    private var howTo: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Nasıl oynanır")).font(.headline).foregroundStyle(Theme.text)
            step("figure.walk", L("Yürü ya da koş"), L("Kaydettiğin her aktivitede geçtiğin yerler altıgenlere dönüşür."))
            step("person.2.fill", L("Herkese açık yap"), L("Kayıt ekranında ya da aktivite detayında \"Herkese açık\"ı seç; alanların haritaya işlenir."))
            step("shield.fill", L("24 saat kalkan"), L("Aldığın alan 24 saat kimse tarafından alınamaz. Aynı yerden tekrar geçersen kalkan yenilenir."))
            step("scribble.variable", L("Döngü kapat"), L("Kapalı bir halka yürürsen içinde kalan alan da senin olur."))
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    private func step(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .bold)).foregroundStyle(tint).frame(width: 36, height: 36).background(tint.opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                Text(text).font(.footnote).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var feedRows: some View {
        ForEach(feed) { it in
            Button {
                if let c = it.cell { onJump(UInt64(bitPattern: c)); dismiss() }
            } label: {
                HStack(spacing: 12) {
                    Circle().fill(Color(hex: it.actor_color)).frame(width: 34, height: 34)
                        .overlay(Image(systemName: it.about_me ? "exclamationmark" : "hexagon.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(.white))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(text(it)).font(.subheadline.weight(.semibold)).foregroundStyle(it.about_me ? Color.red : Theme.text).multilineTextAlignment(.leading)
                        if let d = it.date { Text(d.formatted(.relative(presentation: .named).locale(AppLang.locale))).font(.caption).foregroundStyle(Theme.text2) }
                    }
                    Spacer()
                    if it.cell != nil { Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.text3) }
                }.padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }.buttonStyle(.plain)
        }
        if feed.isEmpty && loaded {
            VStack(spacing: 6) {
                Image(systemName: "bell.slash").font(.title2).foregroundStyle(Theme.text3)
                Text(L("Henüz hareket yok")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                Text(L("Kazandığın ve kaybettiğin alanlar burada görünür.")).font(.footnote).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
            }.padding(.top, 14)
        }
    }
    private func text(_ it: FeedItem) -> String {
        switch (it.kind, it.mine, it.about_me) {
        case ("gained", true, _): return LF("%d yeni alan kazandın", it.n)
        case ("gained", false, _): return LF("%@ %d yeni alan aldı", it.actor_name, it.n)
        case ("took", true, _): return LF("Başkasından %d alan aldın", it.n)
        case ("took", _, true): return LF("%@ senin %d alanını aldı", it.actor_name, it.n)
        default: return it.actor_name
        }
    }

    @ViewBuilder private var boardRows: some View {
        ForEach(board) { r in
            HStack(spacing: 12) {
                Text("\(r.rank)").font(.subheadline.weight(.bold)).foregroundStyle(r.rank <= 3 ? Theme.acc : Theme.text2).frame(width: 28)
                AvatarView(uid: r.id, name: r.display_name, color: r.color, size: 30)
                Text(r.is_me ? L("Sen") : r.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                Text("\(r.cells)").font(.subheadline.weight(.bold)).foregroundStyle(Theme.text)
                Text(L("alan")).font(.caption).foregroundStyle(Theme.text2)
            }.padding(12).background(alignment: .leading) {
                GeometryReader { g in
                    Color(hex: r.color).opacity(0.14).frame(width: g.size.width * CGFloat(r.cells) / CGFloat(max(board.first?.cells ?? 1, 1)))
                }.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }.background(r.is_me ? Theme.acc.opacity(0.18) : Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        if (board.isEmpty || board.allSatisfy { $0.cells == 0 }) && loaded {
            VStack(spacing: 6) {
                Image(systemName: "trophy").font(.title2).foregroundStyle(Theme.text3)
                Text(L("Sıralama henüz boş")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                Text(L("İlk alanını alan sıralamaya girer.")).font(.footnote).foregroundStyle(Theme.text2)
            }.padding(.top, 14)
        }
    }

    static func parse(_ s: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }
}
