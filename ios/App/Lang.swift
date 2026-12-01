import SwiftUI

/// Uygulama dili: Otomatik (telefon Türkçeyse Türkçe, değilse İngilizce), Türkçe ya da English.
enum AppLang {
    static var pref: String { UserDefaults.standard.string(forKey: "lang") ?? "auto" }
    static var isEnglish: Bool {
        switch pref {
        case "tr": return false
        case "en": return true
        default: return !(Locale.preferredLanguages.first ?? "tr").hasPrefix("tr")
        }
    }
}

extension AppLang {
    /// Tarih ve sayı biçimleri uygulama diline uyar (telefonun bölgesi Türkçe olsa bile)
    static var locale: Locale { Locale(identifier: isEnglish ? "en_GB" : "tr_TR") }
    /// Ondalık ayırıcı: Türkçede virgül, İngilizcede nokta
    static func dec(_ s: String) -> String { isEnglish ? s : s.replacingOccurrences(of: ".", with: ",") }
}

/// Metin çevirisi: Türkçe asıl metindir; İngilizce seçiliyse sözlükten gelir, yoksa Türkçe kalır.
func L(_ s: String) -> String { AppLang.isEnglish ? (enStrings[s] ?? s) : s }
/// Biçimli metin: L("Sinyal iyi · ±%d m") gibi, ardından değerler
func LF(_ s: String, _ args: CVarArg...) -> String { String(format: L(s), arguments: args) }

