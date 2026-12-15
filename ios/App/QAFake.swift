import SwiftUI
import UIKit

/// YALNIZCA tanıtım videosu çekimi (promo-social dalı, simülatör): kurgusal kişiler, akış ve profil.
/// -qaFake açıkken akış ve profil sunucuya hiç gitmez; yerel gönderiler sunucuya yüklenmez.
enum QAFake {
    static let on = QA.has("-qaFake")

    struct Person { let id: String; let name: String; let user: String; let color: String; let emoji: String }
    static let people: [Person] = [
        Person(id: "f0000000-0000-4000-8000-000000000001", name: "Elif Yılmaz", user: "elif.kosar", color: "#E4572E", emoji: "🏃‍♀️"),
        Person(id: "f0000000-0000-4000-8000-000000000002", name: "Mert Pedal", user: "mertpedal", color: "#2E86DE", emoji: "🚴"),
        Person(id: "f0000000-0000-4000-8000-000000000003", name: "Zeynep Zirve", user: "zeynepzirvede", color: "#8E44AD", emoji: "🏔️"),
        Person(id: "f0000000-0000-4000-8000-000000000004", name: "Burak İki Teker", user: "burak2teker", color: "#C0392B", emoji: "🏍️"),
        Person(id: "f0000000-0000-4000-8000-000000000005", name: "Pazar Yürüyüşçüleri", user: "pazaryuruyus", color: "#27AE60", emoji: "🥾"),
    ]

