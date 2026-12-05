import SwiftUI
import KrovaCore
import AuthenticationServices
import CryptoKit
import PhotosUI
import Security

/// Sunucu (Supabase). Yayın anahtarı istemcide durması için tasarlanmış; asıl koruma satır düzeyinde yetkidedir.
enum Backend {
    static let url = URL(string: "https://fekpijcowutfvqlgrdpg.supabase.co")!
    static let key = "sb_publishable_v7prKukTOlfIncs8GWEDHQ_hoZ6cBNa"
    static let termsURL = URL(string: "https://telemetrigo.rahimov.tr/gizlilik.html")!
}

/// Sunucudaki profil: yalnızca paylaşılabilen beyaz liste alanları. Boy, kilo, sağlık verisi buraya hiç girmez.
struct AccountProfile: Codable, Equatable {
    var id: String
    var display_name: String
    var map_label: String        // anonymous | name
    var visibility: String       // open | closed
    var color: String            // #RRGGBB
    var accepted_terms_at: String?
    var bio: String?
    var username: String?
}

private struct AuthSession: Codable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userId: String
}

private enum Keychain {
    static let service = "tr.rahimov.telemetrigo.account"
    static func read() -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    static func write(_ d: Data) {
        delete()
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecValueData as String: d,
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(q as CFDictionary, nil)
    }
    static func delete() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }
}

