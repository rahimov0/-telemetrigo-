import SwiftUI
import PhotosUI
import AuthenticationServices
import ImageIO

/// Profilde gösterilen paylaşım (Stüdyo/fotoğraf editöründen dışa aktarılan görsel)
struct ProfilePost: Codable, Identifiable, Hashable {
    var id: String
    var file: String          // Documents/Profil altındaki dosya adı
    var date: Date
    var title: String
    var type: String          // aktivite türü anahtarı
    var caption: String = ""  // paylaşım açıklaması
    var pinned: Bool = false  // profilin en üstüne sabitlenmiş
    var activityId: String? = nil   // hangi aktiviteden üretildi (editörde yeniden açmak için)
    var remoteId: String? = nil     // sunucudaki kimlik; doluysa başkaları (profil gizliliğine göre) görebilir
    var hidden: Bool = false        // kilitli: yalnızca sen görürsün (kilit sekmesi). Eski gönderiler kilitli başlar.
    var stale: Bool = false         // yayında olan görsel düzenlendi; sunucudaki kopya yenilenmeli
    var capSynced: String? = nil    // sunucudaki açıklama (değişirse güncellenir)
    var statsSynced: Bool? = nil    // km/süre sunucuya işlendi mi (eski yüklemeler için sonradan tamamlanır)
    var dateSynced: Bool? = nil     // sunucudaki tarih gerçek paylaşım tarihiyle eşitlendi mi (Akış 24 saati buna göre sayar)

    init(id: String, file: String, date: Date, title: String, type: String, caption: String = "", pinned: Bool = false, activityId: String? = nil) {
        self.id = id; self.file = file; self.date = date; self.title = title; self.type = type
        self.caption = caption; self.pinned = pinned; self.activityId = activityId
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id); file = try c.decode(String.self, forKey: .file)
        date = try c.decode(Date.self, forKey: .date); title = try c.decode(String.self, forKey: .title)
        type = try c.decode(String.self, forKey: .type)
        caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? ""
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        activityId = try c.decodeIfPresent(String.self, forKey: .activityId)
        remoteId = try c.decodeIfPresent(String.self, forKey: .remoteId)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? true
        stale = try c.decodeIfPresent(Bool.self, forKey: .stale) ?? false
        capSynced = try c.decodeIfPresent(String.self, forKey: .capSynced)
        statsSynced = try c.decodeIfPresent(Bool.self, forKey: .statsSynced)
        dateSynced = try c.decodeIfPresent(Bool.self, forKey: .dateSynced)
    }
}

/// Yerel profil: ad, fotoğraf ve paylaşılan görsellerin galerisi (hesap/sunucu yok, yalnızca bu cihazda)
final class ProfileStore: ObservableObject {
    /// Hangi hesaba ait olduğu (nil: hesapsız/yerel kullanım). Her hesabın verisi ayrı klasörde durur; çıkış yapınca ya da hesap değişince diğerinin verisi görünmez.
    private(set) var owner: String?
    private(set) var dir: URL
    @Published var name: String = "" { didSet { UserDefaults.standard.set(name, forKey: nameKey(owner)) } }
    @Published var posts: [ProfilePost] = []
    @Published var avatar: UIImage?
    @Published var cover: UIImage?

