import SwiftUI
import PhotosUI
import KrovaCore

/// "3 dk", "2 sa" gibi göreli zaman
func timeAgo(_ d: Date?) -> String {
    guard let d else { return "" }
    let f = RelativeDateTimeFormatter(); f.locale = AppLang.locale; f.unitsStyle = .short
    return f.localizedString(for: d, relativeTo: Date())
}

/// Tempo (saniye/km) → "5:12 /km" (mil seçiliyse /mi)
func paceText(_ secPerKm: Int) -> String {
    let v = Units.imperial ? Double(secPerKm) * 1.609344 : Double(secPerKm)
    let s = Int(v.rounded())
    return String(format: "%d:%02d", s / 60, s % 60) + " " + Units.paceUnit
}

/// Özel kovadaki profil medyası için kısa ömürlü imzalı adresleri önbellekler
@MainActor final class MediaSigner {
    static let shared = MediaSigner()
    weak var account: AccountStore?
    private var cache: [String: (url: URL, until: Date)] = [:]
    func url(uid: String, kind: String) async -> URL? {
        let p = AccountStore.mediaPath(uid, kind)
        if let c = cache[p], c.until > Date() { return c.url }
        if let a = account, let u = await a.signMedia([p])[p] {
            cache[p] = (u, Date().addingTimeInterval(600))
            return u
        }
        return nil
    }
    func forget(_ uid: String, _ kind: String) { cache[AccountStore.mediaPath(uid, kind)] = nil }
}

/// Profil resmi: sunucudaki resim (izin varsa), yoksa renkli baş harf
struct AvatarView: View {
    let uid: String?
    let name: String
    let color: String
    var size: CGFloat = 44
    @State private var url: URL?
    init(uid: String?, name: String, color: String, size: CGFloat = 44) { self.uid = uid; self.name = name; self.color = color; self.size = size }
    var body: some View {
        ZStack {
            Circle().fill(Color(hex: color).opacity(0.9))
            Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white)
            if let fake = QAFake.avatar(uid) {
                Image(uiImage: fake).resizable().scaledToFill()
            } else if let url {
                AsyncImage(url: url) { phase in
                    if let img = phase.image { img.resizable().scaledToFill() }
                }
            }
        }
        .frame(width: size, height: size).clipShape(Circle())
        .task(id: uid) { if let uid { url = await MediaSigner.shared.url(uid: uid, kind: "a") } else { url = nil } }
    }
}

/// Liste satırları için küçük kapsül düğme
struct PillButton: ButtonStyle {
    var filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold)).lineLimit(1)
            .foregroundStyle(filled ? Theme.bg : Theme.text)
            .padding(.horizontal, 13).frame(height: 30)
            .background(filled ? Theme.accent : Theme.card2, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Sade, kapsül biçimli sekme seçici
struct PillTabs<V: Hashable>: View {
    @Binding var selection: V
    let options: [(V, String)]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = selection == o.0
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeOut(duration: 0.18)) { selection = o.0 }
                } label: {
                    Text(o.1).font(.subheadline.weight(on ? .semibold : .medium)).foregroundStyle(on ? Theme.text : Theme.text2)
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .background(on ? Theme.card2 : Color.clear, in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(3).background(Theme.card, in: Capsule())
    }
}

/// Profil üst bölümü: kapak, üstüne binen profil fotoğrafı ve yanında sayılar. Kendi ve başkasının profilinde ortak.
struct ProfileHero<Stats: View, CoverMenu: View, AvatarMenu: View>: View {
    var cover: UIImage? = nil
    var coverUID: String? = nil
    var avatar: UIImage? = nil
    var avatarUID: String? = nil
    let name: String
    let color: String
    var onAvatarTap: () -> Void
    @ViewBuilder var stats: () -> Stats
    @ViewBuilder var coverMenu: () -> CoverMenu
    @ViewBuilder var avatarMenu: () -> AvatarMenu
    @State private var coverURL: URL?
    private let avatarSize: CGFloat = 108
    /// Kenardan kenara kapak: durum çubuğunun altına kadar uzanır (inset = üst güvenli alan)
    private var bleedInset: CGFloat? = nil
    func fullBleed(_ inset: CGFloat) -> ProfileHero { var c = self; c.bleedInset = inset; return c }