@MainActor final class AccountStore: ObservableObject {
    @Published private(set) var profile: AccountProfile? {
        didSet {
            UserDefaults.standard.set(canShare, forKey: "canShare")
            // Son bilinen profil cihazda saklanır: açılışta ağ gecikse de profil boş/"tamamla" görünmez
            if let p = profile, let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: "profileCache") }
            else if profile == nil && session == nil { UserDefaults.standard.removeObject(forKey: "profileCache") }
        }
    }
    /// Sunucu yanıt verdi ve gerçekten profil yok (yalnızca o zaman "Profilini tamamla" gösterilir)
    @Published private(set) var profileMissing = false
    private var refreshTask: Task<String?, Never>?
    @Published private(set) var signedIn = false
    @Published var syncNote: String?
    @Published var busy = false
    @Published var error: String?
    private var session: AuthSession?
    var userIdValue: String? { session?.userId }
    private var lastSig = 0
    /// Herkese açık paylaşım için hesap açık ve koşullar kabul edilmiş olmalı
    var canShare: Bool { signedIn && profile?.accepted_terms_at != nil }
    private var nonce = ""

    init() {
        MediaSigner.shared.account = self
        if QA.has("-qaLogin") {   // QA (yalnızca simülatör denetimi): test hesabına giriş
            Keychain.delete(); UserDefaults.standard.removeObject(forKey: "profileCache")
            Task { await qaLogin() }
            return
        }
        if let d = Keychain.read(), let s = try? JSONDecoder().decode(AuthSession.self, from: d) {
            session = s; signedIn = true
            if let d = UserDefaults.standard.data(forKey: "profileCache"), let p = try? JSONDecoder().decode(AccountProfile.self, from: d), p.id.lowercased() == s.userId.lowercased() { profile = p }
            Task { await loadProfile() }
        }
    }

    private func qaLogin() async {
        var req = URLRequest(url: Backend.url.appendingPathComponent("functions/v1/qa-login")); req.httpMethod = "POST"
        req.setValue(Backend.key, forHTTPHeaderField: "apikey")
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { return }
        try? store(d); await loadProfile()
    }

    // MARK: Apple ile giriş
    func prepare(_ req: ASAuthorizationAppleIDRequest) {
        nonce = Self.randomNonce()
        req.requestedScopes = [.email]
        req.nonce = Self.sha256(nonce)
    }
    func complete(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let e):
            if (e as? ASAuthorizationError)?.code != .canceled { error = L("Apple ile giriş yapılamadı. Tekrar dene.") }
        case .success(let auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential, let tok = cred.identityToken, let jwt = String(data: tok, encoding: .utf8) else {
                error = L("Apple ile giriş yapılamadı. Tekrar dene."); return
            }
            Task { await exchange(jwt) }
        }
    }
    private func exchange(_ idToken: String) async {
        busy = true; defer { busy = false }
        do {
            let r = try await authRequest("token?grant_type=id_token", ["provider": "apple", "id_token": idToken, "nonce": nonce])
            try store(r)
            await loadProfile()
        } catch { self.error = L("Giriş sunucuya ulaşamadı. Bağlantını kontrol et.") }
    }

    // MARK: Oturum
    private struct TokenResponse: Decodable {
        struct U: Decodable { let id: String }
        let access_token: String, refresh_token: String, expires_in: Double, user: U
    }
    private func store(_ data: Data) throws {
        let r = try JSONDecoder().decode(TokenResponse.self, from: data)
        let s = AuthSession(accessToken: r.access_token, refreshToken: r.refresh_token, expiresAt: Date().addingTimeInterval(r.expires_in - 30), userId: r.user.id)
        session = s; signedIn = true
        if let d = try? JSONEncoder().encode(s) { Keychain.write(d) }
    }
    private func validToken() async -> String? {
        guard let s = session else { return nil }
        if s.expiresAt > Date() { return s.accessToken }
        // Aynı anda birden çok istek süresi dolmuş anahtarı yenilemeye kalkmasın: tek yenileme, herkes onu bekler
        if let t = refreshTask { return await t.value }
        let t = Task { @MainActor () -> String? in
            defer { refreshTask = nil }
            do {
                let r = try await authRequest("token?grant_type=refresh_token", ["refresh_token": s.refreshToken])
                try store(r)
                return session?.accessToken
            } catch {
                // Yenileme reddedildiyse oturum geçersiz: çıkış yap. Ağ hatasında oturum korunur.
                if (error as? URLError) == nil { clear() }
                return nil
            }
        }
        refreshTask = t
        return await t.value
    }
    /// Herkese açık aktivitelerin hücre kümesini sunucuyla eşitler (sunucu fazlalıkları siler). Boş küme tüm paylaşımı geri alır.
    func syncShared(_ acts: [(id: String, cells: [[Any]])], force: Bool = false) async {
        guard canShare, let s = session else { return }
        var h = Hasher(); h.combine(s.userId)
        for a in acts { h.combine(a.id); h.combine(a.cells.count); h.combine(Int((a.cells.compactMap { $0[2] as? Double }.max() ?? 0) / 60)) }
        let sig = h.finalize()
        if !force && sig == lastSig { return }
        guard let tok = await validToken() else { return }
        // Sunucu işlevi doğrular (hız, süre, geçerli hücre), kuşatmayı hesaplar ve sahipliği günceller
        var req = URLRequest(url: Backend.url.appendingPathComponent("functions/v1/sync-cells")); req.httpMethod = "POST"; apply(&req, tok)
        req.timeoutInterval = 60
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["activities": acts.map { ["id": $0.id, "cells": $0.cells] as [String: Any] }])
        guard let (d, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { return }
        lastSig = sig
        if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            let rej = (o["rejected"] as? [[String: Any]])?.count ?? 0
            let dropped = o["dropped"] as? Int ?? 0
            syncNote = rej > 0 ? L("Bazı aktiviteler hız/süre kontrolünden geçemedi ve haritaya işlenmedi.")
                     : dropped > 0 ? L("Günlük yeni alan sınırına ulaşıldı; kalanlar yarın işlenir.") : nil
        }
    }
    // MARK: Ortak harita, takip, engel, şikâyet
    struct OwnerInfo: Decodable, Equatable { let display_name: String; let map_label: String; let color: String; let visibility: String }
    struct OtherCell: Decodable, Equatable {
        let cell: Int64; let user_id: String; let shield_until: Date?; let enclosed: Bool; let profiles: OwnerInfo?
        enum CodingKeys: String, CodingKey { case cell, shield_until, profiles, enclosed; case user_id = "owner" }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            cell = try c.decode(Int64.self, forKey: .cell); user_id = try c.decode(String.self, forKey: .user_id)
            profiles = try? c.decode(OwnerInfo.self, forKey: .profiles)
            enclosed = (try? c.decode(Bool.self, forKey: .enclosed)) ?? false
            if let s = try? c.decode(String.self, forKey: .shield_until) {
                let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                shield_until = f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
            } else { shield_until = nil }
        }
        var shielded: Bool { (shield_until ?? .distantPast) > Date() }
    }

    /// Verilen çözünürlük-7 üst hücrelerindeki başkalarının hücreleri (engelliler sunucuda zaten görünmez)
    func fetchOthers(parents: [UInt64]) async -> [OtherCell] {
        guard session != nil, !parents.isEmpty else { return [] }
        return await call("rest/v1/rpc/map_cells", ["parents": parents.map { Int64(bitPattern: $0) }], as: [OtherCell].self) ?? []
    }
    /// nil: takip etmiyorsun, "pending": onay bekliyor, "accepted": takip ediyorsun
    func followStatus(_ uid: String) async -> String? {
        guard let s = session, let tok = await validToken() else { return nil }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/follows"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "follower", value: "eq.\(s.userId)"), URLQueryItem(name: "followee", value: "eq.\(uid)"), URLQueryItem(name: "select", value: "status")]
        var req = URLRequest(url: c.url!); apply(&req, tok)
        guard let (d, _) = try? await URLSession.shared.data(for: req), let a = try? JSONDecoder().decode([[String: String]].self, from: d) else { return nil }
        return a.first?["status"]
    }
    @discardableResult func follow(_ uid: String) async -> Bool {
        await mutate("rest/v1/follows", ["follower": session?.userId ?? "", "followee": uid])
    }
    @discardableResult func unfollow(_ uid: String) async -> Bool {
        guard let s = session, let tok = await validToken() else { return false }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/follows"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "follower", value: "eq.\(s.userId)"), URLQueryItem(name: "followee", value: "eq.\(uid)")]
        var req = URLRequest(url: c.url!); req.httpMethod = "DELETE"; apply(&req, tok)
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300
    }
    @discardableResult func block(_ uid: String) async -> Bool {
        await mutate("rest/v1/blocks", ["blocker": session?.userId ?? "", "blocked": uid])
    }
    @discardableResult func report(_ uid: String, reason: String) async -> Bool {
        await mutate("rest/v1/reports", ["reporter": session?.userId ?? "", "target": uid, "reason": String(reason.prefix(500))])
    }
    private func mutate(_ path: String, _ body: [String: String]) async -> Bool {
        guard let tok = await validToken() else { return false }
        var req = URLRequest(url: Backend.url.appendingPathComponent(path)); req.httpMethod = "POST"; apply(&req, tok)
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300
    }

    func signOut() { clear() }
    private func clear() { session = nil; signedIn = false; profile = nil; profileMissing = false; UserDefaults.standard.removeObject(forKey: "profileCache"); UserDefaults.standard.removeObject(forKey: "personalSig"); lastSig = 0; Keychain.delete() }

    // MARK: Profil
    func loadProfile() async {
        for attempt in 0..<4 {
            guard let s = session else { return }
            if let tok = await validToken() {
                var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/profiles"), resolvingAgainstBaseURL: false)!
                c.queryItems = [URLQueryItem(name: "id", value: "eq.\(s.userId)"), URLQueryItem(name: "select", value: "*")]
                var req = URLRequest(url: c.url!); apply(&req, tok)
                if let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode ?? 0 < 300,
                   let arr = try? JSONDecoder().decode([AccountProfile].self, from: d) {
                    profile = arr.first; profileMissing = arr.isEmpty; return
                }
            }
            if session == nil { return }
            try? await Task.sleep(nanoseconds: UInt64(1 + attempt * 2) * 1_000_000_000)   // ağ hazır değilse kısa aralıklarla yeniden dene
        }
    }
    func save(name: String, mapLabel: String, visibility: String, color: String, acceptTerms: Bool) async -> Bool {
        guard let s = session, let tok = await validToken() else { return false }
        busy = true; defer { busy = false }
        var body: [String: Any] = ["id": s.userId, "display_name": name.trimmingCharacters(in: .whitespaces), "map_label": mapLabel, "visibility": visibility, "color": color]
        if acceptTerms && profile?.accepted_terms_at == nil { body["accepted_terms_at"] = ISO8601DateFormatter().string(from: Date()) }
        var req = URLRequest(url: Backend.url.appendingPathComponent("rest/v1/profiles")); req.httpMethod = "POST"; apply(&req, tok)
        req.setValue("resolution=merge-duplicates,return=representation", forHTTPHeaderField: "Prefer")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (d, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300,
              let arr = try? JSONDecoder().decode([AccountProfile].self, from: d), let p = arr.first else {
            error = L("Profil kaydedilemedi. Ad 2–24 karakter olmalı."); return false
        }
        profile = p; profileMissing = false; return true
    }
    func deleteAccount() async -> Bool {
        guard let tok = await validToken() else { return false }
        busy = true; defer { busy = false }
        // Önce yüklenmiş gönderi dosyaları silinir (hesap silinince dosyalar sahipsiz kalmasın)
        if let me = userIdValue { for p in await fetchPosts(of: me) { await deletePost(remoteId: p.id) }; await deleteAvatar(); await deleteMedia("a"); await deleteMedia("c") }
        var req = URLRequest(url: Backend.url.appendingPathComponent("rest/v1/rpc/delete_account")); req.httpMethod = "POST"; apply(&req, tok)
        req.httpBody = Data("{}".utf8)
        guard let (_, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300 else {
            error = L("Hesap silinemedi. Bağlantını kontrol edip tekrar dene."); return false
        }
        clear(); return true
    }

    // MARK: Yardımcılar
    private func apply(_ req: inout URLRequest, _ token: String) {
        req.setValue(Backend.key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    private func authRequest(_ path: String, _ body: [String: Any]) async throws -> Data {
        let parts = path.split(separator: "?", maxSplits: 1).map(String.init)
        var c = URLComponents(url: Backend.url.appendingPathComponent("auth/v1/" + parts[0]), resolvingAgainstBaseURL: false)!
        if parts.count > 1 { c.query = parts[1] }
        var req = URLRequest(url: c.url!); req.httpMethod = "POST"
        req.setValue(Backend.key, forHTTPHeaderField: "apikey"); req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { throw NSError(domain: "auth", code: (resp as? HTTPURLResponse)?.statusCode ?? 0) }
        return d
    }
    private static func randomNonce() -> String {
        var b = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
        return b.map { String(format: "%02x", $0) }.joined()
    }
    private static func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: Arayüz

struct AccountCard: View {
    @ObservedObject var account: AccountStore
    @State private var show = false
    var body: some View {
        Button { show = true } label: {
            HStack(spacing: 12) {
                Image(systemName: account.signedIn ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.plus").font(.title3).foregroundStyle(Theme.acc).frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.profile?.display_name ?? L("Hesap")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    Text(account.signedIn ? (account.profile == nil ? L("Profilini tamamla") : L("Hesabın açık")) : L("Takip ve ortak harita için Apple ile giriş yap"))
                        .font(.caption).foregroundStyle(Theme.text2).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.text3)
            }
            .padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.buttonStyle(.plain)
        .sheet(isPresented: $show) { AccountSheet(account: account).modifier(AppearanceScheme()) }
    }
}

struct AccountSheet: View {
    @ObservedObject var account: AccountStore
    var store: ProfileStore? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var visibility = "closed"
    @State private var bio = ""
    @State private var nick = ""
    @State private var nickState = ""      // "", ok, taken, invalid
    @State private var nickError: String?
    @State private var terms = false
    @State private var confirmDelete = false
    @State private var pick: PhotosPickerItem?
    @State private var avatar: UIImage?
    @State private var askDiscard = false
    @State private var filled = false

    private var dirty: Bool {
        guard let p = account.profile else { return false }
        return name != p.display_name || visibility != p.visibility || bio != (p.bio ?? "") || (!nick.isEmpty && nick != (p.username ?? ""))
    }
    private var canSave: Bool {
        account.signedIn && name.trimmingCharacters(in: .whitespaces).count >= 2 && (account.profile?.accepted_terms_at != nil || terms)
            && !account.busy && nickState != "taken" && nickState != "invalid"
    }
    /// true: kaydedildi (ya da değişiklik yoktu)
    private func performSave() async -> Bool {
        nickError = nil
        guard await account.save(name: name, mapLabel: account.profile?.map_label ?? "anonymous", visibility: visibility, color: account.profile?.color ?? "#2DD4BF", acceptTerms: terms) else { return false }
        if bio != (account.profile?.bio ?? "") { await account.saveBio(bio) }
        if !nick.isEmpty && nick != (account.profile?.username ?? "") {
            if let err = await account.saveUsername(nick) { nickError = err; return false }
        }
        return true
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            SheetHeader(title: L("Profili düzenle"), close: { if dirty { askDiscard = true } else { dismiss() } }) {
                if account.signedIn { SheetSaveButton(enabled: dirty && canSave) { Task { if await performSave() { dismiss() } } } }
                else { Color.clear.frame(width: 36, height: 36) }
            }
            ScrollView {
                VStack(spacing: 20) {
                    if !account.signedIn { signInCard } else { form }
                    if let e = account.error { Text(e).font(.footnote).foregroundStyle(Theme.err).frame(maxWidth: .infinity, alignment: .leading) }
                }
                .padding(16).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .overlay { if account.busy { ProgressView().controlSize(.large) } }
            .confirmationDialog(L("Değişiklikler kaydedilsin mi?"), isPresented: $askDiscard, titleVisibility: .visible) {
                if canSave { Button(L("Kaydet")) { Task { if await performSave() { dismiss() } } } }
                Button(L("Kaydetme"), role: .destructive) { dismiss() }
                Button(L("Vazgeç"), role: .cancel) {}
            }
            .alert(L("Hesap silinsin mi?"), isPresented: $confirmDelete) {
                Button(L("Sil"), role: .destructive) { Task { if await account.deleteAccount() { dismiss() } } }
                Button(L("Vazgeç"), role: .cancel) {}
            } message: { Text(L("Bu işlem geri alınamaz.")) }
        }
        .interactiveDismissDisabled(dirty)
        .onAppear { fill() }
        .onChange(of: account.profile) { _, _ in fill() }
        .onChange(of: pick) { _, item in
            guard let item, let store else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                    await MainActor.run { store.setAvatar(img); avatar = store.avatar }
                }
            }
        }
    }

    private var signInCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Hesap yalnızca takip etmek, ortak haritada görünmek ve ileride alan oyununa katılmak için gerekir. Hesapsız kullanım aynen sürer.")).font(.subheadline).foregroundStyle(Theme.text2)
            SignInWithAppleButton(.continue, onRequest: account.prepare, onCompletion: account.complete)
                .signInWithAppleButtonStyle(.white).frame(height: 48).clipShape(RoundedRectangle(cornerRadius: 12))
            Text(L("Boy, kilo ve sağlık verilerin hiçbir zaman sunucuya gönderilmez.")).font(.caption).foregroundStyle(Theme.text3)
        }
    }

    @ViewBuilder private var form: some View {
        // Profil resmi
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(Color(hex: account.profile?.color ?? "#3A3A3C"))
                Text(String(name.prefix(1)).uppercased()).font(.system(size: 38, weight: .bold)).foregroundStyle(.white)
                if let a = avatar ?? store?.avatar { Image(uiImage: a).resizable().scaledToFill() }
            }
            .frame(width: 96, height: 96).clipShape(Circle())
            if store != nil {
                PhotosPicker(selection: $pick, matching: .images) {
                    Text(L("Fotoğrafı değiştir")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.acc)
                }
            }
        }.frame(maxWidth: .infinity).padding(.top, 4)

        // Bilgiler
        card {
            fieldRow(L("Ad")) {
                TextField(L("Görünen ad"), text: $name).textInputAutocapitalization(.words)
            }
            Divider().overlay(Theme.text3.opacity(0.25)).padding(.leading, 14)
            fieldRow(L("Kullanıcı adı")) {
                HStack(spacing: 4) {
                    Text("@").foregroundStyle(Theme.text3)
                    TextField(L("kullanici_adi"), text: $nick).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: nick) { _, t in
                            let f = String(t.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".") }.prefix(20))
                            if f != t { nick = f }
                        }
                    if nickState == "ok" { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok) }
                    else if nickState == "taken" || nickState == "invalid" { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.err) }
                }
                .task(id: nick) { await checkNick() }
            }
            Divider().overlay(Theme.text3.opacity(0.25)).padding(.leading, 14)
            fieldRow(L("Hakkında"), top: true) {
                VStack(alignment: .trailing, spacing: 2) {
                    TextField(L("Kısa biyografi"), text: $bio, axis: .vertical).lineLimit(1...4)
                        .onChange(of: bio) { _, t in if t.count > 150 { bio = String(t.prefix(150)) } }
                    Text("\(bio.count)/150").font(.caption2).foregroundStyle(Theme.text3)
                }
            }
        }
        Text(nickError ?? (nickState == "taken" ? L("Bu kullanıcı adı alınmış") : nickState == "invalid" ? L("3–20 karakter; harf, rakam, _ ve .") : L("Kullanıcı adın herkese özeldir; istediğin zaman değiştirebilirsin. Ad 2–24 karakter olur, gerçek adını yazmak zorunda değilsin.")))
            .font(.footnote).foregroundStyle(nickError != nil || nickState == "taken" || nickState == "invalid" ? Theme.err : Theme.text3)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.top, -10)

        // Hesap türü
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Hesap türü")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text2).padding(.horizontal, 4)
            OptionTiles(selection: $visibility, tint: .green, options: [
                TileOption(value: "closed", title: L("Kapalı"), icon: "lock.fill"),
                TileOption(value: "open", title: L("Açık"), icon: "globe")])
            Text(visibility == "open" ? L("Açık: herkes seni takip edebilir ve gönderilerini görür.") : L("Kapalı: takip isteğini sen onaylarsın; gönderilerini yalnızca onayladıkların görür."))
                .font(.footnote).foregroundStyle(Theme.text3).padding(.horizontal, 4)
        }

        // Engellenenler
        card {
            NavigationLink { BlockedListView(account: account) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "nosign").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text2).frame(width: 28)
                    Text(L("Engellenenler")).foregroundStyle(Theme.text)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.text3)
                }.padding(14).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }

        if account.profile?.accepted_terms_at == nil {
            card {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $terms) { Text(L("Kullanım koşullarını ve gizlilik politikasını kabul ediyorum")).font(.subheadline) }
                    Link(L("Gizlilik politikasını oku"), destination: Backend.termsURL).font(.subheadline)
                }.padding(14)
            }
        }

        // İlk kurulumda (henüz profil yok) büyük düğme; sonraki düzenlemelerde yalnızca üstteki "Kaydet"
        if account.profile == nil {
            Button { Task { if await performSave() { dismiss() } } } label: { Text(L("Kaydet")).frame(maxWidth: .infinity) }
            .buttonStyle(AccButton(height: 50)).disabled(!canSave)
        }

        card {
            Button { account.signOut(); dismiss() } label: {
                HStack { Text(L("Çıkış yap")).foregroundStyle(Theme.text); Spacer() }.padding(14).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Divider().overlay(Theme.text3.opacity(0.25)).padding(.leading, 14)
            Button { confirmDelete = true } label: {
                HStack { Text(L("Hesabı sil")).foregroundStyle(Theme.err); Spacer() }.padding(14).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        Text(L("Hesabı silmek profilini, takiplerini ve sunucudaki tüm paylaşımlarını kalıcı olarak siler. Cihazındaki aktiviteler silinmez.")).font(.footnote).foregroundStyle(Theme.text3)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.top, -10)
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) { c() }.background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    private func fieldRow<C: View>(_ label: String, top: Bool = false, @ViewBuilder _ c: () -> C) -> some View {
        HStack(alignment: top ? .top : .center, spacing: 12) {
            Text(label).font(.subheadline).foregroundStyle(Theme.text2).frame(width: 92, alignment: .leading).padding(.top, top ? 2 : 0)
            c().foregroundStyle(Theme.text)
        }.padding(14)
    }

    private func fill() {
        // Yalnızca ilk kez (ya da profil sonradan geldiğinde) doldur; kullanıcı yazmaya başladıysa üzerine yazma
        guard let p = account.profile, !filled else { return }
        name = p.display_name; visibility = p.visibility; bio = p.bio ?? ""; nick = p.username ?? ""
        filled = true
    }
    private func checkNick() async {
        nickError = nil
        let t = nick
        if t.isEmpty || t == (account.profile?.username ?? "") { nickState = ""; return }
        if t.count < 3 { nickState = "invalid"; return }
        try? await Task.sleep(nanoseconds: 400_000_000)
        if Task.isCancelled { return }
        let ok = await account.usernameAvailable(t)
        if Task.isCancelled { return }
        nickState = ok == true ? "ok" : (ok == false ? "taken" : "")
    }
}

