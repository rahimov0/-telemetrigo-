import Foundation
import CoreLocation
import AVFoundation
import CoreMotion
import UserNotifications
import UIKit
import KrovaCore

/// Aktivite türleri (web tarafıyla aynı anahtarlar). Kurallar çekirdekteki `ActivityKind` üzerinden gelir.
enum ActType: String, Codable, CaseIterable, Identifiable {
    case yuruyus, kosu, tirmanis, bisiklet, motor, arac
    var id: String { rawValue }

    /// Spor: kalori, halka, Sağlık'a yazma, otomatik duraklat var
    static var sport: [ActType] { [.yuruyus, .kosu, .tirmanis, .bisiklet] }
    /// Sürüş: bunların hiçbiri yok
    static var drive: [ActType] { [.motor, .arac] }

    /// Çekirdek paketteki tür kuralları (kalori, halka, Sağlık, otomatik duraklat burada karar verilir)
    var kind: ActivityKind {
        switch self { case .yuruyus: return .walk; case .kosu: return .run; case .tirmanis: return .hike
                      case .bisiklet: return .bike; case .motor: return .motorcycle; case .arac: return .car }
    }
    var name: String { ["yuruyus": L("Yürüyüş"), "kosu": L("Koşu"), "tirmanis": L("Tırmanış"), "bisiklet": L("Bisiklet"), "motor": L("Motor"), "arac": L("Araç")][rawValue]! }
    var icon: String { ["yuruyus": "figure.walk", "kosu": "figure.run", "tirmanis": "figure.hiking", "bisiklet": "bicycle", "motor": "motorcycle", "arac": "car.fill"][rawValue]! }
    /// Makul üst hız (m/s): GPS sıçramalarını "en iyi tempo"dan ayıklar
    var maxPlausible: Double { kind.maxPlausibleSpeed }
    var pace: Bool { kind.showsPace }
    /// bunun altı "duruyor" (otomatik duraklatma), m/s
    var stopSpeed: Double { kind.stopSpeed }
    /// bu pencerede (sn) bu kadar metreden az yer değiştirdiyse gerçekten duruyor demektir
    var stillWindow: Double { ["yuruyus": 14, "kosu": 10, "tirmanis": 14, "bisiklet": 8, "motor": 8, "arac": 8][rawValue]! }
    var stillDist: Double { ["yuruyus": 5, "kosu": 5, "tirmanis": 5, "bisiklet": 7, "motor": 10, "arac": 10][rawValue]! }
    var clType: CLActivityType {
        switch self {
        case .yuruyus, .kosu, .tirmanis: return .fitness
        case .bisiklet: return .otherNavigation
        case .motor, .arac: return .automotiveNavigation
        }
    }
    func title(_ d: Date) -> String {
        let h = Calendar.current.component(.hour, from: d)
        let part = h < 5 ? L("Gece") : h < 11 ? L("Sabah") : h < 14 ? L("Öğle") : h < 18 ? L("Öğleden sonra") : h < 22 ? L("Akşam") : L("Gece")
        if AppLang.isEnglish {
            let e = ["yuruyus": "walk", "kosu": "run", "tirmanis": "hike", "bisiklet": "ride", "motor": "ride", "arac": "drive"][rawValue]!
            return "\(part) \(e)"
        }
        let w = ["yuruyus": "yürüyüşü", "kosu": "koşusu", "tirmanis": "tırmanışı", "bisiklet": "bisiklet turu", "motor": "sürüşü", "arac": "yolculuğu"][rawValue]!
        return "\(part) \(w)"
    }
}

struct Activity: Codable, Identifiable, Hashable {
    var id: String
    var type: ActType
    var start: Date
    var end: Date?
    var distance: Double = 0     // m
    var moving: Double = 0       // sn
    var gain: Double = 0         // m
    var maxSpeed: Double = 0     // m/s
    var weakPct: Double? = nil   // GPS doğruluğu zayıf noktaların oranı (0–1)
    var baro: Bool? = nil        // yükseliş barometreden mi
    var cutReason: String? = nil // "vehicle" (araca binilen noktada) / "idle" (hareketsiz kalınan noktada) kesildiyse
    var preview: [[Double]]? = nil   // rota küçük resmi için seyreltilmiş [enlem, boylam]
    var manual: Bool? = nil          // elle girilen aktivite: rota yok, Apple Sağlık'a yazılmaz
    var kcalManual: Double? = nil    // elle girilen kalori (yoksa formülle hesaplanır)
    var gpxName: String { "Aktivite_\(Self.nameFmt.string(from: start)).gpx" }
    private static let nameFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HH-mm"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
}

struct TrackPoint: Codable {
    var t: Double; var la: Double; var lo: Double
    var al: Double?; var ha: Double; var sp: Double?
}

