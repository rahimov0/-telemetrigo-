import Foundation
import CryptoKit
import UIKit

/// Profildeki gönderileri ve profil resmini sunucuyla eşler: kilitsiz (ızgara sekmesi) olanlar yüklenir, kilitlenenler sunucudan kaldırılır.
/// Yükleme yalnızca giriş yapmış ve adını gösteren hesapta çalışır; başarısız olursa bir sonraki değişiklikte yeniden denenir.
final class PostSyncer {
    private var busy = false
    private var again = false

    /// Aktivite kimliğinden (km, saniye) bulan yardımcı
    @MainActor func run(store: ProfileStore, account: AccountStore, stats: (String) -> (km: Double, sec: Int)?) async {
        if busy { again = true; return }
        busy = true
        defer { busy = false }
        repeat {
            again = false
            guard account.signedIn else { return }
            await syncMedia(store: store, account: account)
            guard account.canPost else { return }
            for p in store.posts {
                guard let cur = store.posts.first(where: { $0.id == p.id }) else { continue }
                // Kilitlenen ya da düzenlenen yayın sunucudan kalkar (düzenleneni aşağıda yeniden yüklenir)
                if let rid = cur.remoteId, cur.hidden || cur.stale {
                    await account.deletePost(remoteId: rid)
                    store.setRemote(cur, nil)
                }
                guard let now = store.posts.first(where: { $0.id == p.id }) else { continue }
                if !now.hidden && now.remoteId == nil {
                    let f = store.url(for: now)
                    let st = now.activityId.flatMap { stats($0) }
                    if let id = await account.uploadPost(file: f, mime: f.pathExtension.lowercased() == "png" ? "image/png" : "image/jpeg",
                                                         caption: now.caption, activityKind: now.type, distanceKm: st?.km, durationS: st?.sec, createdAt: now.date) {
                        store.setRemote(now, id, caption: now.caption)
                        if let n1 = store.posts.first(where: { $0.id == p.id }) { store.markDateSynced(n1) }
                        if st != nil, let n2 = store.posts.first(where: { $0.id == p.id }) { store.markStatsSynced(n2) }
                    }
                } else if !now.hidden, let rid = now.remoteId {
                    if now.capSynced != now.caption, await account.setCaption(remoteId: rid, now.caption) { store.markCaptionSynced(now, now.caption) }
                    if now.dateSynced != true, await account.setPostDate(remoteId: rid, now.date),
                       let n3 = store.posts.first(where: { $0.id == p.id }) { store.markDateSynced(n3) }
                    if now.statsSynced != true, let st = now.activityId.flatMap({ stats($0) }),
                       await account.setStats(remoteId: rid, activityKind: now.type, km: st.km, sec: st.sec) { store.markStatsSynced(now) }
                }
            }
        } while again
    }

    /// Profil fotoğrafı ve kapak: hesap açıksa özel kovaya yüklenir (görünürlüğü sunucu kuralları belirler); silinince kaldırılır
    @MainActor private func syncMedia(store: ProfileStore, account: AccountStore) async {
        guard let uid = account.userIdValue, account.profile != nil else { return }
        // Eski herkese açık kovadaki kopya bir kez temizlenir
        let lk = "legacyAvatarDel_" + uid
        if !UserDefaults.standard.bool(forKey: lk) { await account.deleteAvatar(); UserDefaults.standard.set(true, forKey: lk) }
        await syncOne("a", store.avatar, 0.85, uid, account)
        await syncOne("c", store.cover, 0.8, uid, account)
    }
    @MainActor private func syncOne(_ kind: String, _ img: UIImage?, _ q: CGFloat, _ uid: String, _ account: AccountStore) async {
        let key = "pm_\(kind)_" + uid
        let done = UserDefaults.standard.string(forKey: key)
        guard let img, let data = img.jpegData(compressionQuality: q) else {
            if done != nil { await account.deleteMedia(kind); UserDefaults.standard.removeObject(forKey: key) }
            return
        }
        let sig = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        guard sig != done else { return }
        if await account.uploadMedia(kind, jpeg: data) { UserDefaults.standard.set(sig, forKey: key) }
    }
}