/// Keşif sekmesindeki harita ayarları: ortak haritada nasıl göründüğün. Profilden bağımsızdır.
struct MapSettingsSheet: View {
    @ObservedObject var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var mapLabel = "anonymous"
    @State private var color = "#2DD4BF"
    @State private var askDiscard = false
    private let palette = ["#2DD4BF", "#F97316", "#60A5FA", "#A78BFA", "#F43F5E", "#FACC15"]
    private var dirty: Bool { guard let p = account.profile else { return false }; return mapLabel != p.map_label || color != p.color }
    private func performSave() async -> Bool {
        guard let p = account.profile else { return false }
        return await account.save(name: p.display_name, mapLabel: mapLabel, visibility: p.visibility, color: color, acceptTerms: false)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            SheetHeader(title: L("Harita ayarları"), close: { if dirty { askDiscard = true } else { dismiss() } }) {
                SheetSaveButton(enabled: dirty && !account.busy) { Task { if await performSave() { dismiss() } } }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Haritada görünüş")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text2).padding(.horizontal, 4)
                        OptionTiles(selection: $mapLabel, tint: .blue, options: [
                            TileOption(value: "anonymous", title: L("Anonim"), icon: "eye.slash.fill"),
                            TileOption(value: "name", title: L("Adım"), icon: "person.fill")])
                        Text(mapLabel == "name" ? L("Alanların ortak haritada adınla ve profil fotoğrafınla görünür; dokunanlar profiline gidebilir.") : L("Alanların ortak haritada isimsiz görünür. Adın ve profil fotoğrafın haritada gösterilmez."))
                            .font(.footnote).foregroundStyle(Theme.text3).padding(.horizontal, 4)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Harita rengi")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text2).padding(.horizontal, 4)
                        HStack(spacing: 14) {
                            ForEach(palette, id: \.self) { c in
                                Circle().fill(Color(hex: c)).frame(width: 34, height: 34)
                                    .overlay(Circle().stroke(Theme.text, lineWidth: color == c ? 3 : 0).padding(-4))
                                    .onTapGesture { UISelectionFeedbackGenerator().selectionChanged(); color = c }
                            }
                        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        Text(L("Bu ayarlar yalnızca haritayı etkiler. Profilin ve gönderilerin Profil sekmesindeki ayarlara göre görünür.")).font(.footnote).foregroundStyle(Theme.text3).padding(.horizontal, 4)
                    }
                }.padding(16)
            }
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .confirmationDialog(L("Değişiklikler kaydedilsin mi?"), isPresented: $askDiscard, titleVisibility: .visible) {
                Button(L("Kaydet")) { Task { if await performSave() { dismiss() } } }
                Button(L("Kaydetme"), role: .destructive) { dismiss() }
                Button(L("Vazgeç"), role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(dirty)
        .onAppear { if let p = account.profile { mapLabel = p.map_label; color = p.color } }
    }
}

/// Engellediklerim: engeli buradan kaldırabilirsin
struct BlockedListView: View {
    @ObservedObject var account: AccountStore
    @State private var items: [BlockedItem] = []
    @State private var loaded = false
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(items) { b in
                    HStack(spacing: 12) {
                        AvatarView(uid: nil, name: b.display_name.replacingOccurrences(of: "@", with: ""), color: b.color, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                            if let u = b.username, !b.display_name.hasPrefix("@") { Text("@" + u).font(.caption).foregroundStyle(Theme.text2) }
                        }
                        Spacer()
                        Button(L("Engeli kaldır")) { Task { if await account.unblock(b.id) { items.removeAll { $0.id == b.id } } } }
                            .buttonStyle(GhostButton(height: 34))
                    }.padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                if items.isEmpty && loaded {
                    VStack(spacing: 8) {
                        Image(systemName: "nosign").font(.system(size: 28)).foregroundStyle(Theme.text3)
                        Text(L("Kimseyi engellemedin")).font(.headline).foregroundStyle(Theme.text)
                        Text(L("Engellediğin kişiler seni ve alanlarını göremez; sen de onları göremezsin. Engeli buradan kaldırabilirsin.")).font(.footnote).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                    }.padding(.top, 40).padding(.horizontal, 20)
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(L("Engellenenler")).navigationBarTitleDisplayMode(.inline)
        .task { items = await account.blockedList(); loaded = true }
    }
}

extension Color {
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var v: UInt64 = 0; Scanner(string: h).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}

// MARK: - Sosyal: arama, profil, gönderiler, takip yönetimi
struct PlayerHit: Decodable, Identifiable, Hashable { let id: String; let display_name: String; let color: String; let visibility: String; let username: String? }
struct PlayerSummary: Decodable {
    let display_name: String; let color: String; let visibility: String; let map_label: String
    let followers: Int; let following: Int; let posts: Int; let cells: Int; let can_see: Bool; let follow_status: String?
    let bio: String?; let total_km: Double; let longest_km: Double; let total_s: Int; let best_pace: Int?; let username: String?; let revealed: Bool?; let stat_posts: Int?
}
struct BlockedItem: Decodable, Identifiable, Hashable { let id: String; let display_name: String; let color: String; let username: String? }
/// Bir gönderi: küçük kopya (ızgara) ve tam boy (görüntüleyici) adresleriyle
struct PostItem: Identifiable { let post: RemotePost; let thumb: URL; let full: URL; var id: String { post.id } }
struct FollowEntry: Decodable, Identifiable, Hashable { let id: String; let display_name: String; let color: String; let map_label: String; let status: String; let username: String?; var mine: String? }
struct RemotePost: Decodable, Identifiable, Hashable {
    let id: String; let media_path: String; let caption: String?; let created_at: String
    let activity_kind: String?; let distance_km: Double?; let duration_s: Int?; let likes: Int; var liked: Bool
    var date: Date? { isoDate(created_at) }
    /// Dakika/km (varsa)
    var paceSec: Int? { guard let d = distance_km, d >= 0.3, let t = duration_s, t > 0 else { return nil }; return Int((Double(t) / d).rounded()) }
}
func isoDate(_ s: String) -> Date? {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
}

extension AccountStore {
    private func call<T: Decodable>(_ path: String, _ body: [String: Any], as: T.Type) async -> T? {
        guard let tok = await validToken() else { return nil }
        var req = URLRequest(url: Backend.url.appendingPathComponent(path)); req.httpMethod = "POST"
        req.setValue(Backend.key, forHTTPHeaderField: "apikey"); req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
    func searchPlayers(_ q: String) async -> [PlayerHit] { await call("rest/v1/rpc/search_players", ["q": q], as: [PlayerHit].self) ?? [] }
    func summary(_ uid: String, username: String? = nil) async -> PlayerSummary? {
        var b: [String: Any] = ["uid": uid]; if let u = username { b["u"] = u }
        return await call("rest/v1/rpc/profile_summary", b, as: [PlayerSummary].self)?.first
    }
    func blockedList() async -> [BlockedItem] { await call("rest/v1/rpc/blocked_list", [:], as: [BlockedItem].self) ?? [] }
    @discardableResult func unblock(_ uid: String) async -> Bool {
        guard let s = session, let tok = await validToken() else { return false }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/blocks"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "blocker", value: "eq.\(s.userId)"), URLQueryItem(name: "blocked", value: "eq.\(uid)")]
        var req = URLRequest(url: c.url!); req.httpMethod = "DELETE"; apply(&req, tok)
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300
    }
    func followList(_ kind: String) async -> [FollowEntry] { await call("rest/v1/rpc/follow_list", ["kind": kind], as: [FollowEntry].self) ?? [] }

    /// Takip isteğini kabul (true) ya da reddet (false)
    @discardableResult func respond(to follower: String, accept: Bool) async -> Bool {
        guard let tok = await validToken(), let me = userIdValue else { return false }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/follows"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "follower", value: "eq.\(follower)"), URLQueryItem(name: "followee", value: "eq.\(me)")]
        var req = URLRequest(url: c.url!); req.httpMethod = accept ? "PATCH" : "DELETE"
        req.setValue(Backend.key, forHTTPHeaderField: "apikey"); req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if accept { req.httpBody = try? JSONSerialization.data(withJSONObject: ["status": "accepted"]) }
        guard let (_, r) = try? await URLSession.shared.data(for: req) else { return false }
        return (r as? HTTPURLResponse)?.statusCode ?? 0 < 300
    }

    func fetchPosts(of uid: String) async -> [RemotePost] {
        await call("rest/v1/rpc/posts_of", ["uid": uid], as: [RemotePost].self) ?? []
    }
    /// Küçük kopyanın yolu: `uid/abc.jpg` → `uid/abc_t.jpg`
    static func thumbPath(_ path: String) -> String { (path as NSString).deletingPathExtension + "_t.jpg" }

    /// Birçok görsel için tek istekle 1 saatlik imzalı adresler
    func signedURLs(_ paths: [String], bucket: String = "posts") async -> [String: URL] {
        struct Item: Decodable { let path: String?; let signedURL: String? }
        guard !paths.isEmpty, let r = await call("storage/v1/object/sign/\(bucket)", ["expiresIn": 3600, "paths": paths], as: [Item].self) else { return [:] }
        var out: [String: URL] = [:]
        for i in r { if let p = i.path, let s = i.signedURL, let u = URL(string: Backend.url.absoluteString + "/storage/v1" + s) { out[p] = u } }
        return out
    }

    /// Özel kovadaki görseller için 1 saatlik imzalı adres
    func signedURL(_ path: String) async -> URL? {
        struct R: Decodable { let signedURL: String }
        guard let r = await call("storage/v1/object/sign/posts/\(path)", ["expiresIn": 3600], as: R.self) else { return nil }
        return URL(string: Backend.url.absoluteString + "/storage/v1" + r.signedURL)
    }

    /// Yerel paylaşımı yükler; dönen sunucu kimliği kaydedilir. Yalnızca adı haritada gösteren hesaplar paylaşabilir.
    func uploadPost(file: URL, mime: String, caption: String, activityKind: String, distanceKm: Double? = nil, durationS: Int? = nil) async -> String? {
        guard let tok = await validToken(), let me = userIdValue?.lowercased(), let data = try? Data(contentsOf: file), data.count < 50_000_000 else { return nil }
        let path = "\(me)/\(UUID().uuidString.lowercased()).\(mime == "image/png" ? "png" : "jpg")"
        var up = URLRequest(url: Backend.url.appendingPathComponent("storage/v1/object/posts/\(path)")); up.httpMethod = "POST"
        up.setValue(Backend.key, forHTTPHeaderField: "apikey"); up.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        up.setValue(mime, forHTTPHeaderField: "Content-Type")
        guard let (_, r) = try? await URLSession.shared.upload(for: up, from: data), (r as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { return nil }
        // Izgara için küçük kopya (≈480 px): profil açılınca tam boy görseller inmesin
        if let th = ProfileStore.thumbnail(file, maxPixel: 480), let td = th.jpegData(compressionQuality: 0.72) {
            var tu = URLRequest(url: Backend.url.appendingPathComponent("storage/v1/object/posts/\(Self.thumbPath(path))")); tu.httpMethod = "POST"
            tu.setValue(Backend.key, forHTTPHeaderField: "apikey"); tu.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
            tu.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
            _ = try? await URLSession.shared.upload(for: tu, from: td)
        }
        struct Row: Decodable { let id: String }
        var ins = URLRequest(url: Backend.url.appendingPathComponent("rest/v1/posts")); ins.httpMethod = "POST"
        ins.setValue(Backend.key, forHTTPHeaderField: "apikey"); ins.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        ins.setValue("application/json", forHTTPHeaderField: "Content-Type"); ins.setValue("return=representation", forHTTPHeaderField: "Prefer")
        var row: [String: Any] = ["user_id": me, "kind": "photo", "media_path": path, "caption": String(caption.prefix(300)), "activity_kind": activityKind]
        if let d = distanceKm, d.isFinite, d >= 0, d < 5000 { row["distance_km"] = (d * 1000).rounded() / 1000 }
        if let t = durationS, t > 0, t < 7 * 86400 { row["duration_s"] = t }
        ins.httpBody = try? JSONSerialization.data(withJSONObject: row)
        guard let (d, r2) = try? await URLSession.shared.data(for: ins), (r2 as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { return nil }
        return (try? JSONDecoder().decode([Row].self, from: d))?.first?.id
    }
    /// Sunucudaki gönderiyi ve dosyasını siler
    func deletePost(remoteId: String) async {
        guard let tok = await validToken() else { return }
        func req(_ url: URL, _ method: String) -> URLRequest {
            var r = URLRequest(url: url); r.httpMethod = method
            r.setValue(Backend.key, forHTTPHeaderField: "apikey"); r.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization"); return r
        }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/posts"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "id", value: "eq.\(remoteId)"), URLQueryItem(name: "select", value: "media_path")]
        var g = req(c.url!, "DELETE"); g.setValue("return=representation", forHTTPHeaderField: "Prefer")
        guard let (d, _) = try? await URLSession.shared.data(for: g), let rows = try? JSONDecoder().decode([[String: String]].self, from: d),
              let path = rows.first?["media_path"] else { return }
        var del = req(Backend.url.appendingPathComponent("storage/v1/object/posts"), "DELETE")
        del.setValue("application/json", forHTTPHeaderField: "Content-Type")
        del.httpBody = try? JSONSerialization.data(withJSONObject: ["prefixes": [path, Self.thumbPath(path)]])
        _ = try? await URLSession.shared.data(for: del)
    }
    var canPost: Bool { profile != nil }
    /// Profil resmi herkese açık kovada durur; yalnızca haritada adını gösterenlerde yüklenir
    var canAvatar: Bool { profile?.map_label == "name" }
}


// MARK: - Alan oyunu: istatistik, sıralama, akış
struct MyStats: Decodable { let owned: Int; let shielded: Int; let enclosed: Int; let next_shield: String?; let rank: Int?; let players: Int }
struct BoardRow: Decodable, Identifiable { let rank: Int; let id: String; let display_name: String; let color: String; let cells: Int; let is_me: Bool }
struct FeedItem: Decodable, Identifiable {
    let id: String; let kind: String; let actor_name: String; let actor_color: String; let n: Int; let cell: Int64?; let created_at: String; let mine: Bool; let about_me: Bool
    var date: Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: created_at) ?? ISO8601DateFormatter().date(from: created_at)
    }
}
extension AccountStore {
    func myStats() async -> MyStats? { await rpc("rest/v1/rpc/my_stats", [:], as: [MyStats].self)?.first }
    func leaderboard(friends: Bool) async -> [BoardRow] { await rpc("rest/v1/rpc/leaderboard", ["scope": friends ? "friends" : "all"], as: [BoardRow].self) ?? [] }
    func feed() async -> [FeedItem] { await rpc("rest/v1/rpc/feed", [:], as: [FeedItem].self) ?? [] }
    private func rpc<T: Decodable>(_ path: String, _ body: [String: Any], as: T.Type) async -> T? {
        guard let tok = await validToken() else { return nil }
        var req = URLRequest(url: Backend.url.appendingPathComponent(path)); req.httpMethod = "POST"
        req.setValue(Backend.key, forHTTPHeaderField: "apikey"); req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
}


// MARK: - Sosyal v2: profil resmi, biyografi, beğeni, bildirimler
struct NotifItem: Decodable, Identifiable, Hashable {
    let id: String; let kind: String; let actor: String; let actor_name: String; let actor_color: String
    let post_id: String?; let n: Int; let created_at: String; let follow_status: String?
    var date: Date? { isoDate(created_at) }
}

extension AccountStore {
    /// Herkese açık profil resmi adresi (kapalı profillerde de görünür, Instagram gibi)
    /// Profil medyası (özel kova): `kind` a = profil fotoğrafı, c = kapak
    static func mediaPath(_ uid: String, _ kind: String) -> String { uid.lowercased() + "/" + kind + ".jpg" }

