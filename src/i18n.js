// Fotoğraf editörü dili: iOS uygulaması dili window.__TG_LANG ile verir ('tr' | 'en'). Türkçede hiçbir şey değişmez.
export const lang = window.__TG_LANG === 'en' ? 'en' : 'tr';
export const LOC = lang === 'en' ? 'en-US' : 'tr-TR';

const EN = {
  // sayfa
  'Aktivite': 'Activity', 'Aktiviteler': 'Activities', 'Aktivitelerin': 'Your activities', 'Aktivite türü': 'Activity type',
  'Aktivite · TelemetriGo': 'Activity · KROVA', 'TelemetriGo': 'KROVA', 'TelemetriGo · Veriler bu cihazda kalır': 'KROVA · Your data stays on this device',
  'GPS Kayıt': 'GPS Record', 'Yeni kayıt': 'New recording', 'GPX içe aktar': 'Import GPX', 'GPX indir': 'Download GPX', 'GPX dosyası seç': 'Choose GPX file',
  'Aktiviteler yalnızca bu cihazda saklanır. Strava, Garmin veya başka uygulamalardan dışa aktardığın GPX dosyalarını da ekleyebilirsin.': 'Activities are stored only on this device. You can also add GPX files exported from Strava, Garmin or other apps.',
  'Aktivite sırasında çektiğin fotoğrafları seç; çekim saatine göre rotada işaretlenir.': 'Pick photos you took during the activity; they are pinned on the route by capture time.',
  '(en fazla 6)': '(up to 6)', 'isteğe bağlı': 'optional',
  'Fotoğraf seç': 'Choose photo', 'Fotoğrafı değiştir': 'Change photo', 'Fotoğrafı kaldır': 'Remove photo', 'Fotoğrafını ekle': 'Add your photo',
  'Fotoğrafsız devam et': 'Continue without a photo', 'Fotoğrafa ekle': 'Add to photo', 'Videoya ekle': 'Add to video', 'Video': 'Video',
  'Fotoğraf yakınlaştırma': 'Photo zoom', 'Fotoğrafları rotaya yerleştir': 'Pin photos on the route',
  'Rota ve değerler fotoğrafın üstüne yerleşir': 'The route and values are placed on top of your photo',
  'Rotayı ve değerleri sürükleyerek taşı. Fotoğrafı kaydırmak için boş alanı sürükle.': 'Drag the route and values to move them. Drag empty space to pan the photo.',
  'Başlangıç ve bitişi gizle': 'Hide start and finish', 'Evinin veya işyerinin yeri belli olmasın (200 m)': 'Keep your home or workplace private (200 m)',
  'Boyut': 'Size', 'Şablon': 'Template', 'Yazı': 'Text', 'Renk': 'Color', 'Renkli': 'Colored', 'Orta': 'Medium', 'Değerler': 'Values', 'İmza': 'Signature', 'İmza stili': 'Signature style', 'Harita': 'Map', 'Sayfalar': 'Pages',
  'Gösterilecek değerler': 'Values to show', 'Harita arka planı': 'Map background', 'Harita biçimi': 'Map shape', 'Rota rengi': 'Route color', 'Rota çizgisi': 'Route line',
  'Yazı rengi': 'Text color', 'Yazı tipi': 'Font', 'Seçili blok boyutu': 'Selected block size', 'Konum': 'Position', 'Paylaşım': 'Sharing', 'Kaydet / Paylaş': 'Save / Share',
  'K rota logosu ve KROVA yazısı': 'K route logo and KROVA text', 'Profilde paylaş': 'Share to profile', 'Dışa paylaş': 'Share externally', 'İndir': 'Download', 'Sil': 'Delete', 'Geri': 'Back',
  'Kilometre bölümleri': 'Kilometer splits', 'Hız': 'Speed', 'Yükseklik': 'Elevation', 'Km': 'Km', 'Tempo': 'Pace',
  'Yürüyüş, koşu, bisiklet ve sürüşlerini kaydet; rotayı ve değerleri fotoğrafına ya da videona ekle.': 'Record your walks, runs, rides and drives; add the route and values to your photo or video.',
  'Henüz aktivite yok': 'No activities yet', 'GPS Kaydedici ile yeni bir kayıt başlat ya da bir GPX dosyası ekle.': 'Start a new recording or add a GPX file.', 'Kayda başla': 'Start recording',
  "1 km'den kısa": 'Under 1 km',
  // değerler
  'Mesafe': 'Distance', 'Süre': 'Time', 'Tempo / hız': 'Pace / speed', 'Yükseliş': 'Elevation gain', 'Maks hız': 'Max speed', 'Geçen süre': 'Elapsed time', 'Adım': 'Steps', 'Kalori': 'Calories',
  'Hareket süresi': 'Moving time', 'Ort. tempo': 'Avg pace', 'Ort. hız': 'Avg speed', 'En hızlı km': 'Fastest km', 'Bu hafta': 'This week', 'Bu hafta süre': 'Time this week', 'Bu ay aktivite': 'Activities this month',
  // şablonlar ve biçimler
  'Rota + değerler': 'Route + values', 'Büyük rakam': 'Big number', 'Dikey liste': 'Vertical list', 'Alt bant': 'Bottom bar', 'Harita kartı': 'Map card', 'Saydam etiket': 'Transparent tag',
  'Yuvarlak köşe': 'Rounded', 'Daire': 'Circle', 'Keskin': 'Sharp', 'Otomatik': 'Auto', 'Beyaz': 'White', 'Siyah': 'Black', 'Sarı': 'Yellow',
  'Standart': 'Standard', 'Yuvarlak': 'Rounded', 'Teknik': 'Technical', 'Klasik': 'Classic',
  '3:4 Profil': '3:4 Profile', '9:16 Hikâye': '9:16 Story', '4:5 Gönderi': '4:5 Post', '1:1 Kare': '1:1 Square', 'Fotoğraf': 'Photo', 'Orijinal': 'Original',
  'Logo + ROVA': 'Logo + ROVA', 'Sadece logo': 'Logo only', 'Logo + KROVA': 'Logo + KROVA',
  'Alt orta': 'Bottom center', 'Sol alt': 'Bottom left', 'Sağ alt': 'Bottom right', 'Üst orta': 'Top center', 'Küçük': 'Small', 'Büyük': 'Large', 'Açık': 'On', 'Kapalı': 'Off',
  'En fazla 6 değer seç': 'Choose up to 6 values',
  // sekmeler
  'Göstergeler': 'Gauges', 'Görünüm': 'Appearance', 'Dışa aktar': 'Export', 'İçerik': 'Content', 'Yerleşim': 'Layout',
  // türler
  'Yürüyüş': 'Walk', 'Koşu': 'Run', 'Tırmanış': 'Climb', 'Bisiklet': 'Cycling', 'Motor': 'Motorcycle', 'Araç': 'Drive',
  // iletiler
  'Aktivite bulunamadı.': 'Activity not found.', 'Aktivite bulunamadı': 'Activity not found',
  'Bu aktivite bu cihazdan silinsin mi? Bu işlem geri alınamaz.': 'Delete this activity from this device? This cannot be undone.',
  'Bu fotoğraf açılamadı. JPEG veya PNG dene.': "This photo couldn't be opened. Try a JPEG or PNG.",
  'Önceki ayarlar yüklenemedi: ': 'Previous settings could not be loaded: ', 'Görsel oluşturulamadı: ': "Couldn't create the image: ", 'Profile eklenemedi: ': "Couldn't add to profile: ",
  "Fotoğraflar'a kaydedildi.": 'Saved to Photos.', 'Kaydedilemedi: ': 'Could not save: ', 'izin verilmedi': 'permission denied', 'Aktivite açılamadı: ': 'Could not open the activity: ',
  'Geceleri': 'Night',
};
const PAT = [
  [/^(\d+) fotoğraf bu aktivitenin saatleri dışında çekilmiş; rotaya eklenmedi\.$/, (m, n) => `${n} photo(s) were taken outside this activity's time and were not added to the route.`],
  [/^(.*) · (Yürüyüş|Koşu|Tırmanış|Bisiklet|Motor|Araç)$/, (m, a, b) => `${a} · ${EN[b]}`],
];
export const TX = s => (lang === 'en' && typeof s === 'string' && EN[s] !== undefined) ? EN[s] : s;
export const upper = s => String(s).toLocaleUpperCase(LOC);