/// Kilometre / mil seçimi (Ayarlar > Birimler). Veriler hep metre ve m/sn saklanır, yalnızca gösterim değişir.
enum Units {
    static var imperial: Bool { UserDefaults.standard.string(forKey: "units") == "imperial" }
    static var distUnit: String { imperial ? "mi" : "km" }
    static var speedUnit: String { imperial ? "mph" : "km/h" }
    static var paceUnit: String { imperial ? "/mi" : "/km" }
    static var elevUnit: String { imperial ? "ft" : "m" }
    static var distDiv: Double { imperial ? 1609.344 : 1000 }
    static func speed(_ ms: Double) -> Double { imperial ? ms * 2.236936 : ms * 3.6 }
    static func elev(_ m: Double) -> Double { imperial ? m * 3.28084 : m }
}

enum Fmt {
    static func dur(_ s: Double) -> String {
        let s = max(0, Int(s.rounded())), h = s / 3600, m = s / 60 % 60, x = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, x) : String(format: "%d:%02d", m, x)
    }
    static func pace(_ v: Double) -> String {
        guard v > 0.3 else { return "—" }
        let s = Int((Units.distDiv / v).rounded()); return String(format: "%d:%02d", s / 60, s % 60)
    }
    static func km(_ m: Double) -> String { AppLang.dec(String(format: "%.2f", m / Units.distDiv)) }
    static func num(_ v: Double, _ d: Int = 0) -> String { AppLang.dec(String(format: "%.\(d)f", v)) }
}

/// Aktivite kaydı: arka planda GPS, otomatik duraklatma, kilometre başına sesli bildirim
final class ActivityRecorder: NSObject, ObservableObject, CLLocationManagerDelegate, AVSpeechSynthesizerDelegate, UNUserNotificationCenterDelegate {
    enum State { case idle, running, paused }
    @Published var state: State = .idle
    @Published var type: ActType = ActType(rawValue: UserDefaults.standard.string(forKey: "actType") ?? "") ?? .kosu {
        didSet {
            UserDefaults.standard.set(type.rawValue, forKey: "actType")
            if oldValue != type { autoPause = Self.autoPauseSetting(type) }
        }
    }
    /// Otomatik duraklatma türe göre saklanır; yürüyüşte varsayılan kapalı (yavaş yürüyüşü durmuş sanmasın)
    @Published var autoPause: Bool = ActivityRecorder.autoPauseSetting(ActType(rawValue: UserDefaults.standard.string(forKey: "actType") ?? "") ?? .kosu) {
        didSet { UserDefaults.standard.set(autoPause, forKey: "autoPause2_" + type.rawValue) }
    }
    static func autoPauseSetting(_ t: ActType) -> Bool {
        guard t.kind.supportsAutoPause else { return false }
        return UserDefaults.standard.object(forKey: "autoPause2_" + t.rawValue) as? Bool ?? t.kind.autoPauseDefault
    }
    @Published var voiceEvery: Int = max(1, UserDefaults.standard.integer(forKey: "voiceEvery")) { didSet { UserDefaults.standard.set(voiceEvery, forKey: "voiceEvery") } }
    @Published var voice = UserDefaults.standard.object(forKey: "voice") as? Bool ?? true { didSet { UserDefaults.standard.set(voice, forKey: "voice") } }
    @Published var autoPaused = false
    @Published var current: Activity?
    @Published var moving: Double = 0
    @Published var speed: Double?          // m/s (anlık, yumuşatılmış)
    @Published var accuracy: Double?
    @Published var activities: [Activity] = []
    @Published var route: [CLLocationCoordinate2D] = []
    @Published var lastNote: String?
    @Published var autoEnded = 0                      // otomatik bitince artar: kayıt ekranı kapansın
    /// Otomatik bitince çağrılır (ör. Sağlık'a kaydetmek için)
    var onAutoFinish: ((Activity) -> Void)?
    private var vguard = VehicleGuard(kind: .run)
    private var idle = IdleTracker()
    private var vehicleCut: Double?, vehicleAskedAt: Date?, snoozeUntil = Date.distantPast
    private var idleAsked = false
    private var promptKind: String?                   // "vehicle" | "idle" | nil
    private weak var promptAlert: UIAlertController?
    private let altimeter = CMAltimeter()
    private var baroGain = GainAccumulator(threshold: 1.0)
    private var baroRecent: [Double] = []

    private let lm = CLLocationManager()
    private var handle: FileHandle?
    private var lastGood: CLLocation?
    private var engine = DistanceEngine(kind: .run)
    private var recent: [CLLocation] = []
    private var lastTick = Date()
    private var timer: Timer?
    private var nextKm = 1
    private var kmMoving: Double = 0
    private var unitLen = 1000.0          // sesli bildirim aralığı: km ya da mil (kayıt başında seçili birim)
    private let synth = AVSpeechSynthesizer()

