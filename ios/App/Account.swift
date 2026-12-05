import SwiftUI
import KrovaCore
import AuthenticationServices
import CryptoKit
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
    @Published private(set) var profile: AccountProfile? { didSet { UserDefaults.standard.set(canShare, forKey: "canShare") } }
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
        if let d = Keychain.read(), let s = try? JSONDecoder().decode(AuthSession.self, from: d) {
            session = s; signedIn = true
            Task { await loadProfile() }
        }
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
        guard session != nil, !parents.isEmpty, let tok = await validToken() else { return [] }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/cell_owners"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "select", value: "cell,owner,shield_until,enclosed,profiles(display_name,map_label,color,visibility)"),
                        URLQueryItem(name: "parent", value: "in.(" + parents.map { String(Int64(bitPattern: $0)) }.joined(separator: ",") + ")"),
                        URLQueryItem(name: "limit", value: "6000")]
        var req = URLRequest(url: c.url!); apply(&req, tok)
        guard let (d, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { return [] }
        return (try? JSONDecoder().decode([OtherCell].self, from: d)) ?? []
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
    private func clear() { session = nil; signedIn = false; profile = nil; lastSig = 0; Keychain.delete() }

    // MARK: Profil
    func loadProfile() async {
        guard let s = session, let tok = await validToken() else { return }
        var c = URLComponents(url: Backend.url.appendingPathComponent("rest/v1/profiles"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "id", value: "eq.\(s.userId)"), URLQueryItem(name: "select", value: "*")]
        var req = URLRequest(url: c.url!); apply(&req, tok)
        if let (d, _) = try? await URLSession.shared.data(for: req), let arr = try? JSONDecoder().decode([AccountProfile].self, from: d) { profile = arr.first }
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
        profile = p; return true
    }
    func deleteAccount() async -> Bool {
        guard let tok = await validToken() else { return false }
        busy = true; defer { busy = false }
        // Önce yüklenmiş gönderi dosyaları silinir (hesap silinince dosyalar sahipsiz kalmasın)
        if let me = userIdValue { for p in await fetchPosts(of: me) { await deletePost(remoteId: p.id) }; await deleteAvatar() }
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
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var mapLabel = "anonymous"
    @State private var visibility = "closed"
    @State private var color = "#2DD4BF"
    @State private var bio = ""
    @State private var nick = ""
    @State private var nickState = ""      // "", ok, taken, invalid, same
    @State private var nickError: String?
    @State private var terms = false
    @State private var confirmDelete = false
    private let palette = ["#2DD4BF", "#F97316", "#60A5FA", "#A78BFA", "#F43F5E", "#FACC15"]

    var body: some View {
        NavigationStack {
            List {
                if !account.signedIn {
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(L("Hesap yalnızca takip etmek, ortak haritada görünmek ve ileride alan oyununa katılmak için gerekir. Hesapsız kullanım aynen sürer.")).font(.subheadline).foregroundStyle(Theme.text2)
                            SignInWithAppleButton(.continue, onRequest: account.prepare, onCompletion: account.complete)
                                .signInWithAppleButtonStyle(.white).frame(height: 48).clipShape(RoundedRectangle(cornerRadius: 12))
                            Text(L("Boy, kilo ve sağlık verilerin hiçbir zaman sunucuya gönderilmez.")).font(.caption).foregroundStyle(Theme.text3)
                        }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    }
                } else {
                    Section {
                        TextField(L("Görünen ad"), text: $name).textInputAutocapitalization(.words)
                    } header: { Text(L("Profil")) } footer: { Text(L("2–24 karakter. Gerçek adını yazmak zorunda değilsin.")) }
                    .listRowBackground(Theme.card)

                    Section {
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
                    } header: { Text(L("Kullanıcı adı")) } footer: {
                        Text(nickError ?? (nickState == "taken" ? L("Bu kullanıcı adı alınmış") : nickState == "invalid" ? L("3–20 karakter; harf, rakam, _ ve .") : L("Herkese özeldir; istediğin zaman değiştirebilirsin.")))
                    }
                    .listRowBackground(Theme.card)

                    Section {
                        TextField(L("Kısa biyografi"), text: $bio, axis: .vertical).lineLimit(1...3)
                            .onChange(of: bio) { _, t in if t.count > 150 { bio = String(t.prefix(150)) } }
                    } header: { Text(L("Hakkında")) } footer: { Text("\(bio.count)/150") }
                    .listRowBackground(Theme.card)

                    Section {
                        OptionTiles(selection: $mapLabel, tint: .blue, options: [
                            TileOption(value: "anonymous", title: L("Anonim"), icon: "eye.slash.fill"),
                            TileOption(value: "name", title: L("Adım"), icon: "person.fill")])
                            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    } header: { Text(L("Haritada görünüş")) } footer: { Text(L("Ortak haritada alanın anonim ya da adınla görünür.")) }

                    Section {
                        OptionTiles(selection: $visibility, tint: .green, options: [
                            TileOption(value: "closed", title: L("Kapalı"), icon: "lock.fill"),
                            TileOption(value: "open", title: L("Açık"), icon: "globe")])
                            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    } header: { Text(L("Profil")) } footer: { Text(L("Açık: herkes takip edebilir. Kapalı: takip isteğini sen onaylarsın.")) }

                    Section {
                        HStack(spacing: 14) {
                            ForEach(palette, id: \.self) { c in
                                Circle().fill(Color(hex: c)).frame(width: 34, height: 34)
                                    .overlay(Circle().stroke(Theme.text, lineWidth: color == c ? 3 : 0).padding(-4))
                                    .onTapGesture { color = c }
                            }
                        }.padding(.vertical, 4)
                    } header: { Text(L("Harita rengi")) }
                    .listRowBackground(Theme.card)

                    if account.profile?.accepted_terms_at == nil {
                        Section {
                            Toggle(isOn: $terms) { Text(L("Kullanım koşullarını ve gizlilik politikasını kabul ediyorum")).font(.subheadline) }
                            Link(L("Gizlilik politikasını oku"), destination: Backend.termsURL)
                        }.listRowBackground(Theme.card)
                    }

                    Section {
                        Button {
                            Task {
                                if await account.save(name: name, mapLabel: mapLabel, visibility: visibility, color: color, acceptTerms: terms) {
                                    if bio != (account.profile?.bio ?? "") { await account.saveBio(bio) }
                                    if !nick.isEmpty && nick != (account.profile?.username ?? "") {
                                        if let err = await account.saveUsername(nick) { nickError = err; return }
                                    }
                                    dismiss()
                                }
                            }
                        } label: { Text(L("Kaydet")).frame(maxWidth: .infinity).font(.headline) }
                        .disabled(name.trimmingCharacters(in: .whitespaces).count < 2 || (account.profile?.accepted_terms_at == nil && !terms) || account.busy)
                    }.listRowBackground(Theme.card)

                    Section {
                        Button(L("Çıkış yap")) { account.signOut(); dismiss() }
                        Button(L("Hesabı sil"), role: .destructive) { confirmDelete = true }
                    } footer: { Text(L("Hesabı silmek profilini, takiplerini ve sunucudaki tüm paylaşımlarını kalıcı olarak siler. Cihazındaki aktiviteler silinmez.")) }
                    .listRowBackground(Theme.card)
                }
                if let e = account.error { Section { Text(e).font(.footnote).foregroundStyle(Theme.err) }.listRowBackground(Theme.card) }
            }
            .scrollContentBackground(.hidden).background(Theme.bg.ignoresSafeArea())
            .navigationTitle(L("Hesap")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(L("Bitti")) { dismiss() } } }
            .overlay { if account.busy { ProgressView().controlSize(.large) } }
            .alert(L("Hesap silinsin mi?"), isPresented: $confirmDelete) {
                Button(L("Sil"), role: .destructive) { Task { if await account.deleteAccount() { dismiss() } } }
                Button(L("Vazgeç"), role: .cancel) {}
            } message: { Text(L("Bu işlem geri alınamaz.")) }
        }
        .onAppear { fill() }
        .onChange(of: account.profile) { _, _ in fill() }
    }
    private func fill() {
        guard let p = account.profile else { return }
        name = p.display_name; mapLabel = p.map_label; visibility = p.visibility; color = p.color; bio = p.bio ?? ""
        if nick.isEmpty { nick = p.username ?? "" }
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
    let bio: String?; let total_km: Double; let longest_km: Double; let total_s: Int; let best_pace: Int?; let username: String?
}
/// Bir gönderi: küçük kopya (ızgara) ve tam boy (görüntüleyici) adresleriyle
struct PostItem: Identifiable { let post: RemotePost; let thumb: URL; let full: URL; var id: String { post.id } }
struct FollowEntry: Decodable, Identifiable, Hashable { let id: String; let display_name: String; let color: String; let map_label: String; let status: String }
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
    func summary(_ uid: String) async -> PlayerSummary? { await call("rest/v1/rpc/profile_summary", ["uid": uid], as: [PlayerSummary].self)?.first }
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
    func signedURLs(_ paths: [String]) async -> [String: URL] {
        struct Item: Decodable { let path: String?; let signedURL: String? }
        guard !paths.isEmpty, let r = await call("storage/v1/object/sign/posts", ["expiresIn": 3600, "paths": paths], as: [Item].self) else { return [:] }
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
    var canPost: Bool { profile?.map_label == "name" }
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
    static func avatarURL(_ uid: String) -> URL { URL(string: Backend.url.absoluteString + "/storage/v1/object/public/avatars/\(uid.lowercased())/a.jpg")! }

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