    init(cover: UIImage? = nil, coverUID: String? = nil, avatar: UIImage? = nil, avatarUID: String? = nil, name: String, color: String,
         onAvatarTap: @escaping () -> Void, @ViewBuilder stats: @escaping () -> Stats,
         @ViewBuilder coverMenu: @escaping () -> CoverMenu, @ViewBuilder avatarMenu: @escaping () -> AvatarMenu) {
        self.cover = cover; self.coverUID = coverUID; self.avatar = avatar; self.avatarUID = avatarUID; self.name = name; self.color = color
        self.onAvatarTap = onAvatarTap; self.stats = stats; self.coverMenu = coverMenu; self.avatarMenu = avatarMenu
    }

    var body: some View {
        VStack(spacing: 0) {
            coverView
            HStack(alignment: .top, spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    Button(action: onAvatarTap) {
                        Group {
                            if let avatar { Image(uiImage: avatar).resizable().scaledToFill().frame(width: avatarSize, height: avatarSize).clipShape(Circle()) }
                            else { AvatarView(uid: avatarUID, name: name, color: color, size: avatarSize) }
                        }
                        .overlay(Circle().stroke(Theme.bg, lineWidth: 4).padding(-2))
                    }.buttonStyle(.plain).accessibilityLabel(L("Profil fotoğrafını büyüt"))
                    avatarMenu().offset(x: 3, y: 3)
                }
                .padding(.leading, 14).offset(y: -avatarSize * 0.48).padding(.bottom, -avatarSize * 0.48)
                stats().padding(.top, 12).padding(.trailing, 6)
            }
        }
    }

    private var coverView: some View {
        let bleed = bleedInset
        let shape = UnevenRoundedRectangle(topLeadingRadius: bleed == nil ? 20 : 0, bottomLeadingRadius: bleed == nil ? 20 : 30, bottomTrailingRadius: bleed == nil ? 20 : 30, topTrailingRadius: bleed == nil ? 20 : 0, style: .continuous)
        return Color.clear.aspectRatio(bleed == nil ? 2.5 : 1.55, contentMode: .fit)
            .overlay {
                ZStack {
                    KrovaCoverArt(color: Color(hex: color))
                    if let cover { Image(uiImage: cover).resizable().scaledToFill() }
                    else if let coverURL { AsyncImage(url: coverURL) { ph in if let i = ph.image { i.resizable().scaledToFill() } } }
                    if bleed != nil {
                        LinearGradient(colors: [Color.black.opacity(0.55), .clear, .clear, Color.black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) { coverMenu().padding(10) }
            .clipShape(shape)
            .overlay(shape.stroke(Color.white.opacity(bleed == nil ? 0.06 : 0), lineWidth: 1))
            .task(id: coverUID) { if let u = coverUID { coverURL = await MediaSigner.shared.url(uid: u, kind: "c") } else { coverURL = nil } }
    }
}

extension ProfileHero where CoverMenu == EmptyView, AvatarMenu == EmptyView {
    init(cover: UIImage? = nil, coverUID: String? = nil, avatar: UIImage? = nil, avatarUID: String? = nil, name: String, color: String,
         onAvatarTap: @escaping () -> Void, @ViewBuilder stats: @escaping () -> Stats) {
        self.init(cover: cover, coverUID: coverUID, avatar: avatar, avatarUID: avatarUID, name: name, color: color, onAvatarTap: onAvatarTap,
                  stats: stats, coverMenu: { EmptyView() }, avatarMenu: { EmptyView() })
    }
}

/// Kapak fotoğrafı yokken: marka dili. Koyu zemin, kişinin renginde parıltı, akan rota çizgileri ve silik K logosu.
struct KrovaCoverArt: View {
    var color: Color
    var body: some View {
        ZStack {
            Color(red: 0.043, green: 0.043, blue: 0.051)
            RadialGradient(colors: [color.opacity(0.50), .clear], center: UnitPoint(x: 0.88, y: 0.1), startRadius: 0, endRadius: 280)
            RadialGradient(colors: [Color(red: 1.0, green: 0.353, blue: 0.122).opacity(0.20), .clear], center: UnitPoint(x: 0.05, y: 1.0), startRadius: 0, endRadius: 260)
            Canvas { ctx, size in
                for i in 0..<8 {
                    let t = CGFloat(i) / 7
                    let y0 = size.height * (0.40 + 0.55 * t)
                    var p = Path()
                    p.move(to: CGPoint(x: -10, y: y0))
                    p.addCurve(to: CGPoint(x: size.width + 10, y: y0 - size.height * (0.38 - 0.12 * t)),
                               control1: CGPoint(x: size.width * 0.30, y: y0 - size.height * (0.55 - 0.30 * t)),
                               control2: CGPoint(x: size.width * 0.64, y: y0 + size.height * (0.28 - 0.42 * t)))
                    let glow = 1 - abs(t - 0.5) * 2
                    ctx.stroke(p, with: .color(color.opacity(0.08 + 0.26 * glow)), style: StrokeStyle(lineWidth: 1.0 + 1.8 * t, lineCap: .round))
                }
            }
            KrovaMark(bar: .white.opacity(0.07), arm: color.opacity(0.22), dot: .white.opacity(0.10), height: 220).offset(x: 120, y: 6)
        }
    }
}

/// Fotoğraf değiştirme düğmesi: küçük, köşede
struct CameraBadge: View {
    var size: CGFloat = 24
    var body: some View {
        Image(systemName: "camera.fill").font(.system(size: size * 0.46, weight: .bold)).foregroundStyle(Theme.text)
            .frame(width: size, height: size).background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
    }
}

struct ViewerStart: Identifiable { let id = UUID(); let index: Int }

/// Başkasının gönderilerini sayfa sayfa gezdiren, beğenilebilen görüntüleyici
struct PostViewer: View {
    @ObservedObject var account: AccountStore
    let ownerId: String
    let ownerName: String
    let ownerColor: String
    let items: [PostItem]
    @State private var index: Int
    @State private var likes: [String: Int] = [:]
    @State private var liked: [String: Bool] = [:]
    @Environment(\.dismiss) private var dismiss

    init(account: AccountStore, ownerId: String, ownerName: String, ownerColor: String, items: [PostItem], start: Int) {
        self.account = account; self.ownerId = ownerId; self.ownerName = ownerName; self.ownerColor = ownerColor
        self.items = items; _index = State(initialValue: start)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                AvatarView(uid: ownerId, name: ownerName, color: ownerColor, size: 36)
                Text(ownerName).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                        .frame(width: 36, height: 36).background(Theme.card, in: Circle())
                }.accessibilityLabel(L("Kapat"))
            }.padding(.horizontal, 16).padding(.vertical, 10)
            TabView(selection: $index) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, it in page(it.post, it.full).tag(i) }
            }.tabViewStyle(.page(indexDisplayMode: .never))
        }
        .background(Theme.bg.ignoresSafeArea())
    }

    private func page(_ p: RemotePost, _ url: URL) -> some View {
        let isLiked = liked[p.id] ?? p.liked
        let count = likes[p.id] ?? p.likes
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AsyncImage(url: url) { ph in
                    if let i = ph.image { i.resizable().scaledToFit() }
                    else { Rectangle().fill(Theme.card).aspectRatio(3.0 / 4.0, contentMode: .fit).overlay(ProgressView()) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onTapGesture(count: 2) { toggle(p, onlyLike: true) }
                HStack(spacing: 8) {
                    Button { toggle(p, onlyLike: false) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isLiked ? "heart.fill" : "heart").font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(isLiked ? Color.red : Theme.text)
                            Text("\(count)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                        }
                    }.buttonStyle(.plain).accessibilityLabel(L("Beğen"))
                    Spacer()
                    if let d = p.date {
                        Text(d.formatted(.dateTime.day().month(.abbreviated).year().locale(AppLang.locale))).font(.footnote).foregroundStyle(Theme.text2)
                    }
                    if ownerId != account.userIdValue { PostReportMenu(account: account, ownerId: ownerId, postId: p.id) { dismiss() } }
                }
                chips(p)
                if let c = p.caption, !c.isEmpty {
                    Text(c).font(.subheadline).foregroundStyle(Theme.text).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 28)
        }
    }

    @ViewBuilder private func chips(_ p: RemotePost) -> some View { PostStatChips(p: p) }

    private func toggle(_ p: RemotePost, onlyLike: Bool) {
        let was = liked[p.id] ?? p.liked
        if onlyLike && was { return }
        let now = !was
        let before = likes[p.id] ?? p.likes
        liked[p.id] = now; likes[p.id] = max(0, before + (now ? 1 : -1))
        Task {
            let ok = await account.setLike(p.id, on: now)
            if !ok { liked[p.id] = was; likes[p.id] = before }
        }
    }
}

