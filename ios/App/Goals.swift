import SwiftUI
import KrovaCore

// MARK: Hedef deposu (cihazda saklanır)
final class GoalStore: ObservableObject {
    static let shared = GoalStore()
    private let key = "goals2"
    private let doneKey = "goalsDone"
    static let maxGoals = 12
    @Published private(set) var goals: [Goal] = []

    private init() {
        if let d = UserDefaults.standard.data(forKey: key), let g = try? JSONDecoder().decode([Goal].self, from: d) { goals = g }
    }
    private func save() {
        if let d = try? JSONEncoder().encode(goals) { UserDefaults.standard.set(d, forKey: key) }
    }
    func goals(_ p: GoalPeriod, _ g: ActivityGroup) -> [Goal] {
        goals.filter { $0.period == p && $0.group == g }
    }
    /// Ekler ya da günceller; aynı kapsamda (ölçü+dönem+tür) hedef varsa yenisini eklemek yerine onu günceller
    @discardableResult
    func upsert(_ g: Goal) -> Bool {
        guard g.target > 0, g.target.isFinite else { return false }
        if let i = goals.firstIndex(where: { $0.id == g.id }) {
            goals[i] = g
            goals.removeAll { $0.id != g.id && $0.sameScope(as: g) }
        } else if let i = goals.firstIndex(where: { $0.sameScope(as: g) }) {
            var n = g; n.id = goals[i].id; goals[i] = n
        } else {
            guard goals.count < Self.maxGoals else { return false }
            goals.append(g)
        }
        save(); return true
    }
    func delete(_ id: String) { goals.removeAll { $0.id == id }; save() }

    /// Tamamlanma kutlaması dönem başına bir kez
    func shouldCelebrate(_ g: Goal, periodStart: Date) -> Bool {
        let k = "\(g.id)|\(Int(periodStart.timeIntervalSince1970))"
        var done = UserDefaults.standard.stringArray(forKey: doneKey) ?? []
        if done.contains(k) { return false }
        done.append(k); if done.count > 300 { done.removeFirst(done.count - 300) }
        UserDefaults.standard.set(done, forKey: doneKey)
        return true
    }
}