    @discardableResult func uploadMedia(_ kind: String, jpeg: Data) async -> Bool {
        guard let tok = await validToken(), let me = userIdValue, jpeg.count < 1_400_000 else { return false }
        var up = URLRequest(url: Backend.url.appendingPathComponent("storage/v1/object/profile-media/\(Self.mediaPath(me, kind))")); up.httpMethod = "POST"
        up.setValue(Backend.key, forHTTPHeaderField: "apikey"); up.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        up.setValue("image/jpeg", forHTTPHeaderField: "Content-Type"); up.setValue("true", forHTTPHeaderField: "x-upsert")
        guard let (_, r) = try? await URLSession.shared.upload(for: up, from: jpeg) else { return false }
        let ok = (r as? HTTPURLResponse)?.statusCode ?? 0 < 300
        if ok { MediaSigner.shared.forget(me, kind) }
        return ok
    }
    func deleteMedia(_ kind: String) async {
        guard let tok = await validToken(), let me = userIdValue else { return }
        var del = URLRequest(url: Backend.url.appendingPathComponent("storage/v1/object/profile-media/\(Self.mediaPath(me, kind))")); del.httpMethod = "DELETE"
        del.setValue(Backend.key, forHTTPHeaderField: "apikey"); del.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: del)
        if kind == "a" { await deleteAvatar() }   // eski kovadaki kopya da gitsin, yoksa başkalarına eski fotoğraf görünür
        MediaSigner.shared.forget(me, kind)
    }
    /// Profil haritası: takipçilerin göreceği hücre kümesini sunucuya yazar (değişmediyse istek atılmaz)
    func syncPersonal(_ cells: [(cell: Int64, grp: Int16)]) async {
        guard signedIn, profile != nil, let me = userIdValue else { return }
        // Kalıcı imza (Hasher her açılışta farklı tohum alır; FNV-1a sabittir): değişmediyse tekrar gönderilmez
        var h: UInt64 = 0xcbf29ce484222325
        func mix(_ v: UInt64) { h ^= v; h &*= 0x100000001b3 }
        for b in me.utf8 { mix(UInt64(b)) }
        for c in cells { mix(UInt64(bitPattern: c.cell)); mix(UInt64(c.grp)) }
        let sig = String(h, radix: 16), key = "personalSig"
        if UserDefaults.standard.string(forKey: key) == sig { return }
        let capped = Array(cells.prefix(40000))
        guard let tok = await validToken() else { return }
        var req = URLRequest(url: Backend.url.appendingPathComponent("rest/v1/rpc/set_personal_cells")); req.httpMethod = "POST"; apply(&req, tok)
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["cells": capped.map { $0.cell }, "grps": capped.map { $0.grp }])
        guard let (_, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { return }
        UserDefaults.standard.set(sig, forKey: key)
    }
    /// Başka birinin profil haritası (görme izni yoksa sunucu boş döner)
    func personalCells(of uid: String) async -> [(cell: UInt64, grp: Int)] {
        struct Row: Decodable { let cell: Int64; let grp: Int }
        var out: [(cell: UInt64, grp: Int)] = []
        // Sunucu tek yanıtta en çok 1000 satır verir: sayfa sayfa oku
        for page in 0..<40 {
            guard let tok = await validToken() else { break }
            var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/personal_cells"), resolvingAgainstBaseURL: false)!
            c.queryItems = [URLQueryItem(name: "user_id", value: "eq.\(uid)"), URLQueryItem(name: "select", value: "cell,grp"),
                            URLQueryItem(name: "order", value: "grp,cell"), URLQueryItem(name: "offset", value: "\(page * 1000)"), URLQueryItem(name: "limit", value: "1000")]
            var req = URLRequest(url: c.url!); apply(&req, tok)
            guard let (d, _) = try? await URLSession.shared.data(for: req), let rows = try? JSONDecoder().decode([Row].self, from: d) else { break }
            out += rows.map { (UInt64(bitPattern: $0.cell), $0.grp) }
            if rows.count < 1000 { break }
        }
        return out
    }