private let enPairs: [(String, String)] = [
    ("Araç hızında gidiyorsun", "You're moving at vehicle speed"),
    ("Hızın araç hızına çıktı. Aktivite devam ediyor mu, yoksa araca mı bindin?", "Your speed looks like a vehicle's. Is the activity still going, or did you get in a vehicle?"),
    ("Devam ediyor", "Still going"), ("Araca bindim, bitir", "I got in a vehicle, finish"),
    ("Kayıt hâlâ açık", "Recording is still on"), ("%d dakikadır yerinde duruyorsun. Kaydı bitirelim mi?", "You haven't moved for %d minutes. Finish the recording?"),
    ("Kayda devam", "Keep recording"), ("Aktivite kaydedildi", "Activity saved"),
    ("Araca binilen noktada kesildi.", "Cut at the point where you got in a vehicle."), ("Hareketsiz kalınan noktada kesildi.", "Cut at the point where you stopped moving."),
    ("dakika", "min"), ("dk", "min"), ("maks", "max"), ("Mesafe", "Distance"),
    ("Yeni sürüm mevcut", "New version available"), ("Güncelle", "Update"), ("Sürüm %@ App Store'da", "Version %@ is on the App Store"),
    ("Adım kartını göster", "Show steps card"), ("Adım", "Steps"), ("Adımlar", "Steps"), ("Adını yaz", "Enter a name"),
    ("Aktif kalori", "Active calories"), ("Aktivite ayarları", "Activity settings"), ("Aktivite bitirilsin mi?", "Finish activity?"),
    ("Aktivite kartı", "Activity card"), ("Aktivite silinsin mi? Bu işlem geri alınamaz.", "Delete this activity? This cannot be undone."),
    ("Aktivite", "Activity"), ("Aktiviteden başla", "Start from an activity"), ("Aktiviteler", "Activities"),
    ("Aktiviteyi Sağlık'a kaydet", "Save activity to Health"), ("Akşam", "Evening"), ("Anlık tempo", "Current pace"),
    ("Apple Sağlık", "Apple Health"), ("Apple Sağlık'a bağlan", "Connect to Apple Health"), ("Araç", "Vehicle"),
    ("Ayarlar'dan Bluetooth'u aç.", "Turn on Bluetooth in Settings."), ("Açık", "Light"), ("Açıklama ekle", "Add caption"),
    ("Açıklama ekle…", "Add caption…"), ("Açıklamayı düzenle", "Edit caption"), ("BAŞLA", "START"), ("Bağlanamadı", "Could not connect"),
    ("Bağlantıyı kes", "Disconnect"), ("Bağlanıyor…", "Connecting…"), ("Başla", "Start"), ("Beyaz", "White"),
    ("Bir aktiviteye dokun: fotoğrafa ya da videoya ekle.", "Tap an activity to add it to a photo or video."),
    ("Bir aktiviteyi fotoğrafa ekleyip Paylaş'a bastığında görsel burada birikir.", "Images you share from the photo editor collect here."),
    ("Bir güne dokun: o günün özeti açılır.", "Tap a day to see its summary."), ("Birim", "Unit"), ("Birimler", "Units"),
    ("Birleştirici başlatılamadı.", "Could not start the merger."), ("Bisiklet", "Cycling"), ("Bitir ve kaydet", "Finish and save"),
    ("Bitir", "Finish"), ("Bitti", "Done"), ("Bluetooth kapalı", "Bluetooth is off"), ("Boy", "Height"),
    ("Bu ay kayıtlı spor aktivitesi yok.", "No workouts recorded this month."), ("Bu ay kayıtlı sürüş yok.", "No drives recorded this month."),
    ("Bu cihazda Sağlık verisi yok.", "No Health data on this device."), ("Bu gün kayıtlı spor aktivitesi yok.", "No workouts recorded this day."),
    ("Bu gün kayıtlı sürüş yok.", "No drives recorded this day."), ("Bu kayıt silinsin mi?", "Delete this recording?"),
    ("Bu paylaşım profilinden silinsin mi? (Fotoğraflar'a kaydettiysen oradaki kopya silinmez.)", "Remove this post from your profile? (A copy saved in Photos is not deleted.)"),
    ("Bu türde paylaşım yok", "No posts of this type"), ("Bugün", "Today"), ("Canlı veri", "Live data"), ("Devam", "Resume"),
    ("Değiştir", "Change"), ("Duraklatıldı", "Paused"), ("Durduruluyor…", "Stopping…"), ("Editörde aç", "Open in editor"),
    ("Ekran açık kalsın", "Keep screen on"), ("Ekran açık kalırsa pil daha hızlı biter. Kapalıyken de kayıt sürer.", "Keeping the screen on drains the battery faster. Recording continues when it is off."),
    ("Ekran bulunamadı.", "Screen not found."), ("Ekran kaydı bu cihazda şu an kullanılamıyor.", "Screen recording is not available on this device right now."),
    ("Ekran kaydı ile (gerçek zamanlı)", "With screen recording (real time)"), ("Ekranı kapatma, uygulamadan çıkma", "Don't turn off the screen or leave the app"),
    ("Ekranı kilitleyebilirsin, kayıt devam eder.", "You can lock the screen, recording continues."),
    ("Flyover videosu Fotoğraflar'a kaydedildi.", "Flyover video saved to Photos."), ("Flyover videosu", "Flyover video"), ("Flyover", "Flyover"),
    ("Fotoğrafa ekle", "Add to photo"), ("Fotoğraflar izni verilmedi (Ayarlar > KROVA > Fotoğraflar)", "Photos permission denied (Settings > KROVA > Photos)"),
    ("Fotoğraflar'a kaydetme izni verilmedi. iPhone Ayarlar > KROVA > Fotoğraflar'dan izin ver.", "Permission to save to Photos was denied. Allow it in iPhone Settings > KROVA > Photos."),
    ("GPS + GoPro kaydını başlat", "Start GPS + GoPro recording"), ("GPS kaydını başlat", "Start GPS recording"), ("GPS zayıf", "Weak GPS"),
    ("GPX paylaş", "Share GPX"), ("GPX'i paylaş", "Share GPX"), ("Geçen hafta", "Last week"), ("Geçen süre", "Elapsed time"),
    ("GoPro aranıyor…", "Looking for GoPro…"), ("GoPro bağlantısı kapandı.", "GoPro connection closed."),
    ("GoPro bağlantısı koptu, yeniden bağlanılıyor…", "GoPro connection lost, reconnecting…"), ("GoPro bağlı değil", "GoPro not connected"),
    ("GoPro bağlı", "GoPro connected"), ("GoPro ile eşleşti", "Paired with GoPro"), ("GoPro ile sürüş kaydı", "Drive recording with GoPro"),
    ("GoPro kaydını da başlat", "Also start GoPro recording"),
    ("GoPro kayıt komutunu reddetti (kart dolu/yok ya da kamera meşgul olabilir).", "GoPro rejected the record command (card full/missing or camera busy)."),
    ("GoPro sensör verisi ya da GPS ile canlı göstergeler", "Live gauges from GoPro sensor data or GPS"), ("GoPro'ya bağlan", "Connect to GoPro"),
    ("Görünüm", "Appearance"), ("Gösterilecek bilgiler (en fazla 4)", "Stats to show (up to 4)"), ("Gün", "Day"), ("Güncelle", "Update"),
    ("Günlük adımların ve yürüyüşlerin burada görünsün. Bitirdiğin aktiviteler de Sağlık uygulamasına antrenman olarak yazılır.", "See your daily steps and walks here. Finished activities are also saved to the Health app as workouts."),
    ("Günlük hedefler", "Daily goals"), ("Hafta", "Week"), ("Harita hazırlanıyor…", "Preparing map…"), ("Henüz aktivite yok", "No activities yet"),
    ("Henüz paylaşım yok", "No posts yet"), ("Hepsi", "All"), ("Her 1 km", "Every 1 km"), ("Her 2 km", "Every 2 km"), ("Her 5 km", "Every 5 km"),
    ("Her kilometrede sesli bildirim", "Voice update every kilometer"), ("Hız", "Speed"),
    ("Hız, rota ve eğim göstergeleri videoyla birlikte akar", "Speed, route and incline gauges play along with the video"),
    ("Hızlı kaydet (15 kare/sn)", "Fast save (15 fps)"), ("Hızlı", "Fast"), ("KROVA imzası", "KROVA signature"),
    ("Kaliteli kaydet (20 kare/sn)", "High quality save (20 fps)"),
    ("Kalori hesabı için kullanılır; yalnızca bu cihazda tutulur. Aktif kalori = hareketle yakılan enerji (dinlenme enerjisi çıkarılmış), Apple Fitness'taki gibi.", "Used for calorie estimates; stays on this device only. Active calories = energy burned by movement (resting energy excluded), like Apple Fitness."),
    ("Kalori için boy ve kilonu gir", "Enter your height and weight for calories"), ("Kalori", "Calories"),
    ("Kaloriyi de yaz (saat takıyorsan kapat)", "Also write calories (turn off if you wear a watch)"),
    ("Kamera bulunamadı. GoPro açık mı ve telefonun yakınında mı?", "Camera not found. Is the GoPro on and near your phone?"),
    ("Kamerayı aç. Uyku modundaysa bir tuşa bas.", "Turn the camera on. If it is asleep, press a button."),
    ("Kamerayı bağla, GPS ile birlikte başlat", "Connect the camera and start with GPS"),
    ("Kapalıyken harita düz görünür: rota çizgisi ve nokta binaların arkasında kalıp kaybolmaz, video akıcı olur.", "When off, the map is flat: the route line and dot never hide behind buildings, and the video stays smooth."),
    ("Kapat", "Close"), ("Kare oluşturulamadı.", "Could not create frame."), ("Kart ya da canlı veri", "Card or live data"),
    ("Kayda başla", "Start recording"), ("Kaydetmeden sil", "Delete without saving"), ("Kaydetmeden önce", "Before saving"),
    ("Kaydı durdur", "Stop recording"), ("Kayıtlar", "Recordings"), ("Kayıt kaydedilmedi", "Recording not saved"),
    ("Kayıt sırasında", "While recording"),
    ("Kayıt çok kısaydı (20 m'den az ya da 15 sn'den kısa hareket), bu yüzden kaydedilmedi.", "The recording was too short (under 20 m or 15 s of movement), so it was not saved."),
    ("Kayıtlı kamerayı unut", "Forget saved camera"), ("Kilo", "Weight"), ("Kilometre (km, m)", "Kilometers (km, m)"),
    ("Kilometre bölümleri", "Kilometer splits"), ("Konum bekleniyor", "Waiting for location"), ("Konum izni ayarları", "Location permission settings"),
    ("Konum izni yok", "No location permission"), ("Koyu", "Dark"), ("Koşu", "Run"), ("Maks hız", "Max speed"), ("Mavi", "Blue"),
    ("Mesafe", "Distance"),
    ("Mesafe, hız, tempo ve yükseklik gösterimini değiştirir. Kayıtlar değişmez. Kilometre bölümleri tablosu ve sesli bildirim şimdilik kilometre olarak kalır.", "Changes how distance, speed, pace and elevation are shown. Recordings are not changed. The splits table and voice updates stay in kilometers for now."),
    ("Mil (mi, ft)", "Miles (mi, ft)"), ("Mono", "Mono"),
    ("Motor sürüşünü GPS ile kaydet. GoPro bağlıysa kamerayı da birlikte başlatır; sonra Video sekmesinde göstergeli videoyu oluşturursun.", "Record your motorcycle ride with GPS. If a GoPro is connected it starts the camera too; then build the video with gauges in the Video tab."),
    ("Motor", "Motorcycle"), ("Nasıl kullanılır?", "How does it work?"), ("Ort. hız", "Avg. speed"), ("Ort. tempo", "Avg. pace"),
    ("Otomatik duraklat", "Auto-pause"), ("Otomatik duraklatıldı", "Auto-paused"), ("Parçalar birleştirilemedi.", "Could not merge the segments."),
    ("Paylaş", "Share"), ("Paylaşımı düzenle", "Edit post"), ("Pembe", "Pink"), ("Profil fotoğrafını değiştir", "Change profile photo"),
    ("Profil", "Profile"), ("Profilde paylaş", "Share on profile"), ("Rota rengi", "Route color"),
    ("Rota ve değerler sabit kart olarak belirir; hangi saniyede ve ne kadar süre kalacağını sen seçersin", "Route and values appear as a fixed card; you choose when it shows and for how long"),
    ("Rota ve değerlerle paylaşılabilir görsel", "Shareable image with route and values"),
    ("Saat eşitlendi. Kayıt düğmesi GoPro'yu da başlatır.", "Clock synced. The record button also starts the GoPro."),
    ("Sabah", "Morning"), ("Sabitle", "Pin"), ("Sabitlemeyi kaldır", "Unpin"), ("Sarı", "Yellow"),
    ("Sağlık'ta kilo/boy bulunamadı ya da erişim kapalı. iPhone Ayarlar > Sağlık > Veri Erişimi > KROVA'dan aç; ya da elle gir.", "No weight/height found in Health, or access is off. Enable it in iPhone Settings > Health > Data Access > KROVA, or enter it manually."),
    ("Sağlık'tan al", "Get from Health"), ("Sağlık'tan alındı.", "Imported from Health."), ("Serif", "Serif"), ("Sesli bildirim", "Voice updates"),
    ("Sil", "Delete"), ("Sistem", "System"), ("Spor", "Sports"), ("Standart", "Standard"),
    ("Stüdyo (video) ekranı şimdilik her zaman koyu kalır.", "The Studio (video) screen always stays dark for now."), ("Stüdyo", "Studio"),
    ("Süre", "Time"), ("Sürüş", "Drive"), ("Sıklık", "Frequency"), ("Tamam", "OK"), ("Tema", "Theme"), ("Tempo", "Pace"),
    ("Turuncu", "Orange"), ("Tür", "Type"), ("Tırmanış", "Climb"), ("Uygulamaya 10 dakikadır dönülmediği için kayıt iptal edildi.", "The recording was cancelled because the app was not reopened for 10 minutes."),
    ("Vazgeç", "Cancel"), ("Video hazırlanıyor", "Preparing video"),
    ("Video hazırlanırken uygulamayı açık tut. Başka uygulamaya geçersen veya ekran kapanırsa kayıt duraklar, geri dönünce kaldığı yerden devam eder. Hızlı yaklaşık 1–2, kaliteli 3–5 dakika sürer.", "Keep the app open while the video is prepared. If you switch apps or the screen turns off, it pauses and resumes when you return. Fast takes about 1–2 minutes, high quality 3–5."),
    ("Video seç", "Choose video"), ("Video tamamlanamadı.", "Could not finish the video."), ("Video yazıcı başlatılamadı.", "Could not start the video writer."),
    ("Video yazılamadı. Uygulamayı açık tutup tekrar dene.", "Could not write the video. Keep the app open and try again."), ("Video yazılamadı.", "Could not write the video."),
    ("Videodan başla", "Start from a video"), ("Videoya ekle", "Add to video"), ("Videoya nasıl eklensin?", "How should it be added to the video?"),
    ("Vücut bilgileri", "Body info"),
    ("Yaklaşık 10 saniye yerinde durursan kayıt kendiliğinden bekler, yürümeye başlayınca devam eder. Yürüyüşte varsayılan kapalıdır.", "If you stay still for about 10 seconds, recording pauses by itself and resumes when you move. Off by default for walking."),
    ("Yavaş", "Slow"), ("Yazı tipi", "Font"), ("Yazı", "Text"), ("Yeşil", "Green"), ("Yuvarlak", "Rounded"), ("Yükseklik", "Altitude"),
    ("Yükseliş (barometre)", "Elevation gain (barometer)"), ("Yükseliş", "Elevation gain"), ("Yürünen", "Walked"), ("Yürüyüş", "Walk"),
    ("Yürüyüş, koşu, bisiklet ya da motor sürüşünü başlat; rota ve değerler burada birikir.", "Start a walk, run, ride or motorcycle drive; your routes and stats collect here."),
    ("Yıl", "Year"), ("adım", "steps"), ("paylaşım", "posts"),
    ("Özet sekmesinden bir kayıt başlat; bitince burada görünür.", "Start a recording from the Summary tab; it shows up here when done."),
    ("Özet", "Summary"), ("Öğle", "Noon"), ("Öğleden sonra", "Afternoon"), ("İlk aktiviteni kaydet", "Record your first activity"), ("İptal", "Cancel"),
    ("İstersen yalnızca GPS kaydı da alabilirsin.", "You can also record with GPS only."), ("İsteğe bağlı", "Optional"), ("İzin ver", "Allow"), ("İzinler", "Permissions"),
    ("Gece", "Night"), ("Ay", "Month"), ("Dil", "Language"), ("Otomatik: telefon Türkçeyse Türkçe, değilse İngilizce. Fotoğraf ve video editörü şimdilik Türkçe kalır.", "Automatic: Turkish if your phone is Turkish, otherwise English. The photo and video editors stay in Turkish for now."), ("Otomatik", "Automatic"), ("Türkçe", "Turkish"),
    ("Sinyal iyi · ±%d m", "Good signal · ±%d m"), ("Sinyal orta · ±%d m", "Fair signal · ±%d m"), ("Sinyal zayıf · ±%d m", "Weak signal · ±%d m"),
    ("Mesafe (%@)", "Distance (%@)"), ("Hız (%@)", "Speed (%@)"), ("Maks %@", "Max %@"), ("Mesafe %@", "Distance %@"),
    ("%@ başladı", "%@ started"), ("%@ bağlı", "%@ connected"), ("GoPro kayıtta · %@", "GoPro recording · %@"), ("Kayda dön · %@", "Back to recording · %@"),
    ("Kaydedilemedi: %@", "Could not save: %@"), ("Bağlanılamadı: %@", "Could not connect: %@"), ("Kayıt başlatılamadı: %@", "Could not start recording: %@"),
    ("Kayıt kaydedilemedi: %@", "Could not save recording: %@"), ("Video hazırlanamadı: %@", "Could not prepare video: %@"),
    ("En fazla %d paylaşım sabitlenebilir", "You can pin up to %d posts"),
    ("Eşleşme gerekli. GoPro'da: Tercihler → Kablosuz Bağlantılar → Cihaz Bağla → GoPro Quik. (%@)", "Pairing required. On the GoPro: Preferences → Wireless Connections → Connect Device → GoPro Quik. (%@)"),
    ("GPS sinyali kaydın %%%d'inde zayıftı; mesafe ve rota gerçekten biraz farklı olabilir.", "GPS signal was weak for %d%% of the recording; distance and route may differ slightly."),
    ("Bu hızda %@ gibi görünüyor. Türü değiştirirsen kalori de ona göre hesaplanır.", "At this speed it looks like %@. If you change the type, calories are recalculated."),
    ("bilinmeyen hata", "unknown error"), ("Reklam gizlilik seçenekleri", "Ad privacy options"), ("Gizlilik", "Privacy"), ("• Telefon gidonda, gökyüzünü görecek şekilde dursun.\n• Sinyal \"iyi\" olunca kaydı başlat.\n• GoPro bağlıysa kayıt düğmesi kamerayı da başlatır; video ile GPS otomatik eşleşir.\n• Bitince \"Videoya ekle\" ile Video sekmesinde göstergeli videoyu oluştur.", "• Keep the phone on the handlebars with a clear view of the sky.\n• Start recording when the signal is \"good\".\n• If a GoPro is connected, the record button starts the camera too; video and GPS match automatically.\n• When done, tap \"Add to video\" to build the video with gauges in the Video tab."), ("Bu hafta", "This week"), ("%@ haftası", "Week of %@"),
    ("Sistem bir izin penceresi gösterecek, \"Kaydı Başlat\"a bas. Kayıt bitene kadar ekranı kapatma ve uygulamadan çıkma; yoksa kayıt iptal olur.", "The system will show a permission prompt; tap \"Start Recording\". Don't turn off the screen or leave the app until it finishes, or the recording is cancelled."),
    (" Şarjın düşük, şarja takman önerilir.", " Battery is low, plugging in is recommended."), (" Düşük Güç Modu açık, kayıt yavaşlayabilir.", " Low Power Mode is on, recording may be slower."),
    ("Üstteki seçimi \"Hepsi\" yaparak tüm paylaşımlarını görebilirsin.", "Set the filter above to \"All\" to see all your posts."),
    ("İlk bağlantı: GoPro'da aşağı kaydır → Tercihler → Kablosuz Bağlantılar → Cihaz Bağla → GoPro Quik. Sonra burada \"GoPro ekle\"ye bas ve eşleşme isteğini onayla.", "First connection: on the GoPro swipe down → Preferences → Wireless Connections → Connect Device → GoPro Quik. Then tap \"Add GoPro\" here and confirm the pairing request."),
    ("Adımlar yalnızca bu cihazda gösterilir. İstersen fotoğrafa ekleyeceğin değerler arasından \"Adım\"ı seçebilirsin. Erişimi iPhone Ayarlar > Sağlık > Veri Erişimi bölümünden de değiştirebilirsin.", "Steps are shown on this device only. You can pick \"Steps\" among the values to add to a photo. You can also change access in iPhone Settings > Health > Data Access."),
    ("Kayıt ekran kilitliyken de sürsün diye konum izni \"Her zaman\" olmalı.", "Location permission must be \"Always\" so recording continues while the screen is locked."),
]
let enStrings: [String: String] = Dictionary(enPairs, uniquingKeysWith: { a, _ in a })