/// Bildirim merkezi: takip istekleri, yeni takipçiler, beğeniler ve alan olayları
struct NotificationsSheet: View {
    @ObservedObject var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("notifSeen") private var seen = 0.0
    @State private var items: [NotifItem] = []
    @State private var loaded = false
    @State private var openUid: String?
    @State private var followedBack: Set<String> = []
    @State private var handled: Set<String> = []
    @State private var before = 0.0
    @State private var askClear = false
    @State private var clearFailed = false
    /// Temizlenebilenler: bekleyen takip istekleri onay beklediği için kalır
    private var clearable: Bool { items.contains { $0.kind != "follow_request" && !handled.contains($0.id) } }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Text(L("Bildirimler")).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                Spacer()
                if clearable { Button(L("Tümünü temizle")) { askClear = true }.buttonStyle(PillButton(filled: false)) }
                SheetCloseButton { dismiss() }
            }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items.filter { !handled.contains($0.id) }) { n in row(n) }
                    if loaded && items.allSatisfy({ handled.contains($0.id) }) {
                        VStack(spacing: 8) {
                            Image(systemName: "bell").font(.system(size: 32)).foregroundStyle(Theme.text3)
                            Text(L("Henüz bildirim yok")).font(.headline).foregroundStyle(Theme.text)
                            Text(L("Takip istekleri, yeni takipçiler ve beğeniler burada görünür.")).font(.footnote).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                        }.padding(.top, 50).padding(.horizontal, 20)
                    }
                    if !loaded { ProgressView().padding(.top, 40) }
                }
            }
        }
        .padding(16).padding(.top, 4).background(Theme.bg.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .task {
            before = seen
            items = await account.notifications(); loaded = true
            seen = Date().timeIntervalSince1970
        }
        .confirmationDialog(L("Tüm bildirimler silinsin mi?"), isPresented: $askClear, titleVisibility: .visible) {
            Button(L("Tümünü temizle"), role: .destructive) {
                Task {
                    if await account.clearNotifications() { items.removeAll { $0.kind != "follow_request" } } else { clearFailed = true }
                }
            }
        } message: { Text(L("Bekleyen takip istekleri silinmez.")) }
        .alert(L("Bildirimler temizlenemedi. Bağlantını kontrol et."), isPresented: $clearFailed) { Button(L("Tamam")) {} }
        .sheet(item: Binding(get: { openUid.map { UidItem(id: $0) } }, set: { openUid = $0?.id })) { u in
            PlayerProfileView(account: account, uid: u.id).modifier(AppearanceScheme())
        }
    }

    private func message(_ n: NotifItem) -> Text {
        let who = Text(n.actor_name).fontWeight(.semibold)
        switch n.kind {
        case "follow_request": return who + Text(" " + L("seni takip etmek istiyor"))
        case "new_follower": return who + Text(" " + L("seni takip etmeye başladı"))
        case "follow_accepted": return who + Text(" " + L("takip isteğini kabul etti"))
        case "like": return who + Text(" " + L("gönderini beğendi"))
        default: return who
        }
    }

    private func row(_ n: NotifItem) -> some View {
        let fresh = (n.date?.timeIntervalSince1970 ?? 0) > before
        return HStack(spacing: 12) {
            Button { openUid = n.actor } label: {
                HStack(spacing: 12) {
                    AvatarView(uid: n.actor, name: n.actor_name, color: n.actor_color, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        message(n).font(.subheadline).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                        Text(timeAgo(n.date)).font(.caption).foregroundStyle(Theme.text3)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).layoutPriority(1)
            if n.kind == "follow_request" {
                HStack(spacing: 6) {
                    Button(L("Kabul")) { Task { if await account.respond(to: n.actor, accept: true) { handled.insert(n.id) } } }
                        .buttonStyle(PillButton(filled: true))
                    Button { Task { if await account.respond(to: n.actor, accept: false) { handled.insert(n.id) } } } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)) }
                        .buttonStyle(PillButton(filled: false)).accessibilityLabel(L("Sil"))
                }.fixedSize()
            } else if n.kind == "new_follower" && n.follow_status == nil && !followedBack.contains(n.actor) {
                Button(L("Takip et")) { Task { if await account.follow(n.actor) { followedBack.insert(n.actor) } } }
                    .buttonStyle(PillButton(filled: true)).fixedSize()
            } else if fresh {
                Circle().fill(Theme.acc).frame(width: 9, height: 9)
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 12).background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct UidItem: Identifiable { let id: String }


/// Profil fotoğrafını tam ekran gösterir; kendi profilinde yeni fotoğraf seçilebilir
struct AvatarViewer: View {
    let uid: String?
    let local: UIImage?
    let name: String
    let color: String
    var pick: Binding<PhotosPickerItem?>?
    @Environment(\.dismiss) private var dismiss
    @State private var remote: URL?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 28) {
                Spacer()
                ZStack {
                    Circle().fill(Color(hex: color))
                    Text(String(name.prefix(1)).uppercased()).font(.system(size: 120, weight: .bold)).foregroundStyle(.white)
                    if let local { Image(uiImage: local).resizable().scaledToFill() }
                    else if let url = remote { AsyncImage(url: url) { ph in if let i = ph.image { i.resizable().scaledToFill() } } }
                }
                .frame(width: UIScreen.main.bounds.width - 40, height: UIScreen.main.bounds.width - 40).clipShape(Circle())
                if let pick {
                    PhotosPicker(selection: pick, matching: .images) {
                        Label(L("Fotoğrafı değiştir"), systemImage: "camera.fill").font(.headline).foregroundStyle(Theme.onAcc)
                            .padding(.horizontal, 22).frame(height: 46).background(Theme.acc, in: Capsule())
                    }
                }
                Spacer()
            }
            VStack {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 40, height: 40).background(.white.opacity(0.18), in: Circle())
                    }.accessibilityLabel(L("Kapat"))
                }.padding(16)
                Spacer()
            }
        }
        .task { if local == nil, let uid { remote = await MediaSigner.shared.url(uid: uid, kind: "a") } }
        .onChange(of: pick?.wrappedValue) { _, v in if v != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { dismiss() } } }
    }
}