// MARK: Biçimleme
extension GoalMetric {
    var icon: String { ["distance": "point.topleft.down.to.point.bottomright.curvepath", "time": "timer", "count": "number", "elevation": "mountain.2.fill", "calories": "flame.fill"][rawValue]! }
    var color: Color { [GoalMetric.distance: Theme.cDist, .time: Theme.cTime, .count: Theme.cMax, .elevation: Theme.cElev, .calories: Theme.cKcal][self]! }
    var noun: String { [GoalMetric.distance: L("mesafe"), .time: L("süre"), .count: L("aktivite sayısı"), .elevation: L("yükseliş"), .calories: L("kalori")][self]! }
    /// Hedef kutusundaki birim
    func unit(_ p: GoalPeriod) -> String {
        switch self {
        case .distance: return Units.distUnit
        case .time: return p == .day ? L("dk") : L("sa")
        case .count: return L("aktivite")
        case .elevation: return Units.elevUnit
        case .calories: return "kcal"
        }
    }
    /// Kayıtlı (SI) değeri kutudaki birime çevirir
    func display(_ v: Double, _ p: GoalPeriod) -> Double {
        switch self {
        case .distance: return v / Units.distDiv
        case .time: return p == .day ? v / 60 : v / 3600
        case .count, .calories: return v
        case .elevation: return Units.elev(v)
        }
    }
    /// Kutudaki değeri SI'ya çevirir
    func stored(_ v: Double, _ p: GoalPeriod) -> Double {
        switch self {
        case .distance: return v * Units.distDiv
        case .time: return p == .day ? v * 60 : v * 3600
        case .count, .calories: return v
        case .elevation: return Units.imperial ? v / 3.28084 : v
        }
    }
    /// Üst sınır (kutudaki birimde): saçma değerler kaydedilmesin
    func maxDisplay(_ p: GoalPeriod) -> Double {
        switch self {
        case .distance: return p == .day ? 1_000 : 200_000
        case .time: return p == .day ? 24 * 60 : 8_760
        case .count: return 10_000
        case .elevation: return 1_000_000
        case .calories: return 2_000_000
        }
    }
    /// Hızlı seçim değerleri (kutudaki birimde)
    func presets(_ p: GoalPeriod) -> [Double] {
        switch (self, p) {
        case (.distance, .day): return Units.imperial ? [2, 3, 5, 10] : [3, 5, 10, 20]
        case (.distance, .week): return Units.imperial ? [5, 10, 20, 30] : [10, 20, 30, 50]
        case (.distance, .month): return Units.imperial ? [20, 50, 80, 120] : [40, 80, 120, 200]
        case (.distance, .year): return Units.imperial ? [300, 600, 1000, 1200] : [500, 1000, 1500, 2000]
        case (.time, .day): return [30, 45, 60, 90]
        case (.time, .week): return [2, 3, 5, 8]
        case (.time, .month): return [8, 12, 20, 30]
        case (.time, .year): return [100, 150, 250, 400]
        case (.count, .day): return [1, 2, 3]
        case (.count, .week): return [2, 3, 4, 5]
        case (.count, .month): return [8, 12, 16, 20]
        case (.count, .year): return [100, 150, 200, 250]
        case (.elevation, _):
            let m: [Double] = p == .day ? [100, 300, 500] : p == .week ? [300, 500, 1000, 2000] : p == .month ? [1000, 2000, 4000] : [10_000, 20_000, 50_000]
            return m.map { (Units.elev($0) / 100).rounded() * 100 }
        case (.calories, .day): return [300, 500, 800]
        case (.calories, .week): return [1500, 2500, 4000]
        case (.calories, .month): return [6000, 10000, 16000]
        case (.calories, .year): return [80_000, 120_000, 200_000]
        }
    }
    /// Ekranda gösterilen değer ("18,6 km", "2 sa 30 dk", "300 kcal")
    func text(_ v: Double, _ p: GoalPeriod) -> String {
        switch self {
        case .distance:
            let d = v / Units.distDiv
            return AppLang.dec(String(format: d >= 100 ? "%.0f" : "%.1f", d)) + " " + Units.distUnit
        case .time:
            let m = Int((v / 60).rounded()), h = m / 60, r = m % 60
            if h == 0 { return "\(m) " + L("dk") }
            return r == 0 ? "\(h) " + L("sa") : "\(h) " + L("sa") + " \(r) " + L("dk")
        case .count: return "\(Int(v.rounded()))"
        case .elevation: return "\(Int(Units.elev(v).rounded())) " + Units.elevUnit
        case .calories: return "\(Int(v.rounded())) kcal"
        }
    }
}
extension GoalPeriod {
    var adj: String { [GoalPeriod.day: L("Günlük"), .week: L("Haftalık"), .month: L("Aylık"), .year: L("Yıllık")][self]! }
    var label: String { [GoalPeriod.day: L("Gün"), .week: L("Hafta"), .month: L("Ay"), .year: L("Yıl")][self]! }
}
extension Goal {
    var title: String {
        var t = period.adj + " " + metric.noun
        if let k = kind, let at = ActType.allCases.first(where: { $0.kind == k }) { t += " · " + at.name }
        return t
    }
}

// MARK: Özet'teki hedef kartı
struct GoalsCard: View {
    let period: GoalPeriod
    let ref: Date            // gösterilen dönemin içinden bir an
    let group: ActivityGroup
    let acts: [GoalActivity]
    @ObservedObject private var store = GoalStore.shared
    @AppStorage("lang") private var langPref = "auto"
    @AppStorage("units") private var unitsPref = "metric"
    @State private var editing: Goal?