    // MARK: Sezon 1 — sikke ve altıgen alma
    struct Wallet: Decodable { let earned: Int; let spent: Int; let balance: Int; let cells: Int; let km: Double }
    struct TCell: Decodable { let cell: String; let owner: String; let name: String; let color: String; let shield_until: String; let mine: Bool
        var id: UInt64 { UInt64(bitPattern: Int64(cell) ?? 0) }
        var shieldUntil: Date? { isoDate(shield_until) }
        var shielded: Bool { (shieldUntil ?? .distantPast) > Date() }
    }
    struct TerrRow: Decodable, Identifiable { let user_id: String; let name: String; let color: String; let cells: Int; let me: Bool; var id: String { user_id } }
    struct ClaimResult: Decodable { let ok: Bool?; let error: String?; let balance: Int?; let cost: Int?; let until: String?; let took: Bool? }

    func wallet() async -> Wallet? { await call("rest/v1/rpc/my_wallet", [:], as: [Wallet].self)?.first }
    func territoryCells(parents: [UInt64]) async -> [TCell]? {
        await call("rest/v1/rpc/territory_cells", ["parents": parents.prefix(120).map { String(Int64(bitPattern: $0)) }], as: [TCell].self)
    }
    func territoryBoard() async -> [TerrRow] { await call("rest/v1/rpc/territory_board", [:], as: [TerrRow].self) ?? [] }
    /// Altıgen al: kurallar (sikke, kalkan, komşuluk) sunucuda denetlenir
    func claim(_ cell: UInt64) async -> ClaimResult? {
        await call("functions/v1/territory", ["action": "claim", "cell": String(cell, radix: 16)], as: ClaimResult.self)
    }
    /// Bir GPS aktivitesinin km'sini sikkeye çevirtir (sunucu rotayı doğrular; aynı aktivite iki kez sayılmaz)
    func award(id: String, kind: String, points: [[Double]]) async -> Bool {
        struct R: Decodable { let ok: Bool? }
        return await call("functions/v1/territory", ["action": "award", "activity_id": id, "kind": kind, "points": points], as: R.self)?.ok == true
    }