/// Gönderinin altında: aktivite türü, mesafe, süre, tempo
struct PostStatChips: View {
    let p: RemotePost
    var body: some View {
        let div = Units.distDiv / 1000
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], alignment: .leading, spacing: 8) {
            if let t = ActType(rawValue: p.activity_kind ?? "") { chip(t.icon, t.name) }
            if let d = p.distance_km, d > 0 { chip("point.topleft.down.to.point.bottomright.curvepath", Fmt.num(d / div, 2) + " " + Units.distUnit) }
            if let s = p.duration_s, s > 0 { chip("clock", Fmt.dur(Double(s))) }
            if let pc = p.paceSec, ActType(rawValue: p.activity_kind ?? "")?.pace ?? false { chip("bolt.fill", paceText(pc)) }
        }
    }
    private func chip(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(Theme.text)
            .lineLimit(1).padding(.horizontal, 10).frame(height: 30)
            .background(Theme.card, in: Capsule())
    }
}


/// Sayfa başlığındaki kapatma düğmesi: tüm sayfalarda aynı görünür
struct SheetCloseButton: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                .frame(width: 36, height: 36).background(Theme.card, in: Circle())
        }.buttonStyle(.plain).accessibilityLabel(L("Kapat"))
    }
}

/// Başlıktaki kaydet düğmesi: değişiklik yokken soluk, varken vurgulu
struct SheetSaveButton: View {
    var enabled: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(L("Kaydet")).font(.subheadline.weight(.semibold))
                .foregroundStyle(enabled ? Theme.onAcc : Theme.text3).padding(.horizontal, 16).frame(height: 36)
                .background(enabled ? Theme.acc : Theme.card, in: Capsule())
        }.buttonStyle(.plain).disabled(!enabled)
    }
}

