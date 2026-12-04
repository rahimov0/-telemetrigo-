import Foundation

/// Profildeki gönderileri sunucuyla eşler: kilitsiz (ızgara sekmesi) olanlar yüklenir, kilitlenenler sunucudan kaldırılır.
/// Yükleme yalnızca giriş yapmış ve adını gösteren hesapta çalışır; başarısız olursa bir sonraki değişiklikte yeniden denenir.
final class PostSyncer {
    private var busy = false
    private var again = false

    @MainActor func run(store: ProfileStore, account: AccountStore) async {
        if busy { again = true; return }
        busy = true
        defer { busy = false }
        repeat {
            again = false
            guard account.signedIn, account.canPost else { return }
            for p in store.posts {
                if !p.hidden && p.remoteId == nil {
                    let f = store.url(for: p)
                    if let id = await account.uploadPost(file: f, mime: f.pathExtension.lowercased() == "png" ? "image/png" : "image/jpeg", caption: p.caption, activityKind: p.type) {
                        store.setRemote(p, id)
                    }
                } else if p.hidden, let rid = p.remoteId {
                    await account.deletePost(remoteId: rid)
                    store.setRemote(p, nil)
                }
            }
        } while again
    }
}
