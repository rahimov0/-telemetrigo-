import Foundation

/// Hedef ölçüsü. Değerler hep SI saklanır: mesafe m, süre sn, yükseliş m, kalori kcal, sayı adet.
public enum GoalMetric: String, Codable, CaseIterable, Sendable { case distance, time, count, elevation, calories }
public enum GoalPeriod: String, Codable, CaseIterable, Sendable { case day, week, month, year }

/// Hedef hesabı için bir aktivitenin özeti (arayüz katmanından bağımsız, test edilebilir)
public struct GoalActivity: Sendable, Equatable {
    public var start: Date
    public var kind: ActivityKind
    public var distance: Double
    public var moving: Double
    public var gain: Double
    public var kcal: Double?
    /// Kayıt başlatılmadan yapılan yürüyüş (Sağlık'tan): yalnızca mesafeye katkı verir, sayıya ve önerilere girmez
    public var fromHealth: Bool
    public init(start: Date, kind: ActivityKind, distance: Double, moving: Double, gain: Double = 0, kcal: Double? = nil, fromHealth: Bool = false) {
        self.start = start; self.kind = kind; self.distance = distance; self.moving = moving; self.gain = gain; self.kcal = kcal; self.fromHealth = fromHealth
    }
}

public struct Goal: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var metric: GoalMetric
    public var period: GoalPeriod
    public var target: Double
    public var group: ActivityGroup
    /// nil: gruptaki tüm türler; dolu: yalnızca o tür
    public var kind: ActivityKind?
    public init(id: String = UUID().uuidString, metric: GoalMetric, period: GoalPeriod, target: Double, group: ActivityGroup, kind: ActivityKind? = nil) {
        self.id = id; self.metric = metric; self.period = period; self.target = target; self.group = group; self.kind = kind
    }
    /// Aynı kapsam (ölçü + dönem + grup + tür): aynı hedef iki kez eklenmesin
    public func sameScope(as o: Goal) -> Bool { metric == o.metric && period == o.period && group == o.group && kind == o.kind }
}

/// Gidişat: dönemin geçen kısmına göre olması gereken ile karşılaştırma
public enum GoalPace: String, Sendable { case ahead, onTrack, behind }

public struct GoalProgress: Sendable, Equatable {
    public var value: Double
    public var target: Double
    /// 0...1 (çubuk dolumu)
    public var fraction: Double { target > 0 ? min(1, value / target) : 0 }
    /// Yüzde, 100'ü geçebilir
    public var percent: Int { target > 0 ? Int((value / target * 100).rounded(.down)) : 0 }
    public var done: Bool { target > 0 && value >= target }
    public var remaining: Double { max(0, target - value) }
    /// Dönemin bitmesine kalan gün (bugün dahil); geçmiş dönemde 0
    public var daysLeft: Int
    /// Geçmiş (bitmiş) dönem mi
    public var finished: Bool
    /// Şimdiye kadar olması gereken değer (doğrusal tempo); gün hedefinde ve geçmiş dönemde nil
    public var expected: Double?
    public var pace: GoalPace?
    /// Hedefe yetişmek için kalan günlerde günlük gereken miktar; tamam ya da bitmişse nil
    public var perDayNeeded: Double? { (done || finished || daysLeft <= 0) ? nil : remaining / Double(daysLeft) }
}

public enum GoalEngine {
    /// Haftalar pazartesi başlar (ISO 8601)
    public static var calendar: Calendar {
        var c = Calendar(identifier: .iso8601); c.timeZone = .current; return c
    }

    public static func interval(_ p: GoalPeriod, containing d: Date, calendar cal: Calendar = GoalEngine.calendar) -> DateInterval {
        let unit: Calendar.Component
        switch p { case .day: unit = .day; case .week: unit = .weekOfYear; case .month: unit = .month; case .year: unit = .year }
        return cal.dateInterval(of: unit, for: d) ?? DateInterval(start: cal.startOfDay(for: d), duration: 86_400)
    }

    public static func matches(_ g: Goal, _ a: GoalActivity) -> Bool {
        a.kind.group == g.group && (g.kind == nil || g.kind == a.kind)
    }

    public static func value(_ metric: GoalMetric, _ list: [GoalActivity]) -> Double {
        switch metric {
        case .distance: return list.reduce(0) { $0 + $1.distance }
        case .time: return list.reduce(0) { $0 + $1.moving }
        case .count: return Double(list.filter { !$0.fromHealth }.count)
        case .elevation: return list.reduce(0) { $0 + $1.gain }
        case .calories: return list.reduce(0) { $0 + ($1.kcal ?? 0) }
        }
    }