/// Sayfa üst satırı: solda kapat, ortada başlık, sağda isteğe bağlı kaydet
struct SheetHeader<T: View>: View {
    let title: String
    var close: () -> Void
    @ViewBuilder var trailing: () -> T
    var body: some View {
        ZStack {
            Text(title).font(.headline).foregroundStyle(Theme.text)
            HStack { SheetCloseButton(action: close); Spacer(); trailing() }
        }.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
    }
}

/// Gönderi menüsü (…): gönderiyi şikâyet et ya da paylaşanı engelle. Apple 1.2: kullanıcı içeriği bildirilebilmeli.
struct PostReportMenu: View {
    @ObservedObject var account: AccountStore
    let ownerId: String
    let postId: String
    var onBlocked: () -> Void = {}
    @State private var reasons = false
    @State private var confirmBlock = false
    @State private var note: String?
    var body: some View {
        Menu {
            Button { reasons = true } label: { Label(L("Gönderiyi şikâyet et"), systemImage: "flag") }
            Button(role: .destructive) { confirmBlock = true } label: { Label(L("Engelle"), systemImage: "nosign") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text2)
                .frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .accessibilityLabel(L("Diğer"))
        .confirmationDialog(L("Şikâyet nedeni"), isPresented: $reasons, titleVisibility: .visible) {
            ForEach([L("Çıplaklık ya da cinsel içerik"), L("Şiddet ya da nefret"), L("Taciz ya da zorbalık"), L("Spam ya da sahte içerik"), L("Diğer")], id: \.self) { r in
                Button(r) { Task { note = await account.report(ownerId, reason: "post:\(postId) " + r) ? L("Şikâyetin alındı. 24 saat içinde incelenecek.") : L("Şikâyet gönderilemedi.") } }
            }
        }
        .alert(L("Bu kişi engellensin mi?"), isPresented: $confirmBlock) {
            Button(L("Engelle"), role: .destructive) { Task { if await account.block(ownerId) { onBlocked() } else { note = L("Engellenemedi.") } } }
            Button(L("Vazgeç"), role: .cancel) {}
        } message: { Text(L("Birbirinizin profillerini ve gönderilerini göremezsiniz.")) }
        .alert(note ?? "", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button(L("Tamam"), role: .cancel) {} }
    }
}