    func signMedia(_ paths: [String]) async -> [String: URL] { await signedURLs(paths, bucket: "profile-media") }

    @discardableResult func uploadAvatar(_ jpeg: Data) async -> Bool {
        guard let tok = await validToken(), let me = userIdValue?.lowercased(), jpeg.count < 1_900_000 else { return false }
        var up = URLRequest(url: Backend.url.appendingPathComponent("storage/v1/object/avatars/\(me)/a.jpg")); up.httpMethod = "POST"
        up.setValue(Backend.key, forHTTPHeaderField: "apikey"); up.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        up.setValue("image/jpeg", forHTTPHeaderField: "Content-Type"); up.setValue("true", forHTTPHeaderField: "x-upsert")
        up.setValue("max-age=120", forHTTPHeaderField: "cache-control")
        guard let (_, r) = try? await URLSession.shared.upload(for: up, from: jpeg) else { return false }
        return (r as? HTTPURLResponse)?.statusCode ?? 0 < 300
    }
    func deleteAvatar() async {
        guard let tok = await validToken(), let me = userIdValue?.lowercased() else { return }
        var del = URLRequest(url: Backend.url.appendingPathComponent("storage/v1/object/avatars/\(me)/a.jpg")); del.httpMethod = "DELETE"
        del.setValue(Backend.key, forHTTPHeaderField: "apikey"); del.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: del)
    }