    private var list: [Goal] { store.goals(period, group) }
    private var suggestion: Goal? {
        // Öneri yalnızca içinde bulunulan dönemde ve o dönemde hiç hedef yokken gösterilir
        guard list.isEmpty, GoalEngine.interval(period, containing: ref).contains(Date()) else { return nil }
        let metric: GoalMetric = .distance
        guard let t = GoalEngine.suggestion(metric: metric, period: period, group: group, kind: nil, acts: acts) else { return nil }
        return Goal(metric: metric, period: period, target: t, group: group)
    }
    private func newGoal() -> Goal { Goal(metric: .distance, period: period, target: 0, group: group) }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L("Hedefler")).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                    Spacer()
                    Button { editing = newGoal() } label: {
                        Image(systemName: "plus").font(.system(size: 14, weight: .bold)).frame(width: 36, height: 36).background(Theme.card2, in: Circle())
                    }.buttonStyle(.plain).foregroundStyle(Theme.text).accessibilityLabel(L("Hedef ekle"))
                }
                if list.isEmpty {
                    if let s = suggestion {
                        Button { store.upsert(s) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "sparkles").foregroundStyle(Theme.acc)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(LF("Önerilen: %@", s.title + " " + s.metric.text(s.target, s.period))).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                                    Text(L("Son dönemlerine göre. Dokununca eklenir.")).font(.caption).foregroundStyle(Theme.text2)
                                }
                                Spacer()
                            }
                        }.buttonStyle(.plain)
                    } else {
                        Text(L("Bir hedef koy: mesafe, süre, yükseliş ya da aktivite sayısı. İlerlemen burada dolan bir çubukla görünür.")).font(.subheadline).foregroundStyle(Theme.text2)
                    }
                } else {
                    ForEach(list) { g in
                        Button { editing = g } label: { GoalRow(goal: g, acts: acts, ref: ref) }.buttonStyle(.plain)
                    }
                }
            }
        }
        .sheet(item: $editing) { g in GoalEditor(goal: g, acts: acts) }
        .task { if QA.has("-qaGoal") { try? await Task.sleep(nanoseconds: 1_500_000_000); editing = newGoal() } }   // QA
    }
}

struct GoalRow: View {
    let goal: Goal, acts: [GoalActivity], ref: Date
    var body: some View {
        let p = GoalEngine.progress(goal, acts, ref: ref)
        let iv = GoalEngine.interval(goal.period, containing: ref)
        let col = p.done ? Theme.ok : goal.metric.color
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: goal.metric.icon).font(.system(size: 14, weight: .bold)).foregroundStyle(col).frame(width: 20)
                Text(goal.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                if p.done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok) }
                Text(verbatim: "%\(p.percent)").font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(col)
            }
            GoalBar(fraction: p.fraction, color: col, marker: p.expected.map { goal.target > 0 ? min(1, $0 / goal.target) : 0 })
            HStack {
                Text("\(goal.metric.text(p.value, goal.period)) / \(goal.metric.text(goal.target, goal.period))")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.text2).monospacedDigit()
                Spacer()
                Text(trailing(p)).font(.footnote).foregroundStyle(Theme.text2)
            }
            if let pace = p.pace {
                Text(paceText(pace, p)).font(.caption.weight(.semibold)).foregroundStyle(pace == .behind ? Theme.mid : Theme.ok)
            }
        }
        .contentShape(Rectangle())
        .onAppear { celebrate(p, iv) }
        .onChange(of: p.done) { _, _ in celebrate(p, iv) }
        .accessibilityElement(children: .combine)
    }
    private func trailing(_ p: GoalProgress) -> String {
        if p.done { return L("Hedef tamam") }
        if p.finished { return LF("Kalan %@", goal.metric.text(p.remaining, goal.period)) }
        let rem = LF("Kalan %@", goal.metric.text(p.remaining, goal.period))
        return p.daysLeft > 1 && goal.period != .day ? rem + " · " + LF("%d gün", p.daysLeft) : rem
    }
    private func paceText(_ pace: GoalPace, _ p: GoalProgress) -> String {
        switch pace {
        case .ahead: return L("Planın önündesin")
        case .onTrack: return L("Tam tempodasın")
        case .behind:
            if let d = p.perDayNeeded { return LF("Planın gerisindesin · günde %@ gerekir", goal.metric.text(d, goal.period)) }
            return L("Planın gerisindesin")
        }
    }
    /// Dönem içinde hedef ilk kez tamamlandıysa bir kez hafif titreşim
    private func celebrate(_ p: GoalProgress, _ iv: DateInterval) {
        guard p.done, !p.finished, iv.contains(Date()) else { return }
        if GoalStore.shared.shouldCelebrate(goal, periodStart: iv.start) { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }
}

/// Dolum çubuğu; `marker` dönemin şimdiye kadar geçen payını (olması gereken yer) gösterir
struct GoalBar: View {
    let fraction: Double, color: Color
    var marker: Double?
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(color).frame(width: fraction > 0 ? max(10, g.size.width * fraction) : 0)
                if let m = marker, m > 0, m < 1 {
                    Capsule().fill(Theme.text2.opacity(0.8)).frame(width: 3, height: 16).offset(x: max(0, g.size.width * m - 1.5))
                }
            }
        }
        .frame(height: 10)
        .animation(.easeOut(duration: 0.5), value: fraction)
    }
}