    static let dir: URL = {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Aktiviteler", isDirectory: true)   // klasör adı dile bağlı olmamalı: yoksa dil değişince kayıtlar kaybolmuş görünür
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        // 1.8.3'te İngilizce telefonda kayıtlar "Activities" klasörüne yazılmış olabilir: ana klasöre taşı
        let old = d.deletingLastPathComponent().appendingPathComponent("Activities", isDirectory: true)
        if let files = try? FileManager.default.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) {
            for f in files {
                let dst = d.appendingPathComponent(f.lastPathComponent)
                if !FileManager.default.fileExists(atPath: dst.path) { try? FileManager.default.moveItem(at: f, to: dst) }
            }
            try? FileManager.default.removeItem(at: old)
        }
        return d
    }()

    override init() {
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyBest
        lm.distanceFilter = kCLDistanceFilterNone
        lm.pausesLocationUpdatesAutomatically = false
        synth.delegate = self
        load()
        recover()
        UNUserNotificationCenter.current().delegate = self
        registerCategories()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.presentPendingPrompt() }
    }

    /// Bildirim düğme metinleri dile göre; her kayıt başında yeniden kaydedilir
    private func registerCategories() {
        func cat(_ id: String, _ yes: String, _ no: String) -> UNNotificationCategory {
            UNNotificationCategory(identifier: id, actions: [
                UNNotificationAction(identifier: "keep", title: yes, options: []),
                UNNotificationAction(identifier: "end", title: no, options: [])], intentIdentifiers: [], options: [])
        }
        UNUserNotificationCenter.current().setNotificationCategories([cat("vehicle", L("Devam ediyor"), L("Araca bindim, bitir")), cat("idle", L("Kayda devam"), L("Bitir"))])
    }

    // MARK: Sinyal önizleme
    func preview() {
        if lm.authorizationStatus == .notDetermined { lm.requestWhenInUseAuthorization() }
        lm.startUpdatingLocation()
    }
    func stopPreview() { if state == .idle { lm.stopUpdatingLocation() } }

    // MARK: Kayıt
    func start() {
        guard state == .idle else { return }
        if lm.authorizationStatus == .notDetermined { lm.requestWhenInUseAuthorization() }
        let a = Activity(id: UUID().uuidString, type: type, start: Date())
        FileManager.default.createFile(atPath: pointsURL(a.id).path, contents: nil)
        handle = try? FileHandle(forWritingTo: pointsURL(a.id))
        engine = DistanceEngine(kind: type.kind)
        current = a; moving = 0; nextKm = 1; kmMoving = 0; unitLen = Units.distDiv; route = []; lastGood = nil; autoPaused = false; stillCount = 0; moveCount = 0
        vguard = VehicleGuard(kind: type.kind); idle = IdleTracker(); vehicleCut = nil; vehicleAskedAt = nil
        snoozeUntil = .distantPast; idleAsked = false; promptKind = nil
        registerCategories()
        if !QA.has("-qaStore") { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        saveMeta(a)
        lm.activityType = type.clType
        lm.allowsBackgroundLocationUpdates = true
        lm.showsBackgroundLocationIndicator = true
        lm.startUpdatingLocation()
        state = .running; lastTick = Date()
        baroGain = GainAccumulator(threshold: 1.0); baroRecent = []
        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] d, _ in
                guard let self, let m = d?.relativeAltitude.doubleValue, self.state == .running else { return }
                self.baroRecent.append(m); if self.baroRecent.count > 5 { self.baroRecent.removeFirst() }
                self.baroGain.add(self.baroRecent.reduce(0, +) / Double(self.baroRecent.count))   // 5 örnek ortalaması: gürültüyü azaltır
            }
        }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)   // kaydırma/dokunma sırasında da akar
        timer = t
        say(LF("%@ başladı", type.name))
    }
    func pause() { guard state == .running else { return }; tick(); engine.breakSegment(); state = .paused; say(L("Duraklatıldı")) }
    func resume() { guard state == .paused else { return }; lastTick = Date(); idle.restart(at: Date().timeIntervalSince1970); vguard.reset(); lastGood = nil; engine.breakSegment(); state = .running; say(L("Devam")) }

    /// Bitir: GPX yaz, geçmişe ekle. Çok kısa kayıtları atar.
    @discardableResult
    func finish(trimTo cut: Date? = nil, reason: String? = nil) -> Activity? {
        guard var a = current else { return nil }
        tick()
        clearPrompt()
        timer?.invalidate(); timer = nil
        try? handle?.close(); handle = nil
        altimeter.stopRelativeAltitudeUpdates()
        lm.allowsBackgroundLocationUpdates = false
        lm.stopUpdatingLocation()
        state = .idle; current = nil; autoPaused = false
        var pts = readPoints(a.id)
        var trimmed = false
        if let cut {
            // Araca binilen / hareketsiz kalınan noktadan sonrası atılır; mesafe ve süre kalan noktalardan yeniden hesaplanır
            let kept = pts.filter { $0.t <= cut.timeIntervalSince1970 }
            if kept.count < pts.count {
                pts = kept; trimmed = true
                var eng = DistanceEngine(kind: a.type.kind)
                for p in pts { eng.add(Fix(t: p.t, lat: p.la, lon: p.lo, hAcc: p.ha, speed: p.sp ?? -1)) }
                a.distance = eng.distance; a.maxSpeed = eng.maxSpeed
                moving = min(moving, max(0, cut.timeIntervalSince(a.start)))
                var data = Data()
                for p in pts { if let d = try? JSONEncoder().encode(p) { data.append(d); data.append(0x0A) } }
                try? data.write(to: pointsURL(a.id))
                a.cutReason = reason
            }
        }
        guard pts.count >= 2, !Validity.isTooShort(distance: a.distance, movingTime: moving) else {
            delete(a); lastNote = L("Kayıt çok kısaydı (20 m'den az ya da 15 sn'den kısa hareket), bu yüzden kaydedilmedi."); return nil
        }
        a.end = Date(timeIntervalSince1970: pts.last!.t)
        a.moving = moving
        if baroGain.count >= 10, !trimmed { a.gain = baroGain.gain; a.baro = true } else { a.gain = Self.gain(pts) }
        a.weakPct = Double(pts.filter { $0.ha > 30 }.count) / Double(pts.count)
        a.preview = Self.thumb(pts)
        saveMeta(a); writeGPX(a, pts)
        activities.insert(a, at: 0)
        return a
    }
    func discard() {
        guard let a = current else { return }
        clearPrompt()
        timer?.invalidate(); timer = nil
        try? handle?.close(); handle = nil
        altimeter.stopRelativeAltitudeUpdates()
        lm.allowsBackgroundLocationUpdates = false; lm.stopUpdatingLocation()
        state = .idle; current = nil
        delete(a)
    }
    /// Tür düzeltme: kalori yeni türe göre yeniden hesaplanır, GPX etiketi güncellenir
    func setType(_ id: String, to t: ActType) {
        guard let i = activities.firstIndex(where: { $0.id == id }) else { return }
        activities[i].type = t
        saveMeta(activities[i]); writeGPX(activities[i], readPoints(id))
    }
    /// Elle girilen aktivite (koşu bandı, saat verisi, kayıt unutulan antrenman). Rotası yoktur ve Sağlık'a yazılmaz.
    @discardableResult
    func saveManual(id: String? = nil, type: ActType, start: Date, duration: Double, distance: Double, kcal: Double?) -> Activity {
        var a = Activity(id: id ?? UUID().uuidString, type: type, start: start)
        a.end = start.addingTimeInterval(duration)
        a.distance = distance; a.moving = duration; a.maxSpeed = distance / max(duration, 1)
        a.manual = true; a.kcalManual = kcal
        saveMeta(a)
        if let i = activities.firstIndex(where: { $0.id == a.id }) { activities[i] = a } else { activities.append(a) }
        activities.sort { $0.start > $1.start }
        return a
    }
    /// Yalnızca simülatör denetimi (-qaSeed): Kadıköy'de 2,4 km'lik örnek GPS yürüyüşü (yokuş, kısa durak, gürültü)
    func qaSeedWalk(start: Date) -> Activity {
        var a = Activity(id: "qa-walk", type: .yuruyus, start: start)
        var pts: [TrackPoint] = [], la = 40.9905, lo = 29.0255, t = start.timeIntervalSince1970, alt = 12.0, moving = 0.0
        var rng = SystemRandomNumberGenerator()
        for i in 0..<1900 {
            let stop = (700..<760).contains(i)                         // 1 dk bekleme (ışık)
            let v = stop ? 0.05 : 1.25 + 0.2 * sin(Double(i) / 90)
            let heading = Double(i) / 600 * .pi / 3
            la += v * cos(heading) / 111_195; lo += v * sin(heading) / (111_195 * cos(la * .pi / 180))
            alt += (i < 900 ? 0.03 : -0.012) + Double.random(in: -0.3...0.3, using: &rng)
            t += i == 1200 ? 150 : 1; if !stop { moving += 1 }   // 1200. saniyede 2,5 dk duraklatma
            pts.append(TrackPoint(t: t, la: la + Double.random(in: -0.00002...0.00002, using: &rng), lo: lo, al: alt, ha: 6, sp: v))
        }
        let body = pts.compactMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
        try? body.write(to: pointsURL(a.id), atomically: true, encoding: .utf8)
        a.end = Date(timeIntervalSince1970: t); a.moving = moving + 20   // gerçek kayıtta olduğu gibi yavaş anlar da süreye girer
        a.distance = 2395; a.maxSpeed = 2.6; a.gain = Self.gain(pts)
        saveMeta(a)
        activities.append(a); activities.sort { $0.start > $1.start }
        return a
    }

    /// Yalnızca simülatör mağaza görselleri (-qaStore): verilen konumda gerçekçi GPS rotası
    func qaSeedRoute(id: String, type: ActType, start: Date, lat0: Double, lon0: Double, secs: Int, speed: Double, heading: Double, bend: Double, period: Double, climb: Double) {
        var a = Activity(id: id, type: type, start: start)
        var pts: [TrackPoint] = [], la = lat0, lo = lon0, t = start.timeIntervalSince1970, dist = 0.0, vmax = 0.0
        var rng = SystemRandomNumberGenerator()
        for i in 0..<secs {
            let x = Double(i)
            let v = speed * (1 + 0.12 * sin(x / 80) + 0.05 * sin(x / 23))
            let h = heading + bend * sin(x / period) + x / Double(secs) * 0.8
            la += v * cos(h) / 111_195; lo += v * sin(h) / (111_195 * cos(la * .pi / 180))
            let alt = 18 + climb * sin(.pi * x / Double(secs)) + 2.5 * sin(x / 40) + Double.random(in: -0.3...0.3, using: &rng)
            t += 1; dist += v; vmax = max(vmax, v)
            pts.append(TrackPoint(t: t, la: la, lo: lo, al: alt, ha: 5, sp: v))
        }
        let body = pts.compactMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
        try? body.write(to: pointsURL(a.id), atomically: true, encoding: .utf8)
        a.end = Date(timeIntervalSince1970: t); a.moving = Double(secs)
        a.distance = dist; a.maxSpeed = vmax * 1.2; a.gain = Self.gain(pts)
        saveMeta(a)
        activities.append(a); activities.sort { $0.start > $1.start }
    }

    func delete(_ a: Activity) {
        for u in [pointsURL(a.id), metaURL(a.id), gpxURL(a)] { try? FileManager.default.removeItem(at: u) }
        activities.removeAll { $0.id == a.id }
    }

    private func tick() {
        // Süre sayacı: GPS'ten bağımsız, her saniye akar. Duraklatılmış / otomatik duraklamış süre sayılmaz.
        let now = Date(), dt = now.timeIntervalSince(lastTick); lastTick = now
        if state == .running, !(autoPause && autoPaused) { moving += max(dt, 0) }
        guard state == .running else { return }
        // Araç hızı sorusu cevaplanmazsa 3 dk sonra araca binilen noktada bitir
        if let cut = vehicleCut, let asked = vehicleAskedAt, now.timeIntervalSince(asked) >= 180 {
            autoFinish(cut: Date(timeIntervalSince1970: cut), reason: "vehicle"); return
        }
        // Unutulan kayıt: uyar, cevap gelmezse son hareket anında bitir
        let idleFor = idle.idleSeconds(now: now.timeIntervalSince1970)
        if idleFor >= type.kind.idleFinishAfter, let t = idle.anchorTime {
            autoFinish(cut: Date(timeIntervalSince1970: t), reason: "idle"); return
        }
        if !idleAsked, promptKind == nil, idleFor >= type.kind.idleNotifyAfter { idleAsked = true; askIdle(minutes: Int(idleFor / 60)) }
    }

    // MARK: Araç hızı ve unutulan kayıt: sor, cevap gelmezse kes ve bitir
    private func askVehicle(since t: Double) {
        guard promptKind == nil else { vguard.reset(); return }   // başka soru açıkken tespit yeniden silahlanır
        vehicleCut = t; vehicleAskedAt = Date()
        ask("vehicle", title: L("Araç hızında gidiyorsun"),
            message: L("Hızın araç hızına çıktı. Aktivite devam ediyor mu, yoksa araca mı bindin?"),
            yes: L("Devam ediyor"), no: L("Araca bindim, bitir"))
    }
    private func askIdle(minutes: Int) {
        ask("idle", title: L("Kayıt hâlâ açık"),
            message: LF("%d dakikadır yerinde duruyorsun. Kaydı bitirelim mi?", minutes),
            yes: L("Kayda devam"), no: L("Bitir"))
    }
    private func ask(_ kind: String, title: String, message: String, yes: String, no: String) {
        promptKind = kind
        let c = UNMutableNotificationContent()
        c.title = title; c.body = message; c.sound = .default; c.categoryIdentifier = kind
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "krova-" + kind, content: c, trigger: nil))
        if UIApplication.shared.applicationState == .active { presentPrompt() }
    }
    /// Uygulama öne gelince bekleyen soruyu göster
    private func presentPendingPrompt() { if promptKind != nil, promptAlert == nil { presentPrompt() } }
    private func presentPrompt() {
        guard let kind = promptKind, state == .running else { return }
        let vehicle = kind == "vehicle"
        let a = UIAlertController(title: vehicle ? L("Araç hızında gidiyorsun") : L("Kayıt hâlâ açık"),
                                  message: vehicle ? L("Hızın araç hızına çıktı. Aktivite devam ediyor mu, yoksa araca mı bindin?")
                                                   : LF("%d dakikadır yerinde duruyorsun. Kaydı bitirelim mi?", Int(idle.idleSeconds(now: Date().timeIntervalSince1970) / 60)),
                                  preferredStyle: .alert)
        a.addAction(UIAlertAction(title: vehicle ? L("Devam ediyor") : L("Kayda devam"), style: .default) { [weak self] _ in self?.answer(keep: true) })
        a.addAction(UIAlertAction(title: vehicle ? L("Araca bindim, bitir") : L("Bitir"), style: .destructive) { [weak self] _ in self?.answer(keep: false) })
        guard var vc = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow })?.rootViewController else { return }
        while let p = vc.presentedViewController { if p is UIAlertController { return }; vc = p }
        promptAlert = a
        vc.present(a, animated: true)
    }
    private func answer(keep: Bool) {
        guard let kind = promptKind else { return }
        if keep {
            if kind == "vehicle" { vehicleCut = nil; vehicleAskedAt = nil; snoozeUntil = Date().addingTimeInterval(600); vguard.reset() }
            else { idle.restart(at: Date().timeIntervalSince1970); idleAsked = false }
            clearPrompt()
        } else if kind == "vehicle", let cut = vehicleCut {
            autoFinish(cut: Date(timeIntervalSince1970: cut), reason: "vehicle")
        } else if let t = idle.anchorTime {
            autoFinish(cut: Date(timeIntervalSince1970: t), reason: "idle")
        } else { clearPrompt() }
    }
    private func clearPrompt() {
        promptKind = nil
        promptAlert?.dismiss(animated: true); promptAlert = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["krova-vehicle", "krova-idle"])
    }
    private func autoFinish(cut: Date, reason: String) {
        guard state != .idle else { return }
        let a = finish(trimTo: cut, reason: reason)
        autoEnded += 1
        guard let a else { return }
        onAutoFinish?(a)
        let c = UNMutableNotificationContent()
        c.title = L("Aktivite kaydedildi")
        c.body = reason == "vehicle" ? L("Araca binilen noktada kesildi.") : L("Hareketsiz kalınan noktada kesildi.")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "krova-done", content: c, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler h: @escaping (UNNotificationPresentationOptions) -> Void) {
        h(UIApplication.shared.applicationState == .active ? [] : [.banner, .sound])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler h: @escaping () -> Void) {
        let id = response.actionIdentifier
        DispatchQueue.main.async { [weak self] in
            if id == "keep" { self?.answer(keep: true) } else if id == "end" { self?.answer(keep: false) }
            h()
        }
    }

    // MARK: Konum
    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        for l in locs where l.horizontalAccuracy >= 0 { add(l) }
    }
    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}

    private var stillCount = 0, moveCount = 0

    private func add(_ l: CLLocation) {
        accuracy = l.horizontalAccuracy
        recent.append(l); recent.removeAll { l.timestamp.timeIntervalSince($0.timestamp) > 16 }
        var v: Double? = l.speed >= 0 ? l.speed : nil
        if v == nil, let a = recent.first, a !== l {
            let dt = l.timestamp.timeIntervalSince(a.timestamp)
            if dt >= 2 { v = l.distance(from: a) / dt }
        }
        if l.horizontalAccuracy > 50 { v = nil }
        speed = v.map { $0 < type.stopSpeed ? 0 : $0 }

        guard var a = current, let h = handle else { return }
        if state == .running, l.horizontalAccuracy <= 30 {
            idle.add(Fix(t: l.timestamp.timeIntervalSince1970, lat: l.coordinate.latitude, lon: l.coordinate.longitude, hAcc: l.horizontalAccuracy, speed: l.speed))
            if vehicleCut == nil, Date() >= snoozeUntil, l.speed >= 0, let t = vguard.add(t: l.timestamp.timeIntervalSince1970, speed: l.speed) { askVehicle(since: t) }
        }
        // Otomatik duraklatma: yalnızca birkaç saniyedir iyi sinyal VE gerçekten yer değiştirmiyorsa
        if !autoPause { autoPaused = false; stillCount = 0; moveCount = 0 }
        else if state == .running, l.horizontalAccuracy <= 30 {
            let win = type.stillWindow
            let old = recent.first { l.timestamp.timeIntervalSince($0.timestamp) <= win && $0.horizontalAccuracy <= 30 }
            if let o = old, l.timestamp.timeIntervalSince(o.timestamp) >= win * 0.8 {
                let net = l.distance(from: o)
                let fast = recent.contains { l.timestamp.timeIntervalSince($0.timestamp) <= win && $0.speed > type.stopSpeed * 1.6 }
                if net < type.stillDist && !fast { stillCount += 1 } else { stillCount = 0 }
            }
            if let x = v, x >= type.stopSpeed * 1.6 { moveCount += 1 } else { moveCount = 0 }
            if !autoPaused, stillCount >= 3 { autoPaused = true; moveCount = 0; engine.breakSegment() }
            if autoPaused, moveCount >= 2 { autoPaused = false; stillCount = 0; lastGood = l; engine.breakSegment() }
        }

        let row = TrackPoint(t: l.timestamp.timeIntervalSince1970, la: l.coordinate.latitude, lo: l.coordinate.longitude,
                             al: l.verticalAccuracy >= 0 ? l.altitude : nil, ha: l.horizontalAccuracy, sp: l.speed >= 0 ? l.speed : nil)
        let recording = state == .running && !(autoPause && autoPaused)
        if recording, let d = try? JSONEncoder().encode(row) { h.write(d); h.write(Data([0x0A])) }
        guard recording else { return }
        let fix = Fix(t: l.timestamp.timeIntervalSince1970, lat: l.coordinate.latitude, lon: l.coordinate.longitude, hAcc: l.horizontalAccuracy, speed: l.speed)
        engine.add(fix)
        a.distance = engine.distance; a.maxSpeed = engine.maxSpeed
        if l.horizontalAccuracy <= 30, route.last.map({ CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: l) >= 3 }) ?? true { route.append(l.coordinate) }
        current = a
        if a.distance >= Double(nextKm) * unitLen {
            let ev = max(1, voiceEvery)
            if nextKm % ev == 0 {
                let seg = moving - kmMoving; kmMoving = moving
                announce(n: nextKm, every: ev, seg: seg, a: a)
            }
            nextKm += 1
            saveMeta(a)
        }
    }

    /// Rota küçük resmi için en fazla ~80 nokta
    static func thumb(_ pts: [TrackPoint]) -> [[Double]] {
        let g = pts.filter { $0.ha <= 30 }
        guard g.count > 1 else { return [] }
        let step = max(1, g.count / 80)
        var out = stride(from: 0, to: g.count, by: step).map { [g[$0].la, g[$0].lo] }
        if let l = g.last { out.append([l.la, l.lo]) }
        return out
    }

    // MARK: Ses
    /// n: kaçıncı km/mil, every: kaç birimde bir söylendiği, seg: son aralığın hareket süresi (sn).
    /// Tempolu türlerde aralığın birim başına süresi; hızlı türlerde (bisiklet, motor) son aralığın hızı ve kaydın toplam ortalaması.
    private func announce(n: Int, every ev: Int, seg: Double, a: Activity) {
        let mi = unitLen > 1500, en = AppLang.isEnglish
        let toUnitH = mi ? 2.236936 : 3.6                               // m/s → mph ya da km/h
        let lastV = Int((Double(ev) * unitLen / max(1, seg) * toUnitH).rounded())
        let avgV = Int((a.distance / max(1, moving) * toUnitH).rounded())
        let per = Int((seg / Double(ev)).rounded())                     // birim başına sn
        let msg: String
        if en {
            let u = mi ? (n == 1 ? "mile" : "miles") : (n == 1 ? "kilometer" : "kilometers"), u1 = mi ? "mile" : "kilometer"
            let last = ev == 1 ? "Last \(u1)" : "Last \(ev) \(mi ? "miles" : "kilometers")"
            msg = type.pace
                ? "\(n) \(u). \(last): \(per / 60) minutes \(per % 60) seconds\(ev == 1 ? "" : " per \(u1)")."
                : "\(n) \(u). \(last) at \(lastV), average \(avgV) \(mi ? "miles" : "kilometers") per hour."
        } else {
            let u = mi ? "mil" : "kilometre"
            let lastT = ev == 1 ? (mi ? "Son milde" : "Son kilometrede") : "Son \(ev) \(u)de"
            msg = type.pace
                ? "\(n) \(u). \(ev == 1 ? (mi ? "Bu mil" : "Bu kilometre") : "Son \(ev) \(u)de \(u) başına") \(per / 60) dakika \(per % 60) saniye."
                : "\(n) \(u). \(lastT) saatte \(lastV), ortalama saatte \(avgV) \(u)."
        }
        say(msg, english: en)
    }
    private func say(_ s: String, english: Bool = AppLang.isEnglish) {
        guard voice else { return }
        let ses = AVAudioSession.sharedInstance()
        try? ses.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? ses.setActive(true)
        let u = AVSpeechUtterance(string: s)
        u.voice = AVSpeechSynthesisVoice(language: english ? "en-GB" : "tr-TR")
        synth.speak(u)
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        if !s.isSpeaking { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    // MARK: Dosyalar
    func pointsURL(_ id: String) -> URL { Self.dir.appendingPathComponent("\(id).jsonl") }
    private func metaURL(_ id: String) -> URL { Self.dir.appendingPathComponent("\(id).json") }
    func gpxURL(_ a: Activity) -> URL { Self.dir.appendingPathComponent(a.gpxName) }

    func readPoints(_ id: String) -> [TrackPoint] {
        guard let s = try? String(contentsOf: pointsURL(id), encoding: .utf8) else { return [] }
        let d = JSONDecoder()
        return s.split(separator: "\n").compactMap { try? d.decode(TrackPoint.self, from: Data($0.utf8)) }
    }
    private func saveMeta(_ a: Activity) {
        let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970
        try? e.encode(a).write(to: metaURL(a.id), options: .atomic)
    }
    private func decodeAll() -> [Activity] {
        let d = JSONDecoder(); d.dateDecodingStrategy = .millisecondsSince1970
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { try? d.decode(Activity.self, from: Data(contentsOf: $0)) }
    }
    private func load() { activities = decodeAll().filter { $0.end != nil }.sorted { $0.start > $1.start } }
    /// Uygulama kayıt sırasında kapandıysa: yarım aktiviteyi tamamla
    private func recover() {
        for var a in decodeAll() where a.end == nil {
            let pts = readPoints(a.id)
            guard pts.count >= 2 else { delete(a); continue }
            a.end = Date(timeIntervalSince1970: pts.last!.t)
            var dist = 0.0, mv = 0.0
            for i in 1..<pts.count {
                let p = pts[i - 1], q = pts[i], dt = q.t - p.t
                let d = CLLocation(latitude: p.la, longitude: p.lo).distance(from: CLLocation(latitude: q.la, longitude: q.lo))
                if dt < 30, d / max(dt, 0.1) >= a.type.stopSpeed, q.ha <= 30 { dist += d; mv += dt }
            }
            a.distance = dist; a.moving = mv; a.gain = Self.gain(pts); a.preview = Self.thumb(pts)
            saveMeta(a); writeGPX(a, pts); activities.insert(a, at: 0)
        }
        activities.sort { $0.start > $1.start }
    }

    static func gain(_ pts: [TrackPoint]) -> Double {
        let e = pts.compactMap { $0.al }; guard e.count > 10 else { return 0 }
        var sm: [Double] = [], g = 0.0
        for i in e.indices { let a = max(0, i - 5), b = min(e.count - 1, i + 5); sm.append(e[a...b].reduce(0, +) / Double(b - a + 1)) }
        var ref = sm[0]
        for x in sm { if x - ref >= 2 { g += x - ref; ref = x } else if ref - x >= 2 { ref = x } }
        return g
    }

    func gpxText(_ a: Activity) -> String {
        if a.manual == true { return manualGPX(a) }
        if let s = try? String(contentsOf: gpxURL(a), encoding: .utf8) { return s }
        return makeGPX(a, readPoints(a.id))
    }
    /// Elle girilen aktivitede rota yoktur; fotoğraf/video editörü yalnızca zaman aralığını bu iki noktalık iz üzerinden alır.
    private func manualGPX(_ a: Activity) -> String {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let end = a.end ?? a.start.addingTimeInterval(a.moving)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="TelemetriGo iOS Aktivite" xmlns="http://www.topografix.com/GPX/1/1">
        <metadata><name>\(a.type.title(a.start))</name><time>\(iso.string(from: a.start))</time></metadata>
        <trk><name>\(a.type.title(a.start))</name><type>\(a.type.rawValue)</type><trkseg>
        <trkpt lat="41.0" lon="29.0"><time>\(iso.string(from: a.start))</time></trkpt>
        <trkpt lat="41.01" lon="29.0"><time>\(iso.string(from: end))</time></trkpt>
        </trkseg></trk></gpx>
        """
    }
    private func writeGPX(_ a: Activity, _ pts: [TrackPoint]) {
        try? makeGPX(a, pts).write(to: gpxURL(a), atomically: true, encoding: .utf8)
    }
    private func makeGPX(_ a: Activity, _ pts: [TrackPoint]) -> String {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var s = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="TelemetriGo iOS Aktivite" xmlns="http://www.topografix.com/GPX/1/1" xmlns:tg="https://rahimov0.github.io/-telemetrigo-/gpx/1">
        <metadata><name>\(a.type.title(a.start))</name><time>\(iso.string(from: a.start))</time></metadata>
        <trk><name>\(a.type.title(a.start))</name><type>\(a.type.rawValue)</type><trkseg>

        """
        for p in pts {
            s += "<trkpt lat=\"\(p.la)\" lon=\"\(p.lo)\">"
            if let al = p.al { s += "<ele>\(String(format: "%.1f", al))</ele>" }
            s += "<time>\(iso.string(from: Date(timeIntervalSince1970: p.t)))</time><extensions>"
            if let sp = p.sp { s += "<tg:speed>\(String(format: "%.2f", sp))</tg:speed>" }
            s += "<tg:hacc>\(String(format: "%.1f", p.ha))</tg:hacc></extensions></trkpt>\n"
        }
        return s + "</trkseg></trk></gpx>\n"
    }
}