    @discardableResult func saveBio(_ text: String) async -> Bool {
        guard let me = userIdValue, let tok = await validToken() else { return false }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/profiles"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "id", value: "eq.\(me)")]
        var req = URLRequest(url: c.url!); req.httpMethod = "PATCH"; apply(&req, tok)
        let t = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(150))
        var body: [String: Any] = [:]
        if t.isEmpty { body["bio"] = NSNull() } else { body["bio"] = t }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (_, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { return false }
        await loadProfile(); return true
    }

    /// Beğen (true) / beğeniyi geri al (false)
    @discardableResult func setLike(_ postId: String, on: Bool) async -> Bool {
        guard let me = userIdValue, let tok = await validToken() else { return false }
        if on {
            var req = URLRequest(url: Backend.url.appendingPathComponent("rest/v1/post_likes")); req.httpMethod = "POST"; apply(&req, tok)
            req.setValue("resolution=ignore-duplicates", forHTTPHeaderField: "Prefer")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["post_id": postId])
            guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
            return (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300
        }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/post_likes"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "post_id", value: "eq.\(postId)"), URLQueryItem(name: "user_id", value: "eq.\(me)")]
        var req = URLRequest(url: c.url!); req.httpMethod = "DELETE"; apply(&req, tok)
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300
    }