    private static func iso(_ hoursAgo: Double) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date().addingTimeInterval(-hoursAgo * 3600))
    }

    static func feed() -> [FeedPost] {
        // (kişi, görsel, tür, açıklama, km, saniye, beğeni, saat önce)
        let rows: [(Int, String, String, String, Double, Int, Int, Double)] = [
            (0, "f1", "kosu", "Moda'dan Fenerbahçe'ye. Dönüşte simitçiye uğramak şarttı 🥯", 10.3, 3160, 248, 1),
            (1, "f2", "bisiklet", "Boğaz turu: rüzgâr gidişte karşıdan, dönüşte de karşıdan. Nasıl oluyor? 🤷‍♂️", 42.6, 5890, 512, 3),
            (2, "f3", "tirmanis", "Zirve ✔️ Bacaklar ✖️", 12.4, 14700, 389, 5),
            (3, "f4", "motor", "Şile yolu, sabah 6. Yol bizim, kahve termosta ☕", 186, 10020, 301, 8),
            (4, "f5", "yuruyus", "Belgrad Ormanı'nda 14 kişi, 0 kayıp. Rekor 🌲", 8.7, 7950, 156, 11),
        ]
        var arr: [[String: Any]] = []
        for (i, r) in rows.enumerated() {
            let p = people[r.0]
            arr.append(["id": "fake-post-\(i)", "user_id": p.id, "display_name": p.name, "username": p.user, "color": p.color,
                        "media_path": "promo/\(r.1)", "caption": r.3, "created_at": iso(r.7), "activity_kind": r.2,
                        "distance_km": r.4, "duration_s": r.5, "likes": r.6, "liked": false])
        }
        guard let d = try? JSONSerialization.data(withJSONObject: arr) else { return [] }
        return (try? JSONDecoder().decode([FeedPost].self, from: d)) ?? []
    }

    static func urls() -> [String: URL] {
        var out: [String: URL] = [:]
        for k in ["f1", "f2", "f3", "f4", "f5"] {
            if let u = Bundle.main.url(forResource: "promo_\(k)", withExtension: "jpg") { out["promo/\(k)"] = u }
        }
        return out
    }

    static func image(_ k: String) -> UIImage? {
        guard let u = Bundle.main.url(forResource: "promo_\(k)", withExtension: "jpg") else { return nil }
        return UIImage(contentsOfFile: u.path)
    }

    // MARK: Avatarlar: renkli daire üzerinde emoji
    private static var avatarCache: [String: UIImage] = [:]
    static func avatar(_ uid: String?) -> UIImage? {
        guard on, let uid, let p = people.first(where: { $0.id == uid }) else { return nil }
        if let c = avatarCache[uid] { return c }
        let img = emojiAvatar(p.emoji, p.color)
        avatarCache[uid] = img
        return img
    }
    static func emojiAvatar(_ e: String, _ hex: String) -> UIImage {
        let s = CGSize(width: 240, height: 240)
        return UIGraphicsImageRenderer(size: s).image { _ in
            UIColor(Color(hex: hex)).setFill()
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: s)).fill()
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 128)]
            let t = e as NSString
            let ts = t.size(withAttributes: a)
            t.draw(at: CGPoint(x: (s.width - ts.width) / 2, y: (s.height - ts.height) / 2), withAttributes: a)
        }
    }

    // MARK: Kendi profili (kurgusal)
    static func me(id: String) -> AccountProfile {
        AccountProfile(id: id, display_name: "Can Yıldırım", visibility: "open", color: "#F26A2E", accepted_terms_at: "2026-12-01T00:00:00.000Z",
                       bio: "Hafta içi masa başı, hafta sonu dağ başı ⛰️\nHaftada 3 koşu, 1 simit 🥯", username: "can.yildirim")
    }
    static var summary: PlayerSummary? {
        let j: [String: Any] = ["display_name": "Can Yıldırım", "color": "#F26A2E", "visibility": "open", "followers": 1284, "following": 316,
                                "posts": 9, "can_see": true, "bio": "", "total_km": 1240.5, "longest_km": 42.6, "total_s": 500000,
                                "best_pace": 287, "username": "can.yildirim", "revealed": true, "stat_posts": 9]
        guard let d = try? JSONSerialization.data(withJSONObject: j) else { return nil }
        return try? JSONDecoder().decode(PlayerSummary.self, from: d)
    }

    @MainActor static func seedOwn(_ store: ProfileStore) {
        if store.avatar == nil { store.setAvatar(emojiAvatar("😎", "#F26A2E")) }
        if store.cover == nil, let c = image("cover") { store.setCover(c) }
        guard store.posts.count < 9 else { return }
        let items: [(String, String, String, String)] = [
            ("g9", "Motor", "motor", "Kuzey Ege, 240 km, 0 pişmanlık"),
            ("g8", "Bisiklet", "bisiklet", "Köprüden köprüye"),
            ("g7", "Koşu", "kosu", "Yağmur başladı, koşu devam"),
            ("g6", "Koşu", "kosu", "İlk yarı maraton! 🎉"),
            ("g5", "Tırmanış", "tirmanis", "Bulutların üstü"),
            ("g4", "Yürüyüş", "yuruyus", "Sonbahar modu açık 🍂"),
            ("g3", "Bisiklet", "bisiklet", "Deniz, güneş, 31 km"),
            ("g2", "Koşu", "kosu", "Gece 5K, şehir uyurken"),
            ("g1", "Koşu", "kosu", "Kapadokya'da sabah koşusu 🎈"),
        ]
        for it in items {
            if let u = Bundle.main.url(forResource: "promo_\(it.0)", withExtension: "jpg"), let d = try? Data(contentsOf: u) {
                store.add(data: d, ext: "jpg", title: it.1, type: it.2, caption: it.3)
            }
        }
    }

    // MARK: Akışta otomatik kaydırma ve beğeni (video kaydı için)
    @MainActor static func autoFeed(proxy: ScrollViewProxy, ids: @escaping () -> [String], like: @escaping (String) -> Void) async {
        guard QA.has("-qaFeedScroll") else { return }
        for _ in 0..<60 where ids().isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
        let list = ids()
        guard !list.isEmpty else { return }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        like(list[0])
        try? await Task.sleep(nanoseconds: 1_600_000_000)
        for id in list.dropFirst() {
            withAnimation(.easeInOut(duration: 1.1)) { proxy.scrollTo(id, anchor: .top) }
            try? await Task.sleep(nanoseconds: 1_700_000_000)
            like(id)
            try? await Task.sleep(nanoseconds: 1_300_000_000)
        }
    }
}
