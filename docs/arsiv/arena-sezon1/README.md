# Arena (Sezon 1) — arşiv notu

Arena, 8 Aralık 2026'da uygulamadan kaldırıldı. Bu klasör, oyunun nasıl çalıştığını ve gerekirse nasıl geri getirileceğini anlatır.

- **Son çalışan kod:** `arsiv/arena-sezon1` dalı (commit `0806b76`). Bu dalda `ios/App/Territory.swift` ve ona bağlı her şey durur.
- **Sunucu:** tablolar, fonksiyonlar ve `territory` edge fonksiyonu Supabase'de duruyor (veri kaybolmasın diye silinmedi). Tanımları bu klasörde: `server.sql`, `territory-edge.ts`.
- **Uygulamadaki anahtar:** `app_config.explore_enabled` artık `false`. Eski sürümler (build 71 ve öncesi) bu değeri okuyup Arena sekmesini gizler.

## Oyun kuralları

- Haritada H3 çözünürlük 9 altıgenler (bir kenarı ~170 m). Sunucu sorguları res 6 üst hücreye göre yapılır.
- Herkes **5 başlangıç sikkesiyle** başlar.
- GPS ile kaydedilen yürüyüş/koşu/doğa yürüyüşünde **her km = 1 sikke**, bisiklette **2 km = 1 sikke**. Elle girilen aktiviteler ve sürüşler sikke vermez.
- Günlük kazanç sınırı 80 sikke. Sezon başlangıcı 29 Kasım 2026; öncesindeki aktiviteler sayılmaz.
- Boş altıgen almak 1 sikke, başkasının altıgenini almak 3 sikke.
- İlk altıgen her yere konabilir; sonrakiler kendi alanına komşu olmalı.
- Alınan altıgen **24 saat kalkanlıdır**; bu sürede kimse alamaz.
- Su üstündeki altıgenler gösterilmez ve alınamaz (istemcide harita görüntüsünün rengine bakılarak ayıklanıyordu).

## Akış

1. **Sikke kazanma (istemci → `territory` edge, `action: award`):** Biten her GPS spor aktivitesi için noktalar (en az 3 sn aralıklı `[t, lat, lon]`) gönderilir. Edge fonksiyonu türüne göre imkânsız hızları (yürüyüş 3,6 · koşu 7,5 · bisiklet 20 m/s) ayıklar. Kötü mesafe %25'i geçerse aktiviteyi reddeder, geçerli km'yi `wallet_award_internal` ile yazar. Konum noktaları saklanmaz, yalnızca km yazılır. Aynı aktivite iki kez sayılmaz (`wallet_awards` birincil anahtarı). İstemci gönderilenleri `UserDefaults["coinDone"]` içinde tutar.
2. **Bakiye:** `my_wallet()` = 5 + ⌊Σ km × ağırlık⌋ − harcanan.
3. **Altıgen alma (`action: claim`):** Edge fonksiyonu hücreyi ve komşularını h3-js ile hesaplar, `territory_claim_internal` kuralları uygular (bakiye, kalkan, komşuluk, engelleme). Başkasından alınırsa `events` tablosuna `took` bildirimi düşer.
4. **Harita:** `territory_cells(parents text[])` görünür bölgedeki sahipli hücreleri, `territory_board()` sıralamayı döndürür.

## İstemci tarafı (arşiv dalında)

- `Territory.swift`: `TerritoryView` (beyaz MapKit haritası, fosforik yeşil boş altıgen çizgileri, `WaterMask`, `ShapeCache`, HUD, seçili hücre kartı, kurallar ve sıralama sayfaları).
- `Account.swift` → "Sezon 1" bölümü: `Wallet`, `TCell`, `TerrRow`, `ClaimResult`, `wallet()`, `territoryCells`, `territoryBoard`, `claim`, `award`.
- `TelemetriGoApp.swift` → `exploreOn`, `loadConfig()`, `awardCoins()`, Arena sekmesi (`hexagon.fill`).
- KrovaCore `HexGrid` (H3): `cell`, `parent`, `boundary`, `disk`, `neighbors`, `center`.

Performans dersleri: altıgen şekillerini `@State` sözlükte önbelleklemek yeniden çizim fırtınası yaptı; bunun yerine sınıf (`ShapeCache`) kullanıldı. Izgara yalnızca yakın zoom'da (span < 0,035, yarıçap ≤ 8) çizildi. Su maskesi piksel çözümü arka planda yapıldı.

## Geri getirmek için

1. `git checkout arsiv/arena-sezon1 -- ios/App/Territory.swift`, ardından o daldaki `Account.swift`, `TelemetriGoApp.swift` ve Lang parçalarını taşı. KrovaCore `HexGrid` hâlâ duruyorsa doğrudan kullanılabilir.
2. Sunucu nesneleri silinmişse `server.sql` ve `territory-edge.ts` ile yeniden kur (edge: `verify_jwt: true`).
3. Yeni sezonsa `SEASON_START` değerini ve istemcideki `seasonStart`'ı güncelle, `territory`/`territory_spend`/`wallet_awards` tablolarını boşalt.
4. `app_config.explore_enabled = true`.
5. Gizlilik politikası ve App Store metinlerine Arena bölümünü geri ekle.