    /// Yayındaki gönderinin açıklamasını günceller
    func setCaption(remoteId: String, _ text: String) async -> Bool {
        guard let tok = await validToken() else { return false }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/posts"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "id", value: "eq.\(remoteId)")]
        var req = URLRequest(url: c.url!); req.httpMethod = "PATCH"; apply(&req, tok)
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["caption": String(text.prefix(300))])
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300
    }

    /// Eski yüklemelerde eksik kalan km/süre bilgisini tamamlar
    func setStats(remoteId: String, activityKind: String, km: Double, sec: Int) async -> Bool {
        guard let tok = await validToken() else { return false }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/posts"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "id", value: "eq.\(remoteId)")]
        var req = URLRequest(url: c.url!); req.httpMethod = "PATCH"; apply(&req, tok)
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["activity_kind": activityKind, "distance_km": km, "duration_s": sec])
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300
    }

    func notifications() async -> [NotifItem] { await call("rest/v1/rpc/notifications", [:], as: [NotifItem].self) ?? [] }
}


// MARK: - Kullanıcı adı (benzersiz, küçük harf)
extension AccountStore {
    func usernameAvailable(_ u: String) async -> Bool? { await call("rest/v1/rpc/username_available", ["u": u], as: Bool.self) }

    /// nil: kaydedildi; aksi halde kullanıcıya gösterilecek hata
    func saveUsername(_ u: String) async -> String? {
        guard let me = userIdValue, let tok = await validToken() else { return L("Bağlantı yok") }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/profiles"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "id", value: "eq.\(me)")]
        var req = URLRequest(url: c.url!); req.httpMethod = "PATCH"; apply(&req, tok)
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["username": u.lowercased()])
        guard let (d, resp) = try? await URLSession.shared.data(for: req) else { return L("Bağlantı yok") }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code < 300 { await loadProfile(); return nil }
        let body = String(data: d, encoding: .utf8) ?? ""
        if code == 409 || body.contains("duplicate") { return L("Bu kullanıcı adı alınmış") }
        if body.contains("reserved") { return L("Bu kullanıcı adı kullanılamaz") }
        return L("Geçersiz kullanıcı adı: 3–20 karakter; harf, rakam, _ ve .")
    }
}