    /// Sağlık'taki günlük yürüme/koşma mesafesinden, kayıtlı yürüyüş/koşu/doğa yürüyüşü mesafesini düşüp kalan farkı
    /// "kayıtsız yürüyüş" olarak döndürür. Sağlık bu uygulamanın yazdığı kayıtları da içerdiği için günün büyüğü alınır, çift sayılmaz.
    public static func healthTopUp(acts: [GoalActivity], healthDaily: [Date: Double], calendar cal: Calendar = GoalEngine.calendar) -> [GoalActivity] {
        var out: [GoalActivity] = []
        for (day, meters) in healthDaily where meters > 0 {
            let start = cal.startOfDay(for: day)
            let recorded = acts.filter { !$0.fromHealth && $0.kind != .bike && $0.kind.group == .sport && cal.isDate($0.start, inSameDayAs: start) }
                .reduce(0) { $0 + $1.distance }
            let extra = meters - recorded
            if extra >= 50 {
                out.append(GoalActivity(start: start.addingTimeInterval(12 * 3600), kind: .walk, distance: extra, moving: 0, fromHealth: true))
            }
        }
        return out
    }

    /// `ref`: hangi dönemin gösterileceği (içinde bulunduğu dönem); `now`: şimdiki an (tempo ve kalan gün için)
    public static func progress(_ g: Goal, _ acts: [GoalActivity], ref: Date, now: Date = Date(), calendar cal: Calendar = GoalEngine.calendar) -> GoalProgress {
        let iv = interval(g.period, containing: ref, calendar: cal)
        let inPeriod = acts.filter { $0.start >= iv.start && $0.start < iv.end && matches(g, $0) }
        let v = value(g.metric, inPeriod)
        let finished = now >= iv.end
        let daysLeft = finished ? 0 : max(0, cal.dateComponents([.day], from: cal.startOfDay(for: now), to: iv.end).day ?? 0)
        var expected: Double?
        var pace: GoalPace?
        if !finished, g.period != .day, now > iv.start {
            let frac = min(1, max(0, now.timeIntervalSince(iv.start) / iv.duration))
            let e = g.target * frac
            expected = e
            if v < g.target, e > 0 {
                let r = v / e
                pace = r >= 1.05 ? .ahead : r >= 0.9 ? .onTrack : .behind
            }
        }
        return GoalProgress(value: v, target: g.target, daysLeft: daysLeft, finished: finished, expected: expected, pace: pace)
    }

    /// Önerilen hedef: son 4 tamamlanmış dönemin ortalamasının %10 üstü, düzgün bir sayıya yuvarlanır. Veri yoksa nil.
    /// Gün hedefinde son 28 günün hareketli günlerinin ortalaması kullanılır.
    public static func suggestion(metric: GoalMetric, period: GoalPeriod, group: ActivityGroup, kind: ActivityKind?,
                                  acts: [GoalActivity], now: Date = Date(), calendar cal: Calendar = GoalEngine.calendar) -> Double? {
        let probe = Goal(metric: metric, period: period, target: 1, group: group, kind: kind)
        let list = acts.filter { matches(probe, $0) && !$0.fromHealth }
        var avg: Double
        if period == .day {
            let from = cal.date(byAdding: .day, value: -28, to: cal.startOfDay(for: now)) ?? now
            let recent = list.filter { $0.start >= from && $0.start < cal.startOfDay(for: now) }
            var perDay: [Date: [GoalActivity]] = [:]
            for a in recent { perDay[cal.startOfDay(for: a.start), default: []].append(a) }
            let vals = perDay.values.map { value(metric, $0) }.filter { $0 > 0 }
            guard !vals.isEmpty else { return nil }
            avg = vals.reduce(0, +) / Double(vals.count)
        } else {
            let cur = interval(period, containing: now, calendar: cal)
            var vals: [Double] = []
            var anchor = cur.start
            for _ in 0..<4 {
                guard let prev = cal.date(byAdding: .second, value: -1, to: anchor) else { break }
                let iv = interval(period, containing: prev, calendar: cal)
                vals.append(value(metric, list.filter { $0.start >= iv.start && $0.start < iv.end }))
                anchor = iv.start
            }
            guard vals.contains(where: { $0 > 0 }) else { return nil }
            avg = vals.reduce(0, +) / Double(vals.count)
        }
        let r = nice(avg * 1.1, metric: metric)
        return r > 0 ? r : nil
    }

    /// Düzgün yuvarlama (en az bir adım)
    public static func nice(_ v: Double, metric: GoalMetric) -> Double {
        let step: Double
        switch metric {
        case .distance: step = v < 50_000 ? 1_000 : 5_000
        case .time: step = 900
        case .count: step = 1
        case .elevation: step = v < 1_000 ? 50 : 100
        case .calories: step = 50
        }
        return max(step, (v / step).rounded() * step)
    }
}