// MARK: Hedef ekle / düzenle
struct GoalEditor: View {
    @State var goal: Goal
    let acts: [GoalActivity]
    @ObservedObject private var store = GoalStore.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lang") private var langPref = "auto"
    @State private var text = ""
    @State private var loaded = false
    @State private var limitHit = false

    private var isNew: Bool { !store.goals.contains { $0.id == goal.id } }
    private var metrics: [GoalMetric] { goal.group == .sport ? GoalMetric.allCases : GoalMetric.allCases.filter { $0 != .calories } }
    private var types: [ActType] { goal.group == .sport ? ActType.sport : ActType.drive }
    private var parsed: Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let v = Double(t), v.isFinite, v > 0, v <= goal.metric.maxDisplay(goal.period) else { return nil }
        return goal.metric == .count ? v.rounded() : v
    }
    private var suggestion: Double? {
        GoalEngine.suggestion(metric: goal.metric, period: goal.period, group: goal.group, kind: goal.kind, acts: acts)
            .map { goal.metric.display($0, goal.period) }
    }
    private func fmt(_ v: Double) -> String { AppLang.dec(v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(L("Ölçü"), selection: $goal.metric) { ForEach(metrics, id: \.self) { Text($0.noun.capitalized).tag($0) } }
                    Picker(L("Dönem"), selection: $goal.period) { ForEach(GoalPeriod.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                    Picker(L("Tür"), selection: $goal.kind) {
                        Text(L("Tümü")).tag(ActivityKind?.none)
                        ForEach(types, id: \.self) { Text($0.name).tag(Optional($0.kind)) }
                    }
                }.listRowBackground(Theme.card)

                Section {
                    HStack {
                        Text(L("Hedef"))
                        Spacer()
                        TextField("0", text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 110)
                        Text(goal.metric.unit(goal.period)).foregroundStyle(Theme.text2)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            if let s = suggestion { chip(s, suggested: true) }
                            ForEach(goal.metric.presets(goal.period), id: \.self) { chip($0, suggested: false) }
                        }
                    }
                } header: { Text(goal.title).foregroundStyle(Theme.text2) }
                  footer: {
                      if limitHit { Text(LF("En fazla %d hedef eklenebilir.", GoalStore.maxGoals)).foregroundStyle(Theme.err) }
                      else if parsed == nil && !text.isEmpty { Text(L("Geçerli bir sayı gir.")).foregroundStyle(Theme.err) }
                  }
                .listRowBackground(Theme.card)

                if !isNew {
                    Section {
                        Button(L("Hedefi sil"), role: .destructive) { store.delete(goal.id); dismiss() }
                    }.listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden).background(Theme.bg)
            .navigationTitle(isNew ? L("Hedef ekle") : L("Hedefi düzenle")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel(L("Kapat")) }
                ToolbarItem(placement: .confirmationAction) { Button(L("Kaydet")) { save() }.disabled(parsed == nil) }
            }
        }
        .onAppear { if !loaded { loaded = true; if goal.target > 0 { text = fmt(goal.metric.display(goal.target, goal.period)) } } }
        .onChange(of: goal.metric) { _, _ in text = "" }
        .onChange(of: goal.period) { _, _ in text = "" }
        .presentationDetents([.large])
    }

    private func chip(_ v: Double, suggested: Bool) -> some View {
        Button { text = fmt(v) } label: {
            HStack(spacing: 4) {
                if suggested { Image(systemName: "sparkles").font(.caption) }
                Text(fmt(v) + " " + goal.metric.unit(goal.period)).font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(suggested ? Theme.acc.opacity(0.2) : Theme.card2, in: Capsule())
            .foregroundStyle(suggested ? Theme.acc : Theme.text)
        }.buttonStyle(.plain)
    }

    private func save() {
        guard let v = parsed else { return }
        var g = goal
        g.target = goal.metric.stored(v, goal.period)
        if store.upsert(g) { UINotificationFeedbackGenerator().notificationOccurred(.success); dismiss() } else { limitHit = true }
    }
}