const tr1 = s => {
  const t = s.trim(); if (!t) return s;
  let o = EN[t];
  if (o === undefined) for (const [re, f] of PAT) { const m = t.match(re); if (m) { o = f(...m); break; } }
  if (o === undefined) {   // sonu "x: ..." gibi ek içeren iletiler
    for (const k of Object.keys(EN)) if (k.endsWith(': ') && t.startsWith(k.trim())) { const rest = t.slice(k.trim().length).trim(); o = EN[k].trimEnd() + " " + (EN[rest] ?? rest); break; }
  }
  return o === undefined ? s : s.replace(t, o);
};
const ATTRS = ['placeholder', 'title', 'aria-label', 'alt'];
function walk(n) {
  if (n.nodeType === 3) { const v = tr1(n.nodeValue); if (v !== n.nodeValue) n.nodeValue = v; return; }
  if (n.nodeType !== 1 || /^(SCRIPT|STYLE)$/.test(n.tagName)) return;
  for (const a of ATTRS) { const v = n.getAttribute(a); if (v) { const o = tr1(v); if (o !== v) n.setAttribute(a, o); } }
  for (const c of n.childNodes) walk(c);
}
if (lang === 'en') {
  document.documentElement.lang = 'en';
  let busy = false;
  const run = () => { if (busy) return; busy = true; try { walk(document.body || document.documentElement); } finally { busy = false; } };
  new MutationObserver(run).observe(document.documentElement, { subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ATTRS });
  document.addEventListener('DOMContentLoaded', run); run();
}

/** "Sabah yürüyüşü" / "Morning walk" */
export function actTitle(type, start) {
  const h = new Date(start).getHours(), i = h < 5 ? 0 : h < 11 ? 1 : h < 14 ? 2 : h < 18 ? 3 : h < 22 ? 4 : 0;
  if (lang === 'en') {
    const part = ['Night', 'Morning', 'Midday', 'Afternoon', 'Evening'][i];
    return part + ' ' + ({ yuruyus: 'walk', kosu: 'run', tirmanis: 'climb', bisiklet: 'ride', motor: 'motorcycle ride', arac: 'drive' }[type] || 'activity');
  }
  const part = ['Gece', 'Sabah', 'Öğle', 'Öğleden sonra', 'Akşam'][i];
  return `${part} ${{ yuruyus: 'yürüyüşü', kosu: 'koşusu', tirmanis: 'tırmanışı', bisiklet: 'bisiklet turu', motor: 'sürüşü', arac: 'yolculuğu' }[type] || 'aktivitesi'}`;
}