    private static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static func folder(for owner: String?) -> URL {
        let d = documents.appendingPathComponent(owner.map { "Profil_" + $0 } ?? "Profil", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func nameKey(_ o: String?) -> String { o.map { "profName_" + $0 } ?? "profName" }
    private var indexURL: URL { dir.appendingPathComponent("gonderiler.json") }
    private var avatarURL: URL { dir.appendingPathComponent("avatar.jpg") }
    private var coverURL: URL { dir.appendingPathComponent("cover.jpg") }

    init() {
        let o = AccountStore.savedUserId()
        owner = o; dir = Self.folder(for: o)
        load()
    }

    private func load() {
        let d = JSONDecoder(); d.dateDecodingStrategy = .millisecondsSince1970
        if let data = try? Data(contentsOf: indexURL), let p = try? d.decode([ProfilePost].self, from: data) {
            posts = p.filter { FileManager.default.fileExists(atPath: url(for: $0).path) }
        } else { posts = [] }
        avatar = UIImage(contentsOfFile: avatarURL.path)
        cover = UIImage(contentsOfFile: coverURL.path)
        name = UserDefaults.standard.string(forKey: nameKey(owner)) ?? ""
    }

    /// Oturum değişince (giriş, çıkış, başka hesap) o hesabın klasörüne geçer
    func switchOwner(_ uid: String?) {
        let key = uid?.lowercased()
        guard key != owner else { return }
        let ud = UserDefaults.standard
        for f in ["avatarRemoved", "coverRemoved"] { ud.set(ud.bool(forKey: f), forKey: f + "_" + (owner ?? "")) }
        owner = key; dir = Self.folder(for: key)
        for f in ["avatarRemoved", "coverRemoved"] { ud.set(ud.bool(forKey: f + "_" + (key ?? "")), forKey: f) }
        load()
    }

    /// Hesap açılmadan önce bu cihazda biriken yerel paylaşımlar, giriş yapan ilk gerçek hesaba devredilir (demo hesap almaz)
    func adoptLegacy(serverIDs: Set<String>) {
        guard let o = owner, !UserDefaults.standard.bool(forKey: "legacyAdopted") else { return }
        let legacy = Self.folder(for: nil)
        let items = (try? FileManager.default.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil)) ?? []
        UserDefaults.standard.set(true, forKey: "legacyAdopted")
        guard !items.isEmpty else { return }
        for u in items { try? FileManager.default.moveItem(at: u, to: dir.appendingPathComponent(u.lastPathComponent)) }
        if let n = UserDefaults.standard.string(forKey: "profName"), !n.isEmpty { UserDefaults.standard.set(n, forKey: nameKey(o)); UserDefaults.standard.removeObject(forKey: "profName") }
        load()
        // Başka hesaptan sızmış sunucu kayıtları (sunucuda bu hesaba ait olmayan) yerelden temizlenir
        // (sunucu en çok 90 gönderi döner; liste doluysa eksik görünenler gerçekten silinmiş sayılmaz, dokunulmaz)
        if !serverIDs.isEmpty, serverIDs.count < 90 {
            for p in posts where p.remoteId != nil && !serverIDs.contains(p.remoteId!) {
                try? FileManager.default.removeItem(at: url(for: p))
                posts.removeAll { $0.id == p.id }
            }
            save()
        }
    }

    func url(for p: ProfilePost) -> URL { dir.appendingPathComponent(p.file) }

    /// Dışa aktarılan görseli galeriye kopyalar (video dosyaları eklenmez)
    func add(imageAt src: URL, title: String, type: String) {
        let ext = src.pathExtension.lowercased()
        guard ["jpg", "jpeg", "png", "heic"].contains(ext) else { return }
        let id = UUID().uuidString
        let file = "\(id).\(ext)"
        do { try FileManager.default.copyItem(at: src, to: dir.appendingPathComponent(file)) } catch { return }
        DispatchQueue.main.async {
            self.posts.insert(ProfilePost(id: id, file: file, date: Date(), title: title, type: type), at: 0)
            self.save()
        }
    }

    /// Editörden gelen görseli (ham veri) galeriye ekler
    func add(data: Data, ext: String, title: String, type: String, caption: String = "", activityId: String? = nil, editState: String? = nil, editPhoto: String? = nil) {
        let id = UUID().uuidString, file = "\(id).\(ext == "png" ? "png" : "jpg")"
        do { try data.write(to: dir.appendingPathComponent(file), options: .atomic) } catch { return }
        saveEdit(id, state: editState, photo: editPhoto)
        DispatchQueue.main.async {
            self.posts.insert(ProfilePost(id: id, file: file, date: Date(), title: title, type: type, caption: caption, activityId: activityId), at: 0)
            self.save()
        }
    }

    /// Hesapla giriş yapınca sunucudaki paylaşımlar bu cihazda yoksa (yeni cihaz, yeniden kurulum) geri yüklenir
    func restoreRemote(_ remote: [RemotePost], account: AccountStore) async {
        let have = Set(posts.compactMap { $0.remoteId })
        let ownerAtStart = owner
        let missing = remote.filter { !have.contains($0.id) }
        guard !missing.isEmpty else { return }
        let urls = await account.signedURLs(missing.map { $0.media_path })
        for r in missing {
            guard let u = urls[r.media_path], let (data, resp) = try? await URLSession.shared.data(from: u),
                  (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300, UIImage(data: data) != nil else { continue }
            let id = UUID().uuidString, file = "\(id).jpg", target = dir
            guard owner == ownerAtStart, (try? data.write(to: target.appendingPathComponent(file), options: .atomic)) != nil else { continue }
            await MainActor.run {
                guard self.owner == ownerAtStart, !self.posts.contains(where: { $0.remoteId == r.id }) else { return }
                var p = ProfilePost(id: id, file: file, date: r.date ?? Date(), title: r.caption ?? "", type: r.activity_kind ?? "", caption: r.caption ?? "")
                p.remoteId = r.id; p.hidden = false; p.capSynced = r.caption ?? ""; p.statsSynced = true; p.dateSynced = true
                self.posts.append(p)
                self.posts.sort { $0.date > $1.date }
                self.save()
            }
        }
    }

    /// Sabitlenenler önce, sonra yeniden eskiye
    var ordered: [ProfilePost] { posts.filter { $0.pinned } + posts.filter { !$0.pinned } }
    static let maxPins = 3

    /// Düzenlenmiş görseli aynı paylaşımın yerine koyar (tarih, sabitleme ve bağlantı korunur)
    func replace(_ p: ProfilePost, data: Data, ext: String, caption: String, editState: String? = nil, editPhoto: String? = nil) {
        let file = "\(UUID().uuidString).\(ext == "png" ? "png" : "jpg")"
        do { try data.write(to: dir.appendingPathComponent(file), options: .atomic) } catch { return }
        saveEdit(p.id, state: editState, photo: editPhoto)
        DispatchQueue.main.async {
            guard let i = self.posts.firstIndex(where: { $0.id == p.id }) else { return }
            try? FileManager.default.removeItem(at: self.url(for: self.posts[i]))
            self.posts[i].file = file; self.posts[i].caption = caption
            if self.posts[i].remoteId != nil { self.posts[i].stale = true }
            self.save()
        }
    }
    /// Yeniden düzenlemek için editör ayarları ve kaynak fotoğraf (base64)
    private func editURL(_ id: String) -> URL { dir.appendingPathComponent("\(id).edit.json") }
    private func saveEdit(_ id: String, state: String?, photo: String?) {
        guard state != nil || photo != nil else { return }
        var d: [String: Any] = [:]
        if let state { d["state"] = state }
        if let photo { d["photo"] = photo }
        if let data = safeJSON(d) { try? data.write(to: editURL(id), options: .atomic) }
    }
    func editData(_ id: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: editURL(id)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    func setCaption(_ p: ProfilePost, _ text: String) {
        guard let i = posts.firstIndex(where: { $0.id == p.id }), posts[i].caption != text else { return }
        posts[i].caption = text; save()
    }
    /// false: sabit sınırı dolu
    @discardableResult func togglePin(_ p: ProfilePost) -> Bool {
        guard let i = posts.firstIndex(where: { $0.id == p.id }) else { return true }
        if !posts[i].pinned && posts.filter({ $0.pinned }).count >= Self.maxPins { return false }
        posts[i].pinned.toggle(); save(); return true
    }

    func setHidden(_ p: ProfilePost, _ hidden: Bool) {
        guard let i = posts.firstIndex(where: { $0.id == p.id }), posts[i].hidden != hidden else { return }
        posts[i].hidden = hidden; save()
    }
    func setRemote(_ p: ProfilePost, _ id: String?, caption: String? = nil) {
        guard let i = posts.firstIndex(where: { $0.id == p.id }) else { return }
        posts[i].remoteId = id; posts[i].stale = false
        posts[i].capSynced = id == nil ? nil : (caption ?? posts[i].caption)
        save()
    }
    func markDateSynced(_ p: ProfilePost) {
        guard let i = posts.firstIndex(where: { $0.id == p.id }) else { return }
        posts[i].dateSynced = true; save()
    }
    func markStatsSynced(_ p: ProfilePost) {
        guard let i = posts.firstIndex(where: { $0.id == p.id }) else { return }
        posts[i].statsSynced = true; save()
    }
    func markCaptionSynced(_ p: ProfilePost, _ caption: String) {
        guard let i = posts.firstIndex(where: { $0.id == p.id }) else { return }
        posts[i].capSynced = caption; save()
    }

    func delete(_ p: ProfilePost) {
        try? FileManager.default.removeItem(at: url(for: p))
        try? FileManager.default.removeItem(at: editURL(p.id))
        posts.removeAll { $0.id == p.id }
        save()
    }

    /// Kırpılmış (kare) profil fotoğrafı
    func setAvatar(_ img: UIImage) {
        try? img.jpegData(compressionQuality: 0.85)?.write(to: avatarURL, options: .atomic)
        avatar = img
        UserDefaults.standard.set(false, forKey: "avatarRemoved")
    }
    /// Kırpılmış (geniş) kapak fotoğrafı
    func setCover(_ img: UIImage) {
        try? img.jpegData(compressionQuality: 0.8)?.write(to: coverURL, options: .atomic)
        cover = img
        UserDefaults.standard.set(false, forKey: "coverRemoved")
    }
    /// Kaldırılınca sunucudaki kopya eşitlemede silinir; o ana dek uzaktaki eski görsel gösterilmesin diye işaret tutulur
    func removeAvatar() { try? FileManager.default.removeItem(at: avatarURL); avatar = nil; UserDefaults.standard.set(true, forKey: "avatarRemoved") }
    func removeCover() { try? FileManager.default.removeItem(at: coverURL); cover = nil; UserDefaults.standard.set(true, forKey: "coverRemoved") }

    private func save() {
        let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970
        try? e.encode(posts).write(to: indexURL, options: .atomic)
    }

    /// Izgara için küçültülmüş önizleme
    static func thumbnail(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

struct ProfileTab: View {
    @AppStorage("units") private var unitsPref = "metric"   // birim değişince ekran yenilensin
    @AppStorage("lang") private var langPref = "auto"
    @ObservedObject var act: ActivityRecorder
    @ObservedObject var health: HealthManager
    @ObservedObject var store: ProfileStore
    @ObservedObject var account: AccountStore
    @State private var pick: PhotosPickerItem?
    @State private var pickCover: PhotosPickerItem?
    @State private var pickAvatarOn = false
    @State private var pickCoverOn = false
    @State private var cropReq: CropRequest?
    @State private var open: ProfilePost?
    @State private var editing: ProfilePost?
    @EnvironmentObject var model: AppModel
    @State private var showSearch = false
    @State private var showAvatar = false
    @State private var askName = false
    @State private var nameDraft = ""
    @State private var showNotifs = false
    @State private var notifBadge = 0
    @AppStorage("notifSeen") private var notifSeen = 0.0
    @State private var lockTab = false
    @State private var showAccount = false
    @State private var listKind: ListKind?
    @State private var sum: PlayerSummary?
    @State private var pending = 0
    @AppStorage("profFilter") private var filter = "all"   // all · sport · drive
    @AppStorage("avatarRemoved") private var avatarRemoved = false
    @AppStorage("coverRemoved") private var coverRemoved = false
    @State private var showDemo = false
    @State private var demoUser = ""
    @State private var demoPass = ""

    private var hasDrive: Bool { store.posts.contains { ActType(rawValue: $0.type)?.kind.group == .drive } }
    private var hasSport: Bool { store.posts.contains { ActType(rawValue: $0.type)?.kind.group != .drive } }
    /// Yalnızca iki tür de varsa süzgeç gösterilir ve uygulanır
    private var mixed: Bool { hasDrive && hasSport }
    private func inFilter(_ t: String) -> Bool {
        guard mixed, filter != "all" else { return true }
        return (ActType(rawValue: t)?.kind.group == .drive) == (filter == "drive")
    }
    private var shownActs: [Activity] { act.activities.filter { inFilter($0.type.rawValue) } }
    private var shownPosts: [ProfilePost] { store.ordered.filter { inFilter($0.type) && $0.hidden == lockTab } }
    private var publicCount: Int { store.posts.filter { !$0.hidden }.count }
    private var totalKm: Double { shownActs.reduce(0) { $0 + $1.distance } / Units.distDiv }
    private let cols = [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)]

    /// Üst güvenli alan (durum çubuğu): GeometryReader ile ölçülür. UIKit penceresinden gövde içinde okumak ekranın güncellenmesini kilitliyordu.
    @State private var topInset: CGFloat = 54

    /// Çıkış yapılmış Profil: yalnızca giriş ekranı (kapak, fotoğraf, sayaç, ızgara yok)
    private var signedOutView: some View {
        ScrollView {
            VStack(spacing: 18) {
                Spacer(minLength: 90)
                Image(systemName: "person.crop.circle.fill").font(.system(size: 76)).foregroundStyle(Theme.acc)
                Text(L("Hesabınla giriş yap")).font(.title.weight(.bold)).foregroundStyle(Theme.text)
                Text(L("Takip et, gönderi paylaş ve Akış'ı gör. Kayıt için hesap gerekmez; rotaların ve sağlık verilerin cihazında kalır."))
                    .font(.subheadline).foregroundStyle(Theme.text2).multilineTextAlignment(.center).padding(.horizontal, 8)
                SignInWithAppleButton(.continue, onRequest: account.prepare, onCompletion: account.complete)
                    .signInWithAppleButtonStyle(.white).frame(height: 50).clipShape(RoundedRectangle(cornerRadius: 12)).padding(.top, 6)
                if let e = account.error { Text(e).font(.footnote).foregroundStyle(Theme.err).multilineTextAlignment(.center) }
                Button(L("Demo hesabıyla gir (App Review)")) { showDemo = true }.font(.footnote).foregroundStyle(Theme.text3).padding(.top, 4)
            }
            .padding(.horizontal, 24).padding(.bottom, 24 + Theme.tabBarSpace)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.bg.ignoresSafeArea())
        .alert(L("Demo girişi"), isPresented: $showDemo) {
            TextField(L("Kullanıcı adı"), text: $demoUser).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField(L("Şifre"), text: $demoPass)
            Button(L("Giriş yap")) { let u = demoUser, p = demoPass; demoPass = ""; Task { await account.demoLogin(u, p) } }
            Button(L("Vazgeç"), role: .cancel) { demoPass = "" }
        } message: { Text(L("Uygulamayı incelemek için hazırlanmış demo hesaba girer.")) }
        .overlay { if account.busy { ProgressView().controlSize(.large) } }
    }

    private var scroller: some View {
        ScrollView {
            VStack(spacing: 18) {
                header
                VStack(spacing: 18) {
                    actions
                    if mixed { PillTabs(selection: $filter, options: [("all", L("Hepsi")), ("sport", L("Spor")), ("drive", L("Sürüş"))]) }
                    galleryTabs
                    gallery
                }.padding(.horizontal, 16)
            }
            .padding(.bottom, 24 + Theme.tabBarSpace)
        }
        .ignoresSafeArea(edges: .top)
        .refreshable { await account.loadProfile(); await reloadSocial() }
        .background(Theme.bg.ignoresSafeArea())
    }

    var body: some View {
        Group { if account.signedIn { scroller } else { signedOutView } }
        .background(GeometryReader { g in Color.clear.onAppear { topInset = g.safeAreaInsets.top }.onChange(of: g.safeAreaInsets.top) { _, v in topInset = v } })
        .sheet(item: $open) { p in
            PostDetail(store: store, account: account, post: p, canEdit: { post in act.activities.contains { $0.id == post.activityId } }) { post in
                open = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editing = post }
            }
        }
        .sheet(item: $editing) { post in
            if let a = act.activities.first(where: { $0.id == post.activityId }) {
                PhotoEditorSheet(gpx: act.gpxText(a), name: a.type.title(a.start), type: a.type.rawValue, steps: nil, kcal: Cal.active(a), lead: a, replacing: post,
                                 restore: store.editData(post.id))
                    .environmentObject(model)
            }
        }
        .task(id: account.profile?.id) { await reloadSocial() }
        .task {
            // QA (yalnızca simülatör denetimi): örnek gönderiler, gönderi ayrıntısı ve kilit sekmesi
            if QA.has("-qaStorePosts") && store.posts.isEmpty {
                let items: [(Int, String, String, String, String, String, String, String)] = [
                    (0, "Koşu", "kosu", "5,64", "33:00", "5:51 /km", "Sabah koşusu, Moda sahili", "qa-run"),
                    (1, "Tırmanış", "tirmanis", "5,40", "1:18:20", "14:30 /km", "Belgrad Ormanı'nda hafta sonu", "qa-hike"),
                    (2, "Bisiklet", "bisiklet", "20,1", "1:02:00", "19,4 km/s", "Boğaz kıyısında akşam turu", "qa-bike"),
                ]
                for it in items.reversed() {
                    if let d = QAArt.post(it.0, title: it.1, km: it.3, time: it.4, pace: it.5).jpegData(compressionQuality: 0.85) {
                        store.add(data: d, ext: "jpg", title: it.1, type: it.2, caption: it.6, activityId: it.7)
                    }
                }
            }
            if QA.has("-qaPosts") && store.posts.isEmpty {
                for (i, c) in [(0, "Sabah koşusu, sahil boyunca"), (1, "")] {
                    let r = UIGraphicsImageRenderer(size: CGSize(width: 1080, height: 1350)).image { ctx in
                        let cols = i == 0 ? [UIColor.systemOrange.cgColor, UIColor.systemPink.cgColor] : [UIColor.systemTeal.cgColor, UIColor.systemBlue.cgColor]
                        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cols as CFArray, locations: [0, 1])!
                        ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 1080, y: 1350), options: [])
                    }
                    if let d = r.jpegData(compressionQuality: 0.8) { store.add(data: d, ext: "jpg", title: i == 0 ? "Koşu" : "Yürüyüş", type: i == 0 ? "kosu" : "yuruyus", caption: c) }
                }
            }
            if QA.has("-qaNotif") || QA.has("-qaSearch") || QA.has("-qaEdit") || QA.has("-qaPost") { for _ in 0..<40 where !account.signedIn || account.profile == nil { try? await Task.sleep(nanoseconds: 1_000_000_000) } }
            if QA.has("-qaNotif") { try? await Task.sleep(nanoseconds: 3_000_000_000); showNotifs = true }
            if QA.has("-qaEdit") { try? await Task.sleep(nanoseconds: 3_000_000_000); showAccount = true }
            if QA.has("-qaSearch") { try? await Task.sleep(nanoseconds: 3_000_000_000); showSearch = true }
            if QA.has("-qaPost") {
                try? await Task.sleep(nanoseconds: 7_000_000_000); open = store.ordered.first
            }
            guard QA.has("-qaLock") else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000); lockTab = true
        }
        .onChange(of: model.tab) { _, t in if t == AppTab.profile { Task { await reloadSocial() } } }
        .fullScreenCover(isPresented: $showAvatar) {
            AvatarViewer(uid: avatarRemoved ? nil : account.userIdValue, local: store.avatar, name: account.profile?.display_name ?? store.name, color: account.profile?.color ?? "#3A3A3C", pick: $pick)
                .modifier(AppearanceScheme())
        }
        .alert(L("Adını düzenle"), isPresented: $askName) {
            TextField(L("Adını yaz"), text: $nameDraft)
            Button(L("Kaydet")) { store.name = nameDraft.trimmingCharacters(in: .whitespaces) }
            Button(L("Vazgeç"), role: .cancel) {}
        }
        .sheet(isPresented: $showSearch) { PlayerSearchSheet(account: account).modifier(AppearanceScheme()) }
        .sheet(isPresented: $showNotifs, onDismiss: { Task { await reloadSocial() }; model.refreshSocialBadge() }) { NotificationsSheet(account: account).modifier(AppearanceScheme()) }
        .sheet(isPresented: $showAccount, onDismiss: { Task { await reloadSocial() } }) { AccountSheet(account: account, store: store).modifier(AppearanceScheme()) }
        .sheet(item: $listKind, onDismiss: { Task { await reloadSocial() } }) { k in FollowListSheet(account: account, kind: k.rawValue).modifier(AppearanceScheme()) }
        .photosPicker(isPresented: $pickAvatarOn, selection: $pick, matching: .images)
        .photosPicker(isPresented: $pickCoverOn, selection: $pickCover, matching: .images)
        .onChange(of: pick) { _, item in
            guard let item else { return }
            Task {
                let img = await loadPickedImage(item)
                try? await Task.sleep(nanoseconds: 700_000_000)
                await MainActor.run { pick = nil; if let img { cropReq = CropRequest(image: img, kind: .avatar) } }
            }
        }
        .onChange(of: pickCover) { _, item in
            guard let item else { return }
            Task {
                let img = await loadPickedImage(item)
                try? await Task.sleep(nanoseconds: 400_000_000)
                await MainActor.run { pickCover = nil; if let img { cropReq = CropRequest(image: img, kind: .cover) } }
            }
        }
        .sheet(item: $cropReq) { r in
            ImageCropSheet(image: r.image, aspect: r.kind == .avatar ? 1 : 2.5, circle: r.kind == .avatar, outWidth: r.kind == .avatar ? 512 : 1200) { out in
                if r.kind == .avatar { store.setAvatar(out) } else { store.setCover(out) }
            }.modifier(AppearanceScheme())
        }
    }

    private func reloadSocial() async {
        if QAFake.on {
            for _ in 0..<60 where account.profile == nil {
                if account.signedIn { await account.loadProfile() }
                if account.profile == nil { try? await Task.sleep(nanoseconds: 500_000_000) }
            }
            if let p = account.profile, p.display_name != "Kenan Rahimov" { account.qaSetProfile(QAFake.me(id: p.id)) }
            sum = QAFake.summary
            QAFake.seedOwn(store)
            pending = 0; notifBadge = 2
            return
        }
        if account.signedIn && account.profile == nil { await account.loadProfile() }
        guard let me = account.userIdValue, account.profile != nil else { sum = nil; pending = 0; notifBadge = 0; return }
        // Ağ hatası ya da iptal edilen istek (sayfayı yenileme, sekme değişimi) son bilinen sayıları silmesin: yalnızca başarılı yanıt yazılır
        if let s = await account.summary(me) { sum = s }
        let remote = await account.fetchPosts(of: me)
        if account.profile?.username != "krova_demo" { store.adoptLegacy(serverIDs: Set(remote.map { $0.id })) }
        await store.restoreRemote(remote, account: account)
        pending = await account.followList("requests").count
        let seen = notifSeen
        notifBadge = await account.notifications().filter { ($0.date?.timeIntervalSince1970 ?? 0) > seen }.count
    }

    private var signedProfile: Bool { account.signedIn && account.profile != nil }

    private var topBar: some View {
        HStack(spacing: 8) {
            Text(account.profile?.username.map { "@" + $0 } ?? account.profile?.display_name ?? (store.name.isEmpty ? L("Profil") : store.name))
                .font(.title3.weight(.bold)).foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 6, y: 1).lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 4)
            if signedProfile {
                iconButton("bell", label: L("Bildirimler"), badge: notifBadge) { showNotifs = true }
                iconButton("magnifyingglass", label: L("Kullanıcı ara")) { showSearch = true }
                iconButton("person.badge.plus", label: L("İstekler"), badge: pending) { listKind = .requests }
            }
        }
    }
    private func iconButton(_ name: String, label: String, badge: Int = 0, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color.black.opacity(0.28), in: Circle())
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.5))
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Circle().fill(Color.orange).frame(width: 9, height: 9).overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1)).offset(x: -1, y: 1)
                    }
                }
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private var displayName: String { account.profile?.display_name ?? (store.name.isEmpty ? L("Profil") : store.name) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .top) {
            ProfileHero(cover: store.cover, coverUID: coverRemoved ? nil : account.userIdValue, avatar: store.avatar, avatarUID: avatarRemoved ? nil : account.userIdValue, name: displayName, color: account.profile?.color ?? "#6B7280",
                        onAvatarTap: { showAvatar = true },
                        stats: {
                            HStack(spacing: 0) {
                                statColumn("\(publicCount)", L("gönderi"), nil)
                                statDivider
                                statColumn(signedProfile ? (sum.map { "\($0.followers)" } ?? "–") : "–", L("takipçi")) { if signedProfile { listKind = .followers } }
                                statDivider
                                statColumn(signedProfile ? (sum.map { "\($0.following)" } ?? "–") : "–", L("takip")) { if signedProfile { listKind = .following } }
                            }
                        },
                        coverMenu: { photoMenu(cover: true) }, avatarMenu: { photoMenu(cover: false) })
                .fullBleed(topInset)
                topBar.padding(.horizontal, 16).padding(.top, topInset + 6)
            }
            HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if account.profile != nil { Text(displayName).font(.title3.weight(.bold)).foregroundStyle(Theme.text) }
                else {
                    Button { nameDraft = store.name; askName = true } label: {
                        HStack(spacing: 6) {
                            Text(store.name.isEmpty ? L("Adını yaz") : store.name).font(.title3.weight(.bold)).foregroundStyle(store.name.isEmpty ? Theme.text3 : Theme.text)
                            Image(systemName: "pencil").font(.caption.weight(.bold)).foregroundStyle(Theme.text3)
                        }
                    }.buttonStyle(.plain)
                }
                if let b = account.profile?.bio, !b.isEmpty { Text(b).font(.subheadline).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true) }
                if let p = account.profile {
                    Label(p.visibility == "open" ? L("Açık profil") : L("Kapalı profil"), systemImage: p.visibility == "open" ? "globe" : "lock.fill")
                        .font(.footnote).foregroundStyle(Theme.text3).padding(.top, 2)
                }
            }
                Spacer(minLength: 8)
                if account.profile != nil { Button { showAccount = true } label: { Text(L("Profili düzenle")) }.buttonStyle(FollowStyle(filled: false)) }
            }.padding(.horizontal, 20)
        }
    }
    private var statDivider: some View { Rectangle().fill(Theme.text3.opacity(0.25)).frame(width: 1, height: 22) }

    private func photoMenu(cover: Bool) -> some View {
        Menu {
            Button { if cover { pickCoverOn = true } else { pickAvatarOn = true } } label: { Label(L("Fotoğraf seç"), systemImage: "photo") }
            if (cover ? store.cover : store.avatar) != nil {
                Button(role: .destructive) { if cover { store.removeCover() } else { store.removeAvatar() } } label: { Label(L("Kaldır"), systemImage: "trash") }
            }
        } label: { CameraBadge(size: cover ? 30 : 24) }
        .accessibilityLabel(cover ? L("Kapak fotoğrafını değiştir") : L("Profil fotoğrafını değiştir"))
    }
    private func statColumn(_ v: String, _ l: String, _ tap: (() -> Void)?) -> some View {
        // Dokunulamayan sütun da aynı renkte kalır (devre dışı düğme soluk görünüyordu)
        Button { tap?() } label: {
            VStack(spacing: 2) {
                Text(v).font(.headline.weight(.bold)).foregroundStyle(Theme.text)
                Text(l).font(.caption).foregroundStyle(Theme.text2).lineLimit(1)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain).allowsHitTesting(tap != nil)
    }

    @ViewBuilder private var actions: some View {
        if !account.signedIn {
            Button { showAccount = true } label: { Label(L("Apple ile giriş yap"), systemImage: "apple.logo").frame(maxWidth: .infinity) }.buttonStyle(AccButton(height: 46))
            Text(L("Takip etmek, Akış'ı görmek ve gönderi paylaşmak için hesap aç.")).font(.footnote).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
        } else if account.profile == nil && account.profileMissing {
            Button { showAccount = true } label: { Text(L("Profilini tamamla")).frame(maxWidth: .infinity) }.buttonStyle(AccButton(height: 46))
        }
    }

    private var stats: some View {
        HStack(spacing: 0) {
            stat(Fmt.num(Double(shownPosts.count)), L("paylaşım"))
            stat(Fmt.num(Double(shownActs.count)), "aktivite")
            stat(Fmt.num(totalKm, 0), Units.distUnit)
        }
        .padding(.vertical, 14).background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(Theme.text)
            Text(l).font(.caption).foregroundStyle(Theme.text2)
        }.frame(maxWidth: .infinity)
    }

    /// TikTok mantığı: ızgara sekmesi herkesin gördüğü gönderiler, kilit sekmesi yalnızca senin gördüklerin
    private var galleryTabs: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { lock in
                Button { withAnimation(.easeOut(duration: 0.15)) { lockTab = lock } } label: {
                    VStack(spacing: 8) {
                        Image(systemName: lock ? "lock" : "square.grid.3x3").font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(lockTab == lock ? Theme.text : Theme.text3)
                        Rectangle().fill(lockTab == lock ? Theme.text : Color.clear).frame(height: 2)
                    }.frame(maxWidth: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(lock ? L("Kilitli gönderiler") : L("Gönderiler"))
            }
        }
    }

    @ViewBuilder private var gallery: some View {
        if shownPosts.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: lockTab ? "lock" : "photo.on.rectangle.angled").font(.system(size: 34)).foregroundStyle(Theme.text3)
                Text(lockTab ? L("Kilitli gönderi yok") : (store.posts.isEmpty ? L("Henüz paylaşım yok") : L("Bu türde paylaşım yok"))).font(.headline).foregroundStyle(Theme.text)
                Text(lockTab ? L("Kilitlediğin gönderileri yalnızca sen görürsün. Bir gönderiyi açıp kilidi açarsan profilinde herkese görünür.")
                             : (store.posts.isEmpty ? L("Bir aktiviteyi fotoğrafa ekleyip \"Profilde paylaş\"a bastığında görsel burada birikir ve takipçilerin görür.") : L("Üstteki seçimi \"Hepsi\" yaparak tüm paylaşımlarını görebilirsin.")))
                    .font(.subheadline).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
            }.padding(.vertical, 40).padding(.horizontal, 20)
        } else {
            LazyVGrid(columns: cols, spacing: 2) {
                ForEach(shownPosts) { p in
                    Button { open = p } label: { PostThumb(url: store.url(for: p), locked: lockTab) }.buttonStyle(.plain)
                        .overlay(alignment: .topTrailing) {
                            if p.pinned { Image(systemName: "pin.fill").font(.caption.weight(.bold)).foregroundStyle(.white).padding(6)
                                .background(.black.opacity(0.45), in: Circle()).padding(6) }
                        }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

struct PostThumb: View {
    let url: URL
    var locked = false
    var badge: String? = nil
    @State private var img: UIImage?
    var body: some View {
        Color(Theme.card).aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                if let img {
                    // Hiçbir paylaşım kırpılmaz: bulanık arka plan + tam görüntü; böylece hepsi aynı ölçekte ve eksiksiz görünür
                    ZStack {
                        Image(uiImage: img).resizable().scaledToFill().blur(radius: 14).opacity(0.75)
                        Image(uiImage: img).resizable().scaledToFit()
                    }
                }
            }
            .overlay { if locked { Color.black.opacity(0.28) } }
            .overlay(alignment: .bottomLeading) {
                if locked {
                    Image(systemName: "lock.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(.black.opacity(0.55), in: Circle()).padding(6)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Text(badge).font(.caption2.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 7).frame(height: 20).background(.black.opacity(0.55), in: Capsule()).padding(6)
                }
            }
            .clipped()
            .task(id: url) { img = await Task.detached { ProfileStore.thumbnail(url, maxPixel: 500) }.value }
    }
}

struct PostDetail: View {
    @AppStorage("lang") private var langPref = "auto"   // dil değişince bu ekran da yeniden çizilsin
    @ObservedObject var store: ProfileStore
    @ObservedObject var account: AccountStore
    let post: ProfilePost
    var canEdit: (ProfilePost) -> Bool = { _ in false }
    var onEdit: (ProfilePost) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    @State private var editing = false
    @State private var draft = ""
    @State private var pinFull = false
    @State private var likeCount: Int?
    @State private var remote: RemotePost?
    @FocusState private var focus: Bool
    private var cur: ProfilePost { store.posts.first { $0.id == post.id } ?? post }
    private var visibilityNote: String? {
        if cur.hidden { return L("Bu gönderiyi yalnızca sen görürsün.") }
        if !account.signedIn { return L("Hesap açarsan takipçilerin bu gönderiyi görebilir.") }
        return L("Profilinde görünüyor; takipçilerin ve (açık profilse) herkes görebilir.")
    }
    /// Sunucudaki sınırla aynı
    static let maxCaption = 300

    /// Açıklama: dokununca yerinde düzenlenir (editöre gitmeden). Kaydet'e basınca saklanır ve sunucuya gider.
    @ViewBuilder private var captionBlock: some View {
        if editing {
            // Düğmeler alanın üstünde: klavye açıkken de görünür kalsın
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("\(draft.count)/\(Self.maxCaption)").font(.caption).monospacedDigit().foregroundStyle(Theme.text3)
                    Spacer()
                    Button(L("Vazgeç")) { focus = false; editing = false }.buttonStyle(PillButton(filled: false))
                    Button(L("Kaydet")) {
                        store.setCaption(cur, draft.trimmingCharacters(in: .whitespacesAndNewlines))
                        focus = false; editing = false
                    }.buttonStyle(PillButton(filled: true))
                }
                TextField(L("Açıklama ekle…"), text: $draft, axis: .vertical)
                    .lineLimit(2...8).focused($focus)
                    .onChange(of: draft) { _, t in if t.count > Self.maxCaption { draft = String(t.prefix(Self.maxCaption)) } }
                    .onAppear { DispatchQueue.main.async { focus = true } }
                    .padding(12).foregroundStyle(Theme.text)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.text3.opacity(0.4), lineWidth: 1))
            }
        } else {
            Button { draft = cur.caption; editing = true } label: {
                HStack(alignment: .top, spacing: 10) {
                    Text(cur.caption.isEmpty ? L("Açıklama ekle…") : cur.caption)
                        .font(.body).foregroundStyle(cur.caption.isEmpty ? Theme.text3 : Theme.text)
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "pencil").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text2).padding(.top, 2)
                }
                .padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L("Açıklamayı düzenle"))
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Capsule().fill(Theme.text3.opacity(0.5)).frame(width: 36, height: 5).padding(.top, 8)
                if let img = UIImage(contentsOfFile: store.url(for: cur).path) {
                    Image(uiImage: img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                VStack(spacing: 2) {
                    Text(post.title).font(.headline).foregroundStyle(Theme.text)
                    Text(post.date.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(AppLang.locale))).font(.subheadline).foregroundStyle(Theme.text2)
                    if let n = likeCount, !cur.hidden {
                        Label(LF("%d beğeni", n), systemImage: n > 0 ? "heart.fill" : "heart").font(.subheadline.weight(.semibold)).foregroundStyle(n > 0 ? Color.red : Theme.text2).padding(.top, 4)
                    }
                }
                if let r = remote, !cur.hidden { PostStatChips(p: r).frame(maxWidth: .infinity, alignment: .leading) }
                captionBlock
                HStack(spacing: 12) {
                    ShareLink(item: store.url(for: cur)) { Label(L("Paylaş"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                        .buttonStyle(GhostButton(height: 50))
                    Button { if !store.togglePin(cur) { pinFull = true } } label: {
                        Label(cur.pinned ? L("Sabitlemeyi kaldır") : L("Sabitle"), systemImage: cur.pinned ? "pin.slash" : "pin").frame(maxWidth: .infinity)
                    }.buttonStyle(GhostButton(height: 50))
                }
                Button { store.setHidden(cur, !cur.hidden) } label: {
                    Label(cur.hidden ? L("Kilidi aç ve profilimde göster") : L("Kilitle (yalnızca ben)"), systemImage: cur.hidden ? "lock.open" : "lock").frame(maxWidth: .infinity)
                }.buttonStyle(GhostButton(height: 50))
                if let n = visibilityNote { Text(n).font(.footnote).foregroundStyle(Theme.text2).multilineTextAlignment(.center) }
                HStack(spacing: 12) {
                    if canEdit(cur) {
                        Button { dismiss(); onEdit(cur) } label: { Label(L("Editörde aç"), systemImage: "slider.horizontal.3").frame(maxWidth: .infinity) }
                            .buttonStyle(GhostButton(height: 50))
                    }
                    Button(role: .destructive) { confirm = true } label: { Label(L("Sil"), systemImage: "trash").frame(maxWidth: .infinity) }
                        .buttonStyle(GhostButton(height: 50))
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.bg.ignoresSafeArea())
        .task { if QA.has("-qaCaption") { try? await Task.sleep(nanoseconds: 1_500_000_000); draft = cur.caption; editing = true } }
        .task {
            guard let rid = cur.remoteId, let me = account.userIdValue else { return }
            remote = await account.fetchPosts(of: me).first(where: { $0.id == rid })
            likeCount = remote?.likes
        }
        .alert(LF("En fazla %d paylaşım sabitlenebilir", ProfileStore.maxPins), isPresented: $pinFull) { Button(L("Tamam")) {} }
        .confirmationDialog(L("Bu paylaşım profilinden silinsin mi? (Fotoğraflar'a kaydettiysen oradaki kopya silinmez.)"), isPresented: $confirm, titleVisibility: .visible) {
            Button(L("Sil"), role: .destructive) {
                if let rid = cur.remoteId { Task { await account.deletePost(remoteId: rid) } }
                store.delete(post); dismiss()
            }
        }
    }
}

