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
                LazyVStack(spacing: 8) { if tab == 0 { feedRows } else { boardRows } }
            }
        }
        .padding(16).background(Theme.bg.ignoresSafeArea())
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
        return VStack(spacing: 12) {
            HStack(spacing: 0) {
                cell("\(s?.owned ?? 0)", L("alanın"))
                cell(String(format: "%.2f", Double(s?.owned ?? 0) * 0.0003071), "km²")
                cell("\(s?.shielded ?? 0)", L("kalkanlı"))
                cell(s?.rank.map { "#\($0)" } ?? "–", L("sıran"))
            }
            if let n = s?.next_shield, let d = Self.parse(n) {
                Text(LF("Sıradaki kalkan bitişi: %@", d.formatted(.relative(presentation: .named).locale(AppLang.locale)))).font(.footnote).foregroundStyle(Theme.text2)
            }
            if let e = s?.enclosed, e > 0 { Text(LF("%d hücreyi kuşatarak aldın", e)).font(.footnote).foregroundStyle(Theme.text2) }
        }.padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private func cell(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) { Text(v).font(.title3.weight(.bold)).foregroundStyle(Theme.text); Text(l).font(.caption).foregroundStyle(Theme.text2) }.frame(maxWidth: .infinity)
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
            Text(L("Henüz hareket yok. Bir aktiviteyi \"Herkese açık\" yaptığında kazandığın ve kaybettiğin alanlar burada görünür.")).font(.footnote).foregroundStyle(Theme.text2).multilineTextAlignment(.center).padding(.top, 24)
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
                Circle().fill(Color(hex: r.color)).frame(width: 30, height: 30)
                Text(r.is_me ? L("Sen") : r.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                Text("\(r.cells)").font(.subheadline.weight(.bold)).foregroundStyle(Theme.text)
                Text(L("alan")).font(.caption).foregroundStyle(Theme.text2)
            }.padding(12).background(r.is_me ? Theme.acc.opacity(0.18) : Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        if board.isEmpty && loaded { Text(L("Sıralama boş.")).font(.footnote).foregroundStyle(Theme.text2).padding(.top, 24) }
    }

    static func parse(_ s: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }
}
