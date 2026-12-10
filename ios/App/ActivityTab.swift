import SwiftUI
import Photos
import KrovaCore
import MapKit
import Charts
import WebKit
import CoreLocation

// MARK: Ortak parçalar

/// Rotayı kutuya sığdırıp çizen şekil (harita gerektirmez)
struct RouteShape: Shape {
    let pts: [CLLocationCoordinate2D]
    func path(in r: CGRect) -> Path {
        var p = Path()
        guard pts.count > 1 else { return p }
        let lats = pts.map { $0.latitude }, lons = pts.map { $0.longitude }
        let minLa = lats.min()!, maxLa = lats.max()!, minLo = lons.min()!, maxLo = lons.max()!
        let kx = cos((minLa + maxLa) / 2 * .pi / 180)
        let w = max((maxLo - minLo) * kx, 1e-9), h = max(maxLa - minLa, 1e-9)
        let sc = min(r.width / w, r.height / h)
        let ox = r.midX - w * sc / 2, oy = r.midY - h * sc / 2
        func pt(_ c: CLLocationCoordinate2D) -> CGPoint { CGPoint(x: ox + (c.longitude - minLo) * kx * sc, y: oy + (maxLa - c.latitude) * sc) }
        p.move(to: pt(pts[0]))
        for c in pts.dropFirst() { p.addLine(to: pt(c)) }
        return p
    }
}

struct RouteThumb: View {
    let act: ActivityRecorder
    let a: Activity
    @State private var pts: [CLLocationCoordinate2D] = []
    var body: some View {
        ZStack {
            LinearGradient(colors: [a.type.color.opacity(0.28), a.type.color.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RouteShape(pts: pts)
                .stroke(LinearGradient(colors: [Theme.cPace, Theme.cTime, Theme.cKcal], startPoint: .bottomLeading, endPoint: .topTrailing),
                        style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .shadow(color: a.type.color.opacity(0.6), radius: 8)
                .padding(24)
        }
        .task(id: a.id) {
            var raw = a.preview ?? []
            if raw.count < 2 { raw = ActivityRecorder.thumb(act.readPoints(a.id)) }
            pts = raw.filter { $0.count == 2 }.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        }
    }
}

/// Değer hücresi: rakam tek renkte (okunurluk ve sakin görünüm); tür rengi yalnızca etiketteki küçük noktada.
/// Yazı boyutu telefonun yazı boyutu ayarıyla ölçeklenir.
struct StatCell: View {
    let label: String, value: String
    var unit: String = ""
    var tint: Color = Theme.text
    var big = false
    @ScaledMetric(relativeTo: .largeTitle) private var bigSize: CGFloat = 32
    @ScaledMetric(relativeTo: .title2) private var smallSize: CGFloat = 22
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if tint != Theme.text { Circle().fill(tint).frame(width: 7, height: 7) }
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(Theme.text2).lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: big ? bigSize : smallSize, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(Theme.text)
                if !unit.isEmpty { Text(unit).font(.footnote.weight(.semibold)).foregroundStyle(Theme.text2).lineLimit(1) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct Panel<C: View>: View {
    @ViewBuilder var content: () -> C
    var body: some View {
        content().padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct AccButton: ButtonStyle {
    var height: CGFloat = 52
    var color: Color = Theme.acc
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(Theme.onAcc).frame(maxWidth: .infinity, minHeight: height)
            .background(color.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
struct GhostButton: ButtonStyle {
    var height: CGFloat = 52
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(Theme.text).frame(maxWidth: .infinity, minHeight: height)
            .background(Theme.card2.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct TypeIcon: View {
    let t: ActType
    var size: CGFloat = 38
    var body: some View {
        Image(systemName: t.icon).font(.system(size: size * 0.45, weight: .bold)).foregroundStyle(t.color)
            .frame(width: size, height: size).background(t.color.opacity(0.18), in: Circle())
    }
}

// MARK: Aktivite akışı (ana ekran)

struct ActivityTab: View {
    @AppStorage("units") private var unitsPref = "metric"   // birim değişince ekran yenilensin
    @AppStorage("lang") private var langPref = "auto"
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject var model: AppModel
    @ObservedObject var act: ActivityRecorder
    @ObservedObject var health: HealthManager
    @State private var path: [Activity] = []
    @State private var showRecord = false
    @State private var showManual = false
    @State private var showSettings = false
    @AppStorage("showSteps") private var showSteps = true
    @AppStorage("goalKcal") private var goalKcal = 300.0
    @AppStorage("goalMin") private var goalMin = 30.0
    @AppStorage("goalSteps") private var goalSteps = 8000.0
    @State private var selDay = Calendar.current.startOfDay(for: Date())
    @State private var daySteps = 0
    @State private var weekBack = 0
    @Namespace private var pickerNS
    @State private var stepCache: [Date: Int] = [:]   // yan sayfalardaki günlerin adımları

    enum Period: String, CaseIterable { case day = "Gün", week = "Hafta", month = "Ay", year = "Yıl" }
    @State private var period: Period = .day
    @State private var monthBack = 0
    @State private var yearBack = 0
    @AppStorage("ozetGroup") private var groupRaw = "sport"
    private var group: ActivityGroup { groupRaw == "drive" ? .drive : .sport }
    /// Seçili gruba (Spor / Sürüş) ait aktiviteler; iki grup hiçbir yerde karışmaz
    private var acts: [Activity] { act.activities.filter { $0.type.kind.group == group } }
    // MARK: Sayfa gezinmesi (Fitness gibi: yatay sayfalar, her sayfanın kendi dikey kaydırması)
    private var isoCal: Calendar { var c = Calendar(identifier: .iso8601); c.locale = Locale(identifier: "tr_TR"); return c }
    private var today0: Date { Calendar.current.startOfDay(for: Date()) }
    private func dayFor(_ back: Int) -> Date { Calendar.current.date(byAdding: .day, value: -back, to: today0) ?? today0 }
    private func backOfDay(_ d: Date) -> Int { max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: d), to: today0).day ?? 0) }
    private func weekStart(_ back: Int) -> Date {
        let thisWk = isoCal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        return isoCal.date(byAdding: .weekOfYear, value: -back, to: thisWk) ?? thisWk
    }
    /// Hafta sayfasında seçili gün: seçili günün hafta içindeki sırası korunur, bugünden ileri geçmez
    private func weekSelDay(_ back: Int) -> Date {
        let off = isoCal.dateComponents([.day], from: isoCal.dateInterval(of: .weekOfYear, for: selDay)?.start ?? selDay, to: selDay).day ?? 0
        let d = isoCal.date(byAdding: .day, value: off, to: weekStart(back)) ?? weekStart(back)
        return min(isoCal.startOfDay(for: d), today0)
    }
    private var curBack: Int {
        switch period { case .day: return backOfDay(selDay); case .week: return weekBack; case .month: return monthBack; case .year: return yearBack }
    }
    /// Seçili dönem türünde geriye gidilebilecek sayfa sayısı: en eski kayda kadar, en az birkaç sayfa
    private var pageCount: Int {
        let cal = Calendar.current, e = acts.map { $0.start }.min()
        func span(_ c: Calendar.Component, _ minimum: Int) -> Int {
            guard let e else { return minimum }
            return max(minimum, (cal.dateComponents([c], from: e, to: Date()).value(for: c) ?? 0) + 1)
        }
        let n: Int
        switch period {
        case .day: n = min(span(.day, 60), 3000)
        case .week: n = span(.weekOfYear, 26)
        case .month: n = span(.month, 12)
        case .year: n = span(.year, 3)
        }
        return max(n, curBack + 1)
    }
    private func setBack(_ b: Int) {
        let b = max(0, b)
        switch period {
        case .day: selDay = dayFor(b)
        case .week: weekBack = b; selDay = weekSelDay(b)
        case .month: monthBack = b
        case .year: yearBack = b
        }
    }
    private func posBinding(_ count: Int) -> Binding<Int> {
        Binding(get: { count - 1 - min(curBack, count - 1) },
                set: { n in let b = count - 1 - n; if b != curBack { UISelectionFeedbackGenerator().selectionChanged(); setBack(b) } })
    }
    private func go(_ back: Int) { UISelectionFeedbackGenerator().selectionChanged(); withAnimation(.easeInOut(duration: 0.3)) { setBack(back) } }

    /// Hedef kartı: o sayfanın dönemi için; geçmiş dönemlerde o dönemin sonucu gösterilir
    @ViewBuilder private func goalsCard(_ back: Int) -> some View {
        let cal = GoalEngine.calendar, now = Date()
        let gp: GoalPeriod = { switch period { case .day: return .day; case .week: return .week; case .month: return .month; case .year: return .year } }()
        let cur = GoalEngine.interval(gp, containing: now).start
        let ref: Date = {
            switch period {
            case .day: return dayFor(back)
            case .week: return cal.date(byAdding: .weekOfYear, value: -back, to: cur) ?? cur
            case .month: return cal.date(byAdding: .month, value: -back, to: cur) ?? cur
            case .year: return cal.date(byAdding: .year, value: -back, to: cur) ?? cur
            }
        }()
        let recorded = act.activities.map { GoalActivity(start: $0.start, kind: $0.type.kind, distance: $0.distance, moving: $0.moving, gain: $0.gain, kcal: Cal.active($0)) }
        // Kayıt başlatmadan yürüyüş: Sağlık'taki günlük mesafe fazlası gün/hafta hedefine eklenir (yalnızca yüklü hafta için; ay/yılda eksik veri olmasın diye eklenmez)
        let extra: [GoalActivity] = {
            guard group == .sport, health.connected, gp == .day || gp == .week else { return [] }
            let iv = GoalEngine.interval(gp, containing: ref)
            let days = health.weekDist.filter { iv.contains($0.key) }
            let need = gp == .day ? 1 : 7
            guard days.count >= need else { return [] }
            return GoalEngine.healthTopUp(acts: recorded, healthDaily: days)
        }()
        GoalsCard(period: gp, ref: ref, group: group, acts: recorded + extra)
    }
    private func stepsFor(_ d: Date) -> Int {
        if Calendar.current.isDate(d, inSameDayAs: selDay) { return daySteps }
        if let v = stepCache[Calendar.current.startOfDay(for: d)] { return v }
        return health.week.first(where: { Calendar.current.isDate($0.day, inSameDayAs: d) })?.steps ?? 0
    }
    /// Sayfa görünürken o günün adımını önceden çeker: yana kayarken boş görünmesin
    private func prefetchSteps(_ d: Date) {
        guard health.connected else { return }
        let k = Calendar.current.startOfDay(for: d), e = Calendar.current.date(byAdding: .day, value: 1, to: k) ?? k
        health.steps(from: k, to: e) { stepCache[k] = $0 ?? 0 }
    }
    private func dayList(_ d: Date) -> [Activity] { acts.filter { Calendar.current.isDate($0.start, inSameDayAs: d) } }

    /// Yarı saydam yüzen kayıt düğmesi (sekme çubuğunun hemen üstü); arkası saydam, içerik altından görünür
    private var recordButton: some View {
        let idle = act.state == .idle
        let tint = idle ? Theme.err : act.type.color
        return Button { showRecord = true } label: {
            HStack(spacing: 9) {
                Image(systemName: idle ? "record.circle.fill" : "waveform.path.ecg").font(.system(size: 22, weight: .semibold)).foregroundStyle(tint)
                Text(idle ? L("Kayda başla") : LF("Kayda dön · %@", Fmt.dur(act.moving))).monospacedDigit()
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
            }
            .padding(.horizontal, 22).frame(height: 54)
            .background(Theme.bg.opacity(0.55), in: Capsule())
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
        }
        .buttonStyle(.plain).accessibilityLabel(idle ? L("Kayda başla") : L("Kayda dön"))
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
        .padding(.bottom, 10 + Theme.tabBarSpace)
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    periodPicker
                    rangeBar
                }.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 2)
                let count = pageCount
                TabView(selection: posBinding(count)) {
                    ForEach(0..<count, id: \.self) { i in
                        pageView(back: count - 1 - i).tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .id("\(period.rawValue)-\(groupRaw)")
                .transition(.opacity)
            }
            .background(Glow())
            .toolbar(.hidden, for: .navigationBar)   // boş üst çubuk yer kaplamasın; ayar düğmesi başlık satırında
            .navigationDestination(for: Activity.self) { ActivityDetail(act: act, health: health, a: $0) }
            .overlay(alignment: .bottom) { recordButton }   // saydam yüzer düğme: içerik ekranın altına kadar uzanır
        }
        .onChange(of: path) { _, p in model.detailOpen = !p.isEmpty }       // ayrıntı sayfasında sekme çubuğu gizlenir
        .fullScreenCover(isPresented: $showRecord) {
            RecordScreen(act: act, health: health) { a in
                showRecord = false
                if let a { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { path = [a] } }
            }
        }
        .sheet(isPresented: $showSettings) { ActivitySettings(act: act, health: health).modifier(AppearanceScheme()) }
        .sheet(isPresented: $showManual) {
            ManualEntrySheet(act: act) { a in
                selDay = Calendar.current.startOfDay(for: a.start)
            }.modifier(AppearanceScheme())
        }
        .alert(L("Kayıt kaydedilmedi"), isPresented: Binding(get: { act.lastNote != nil }, set: { if !$0 { act.lastNote = nil } })) {
            Button(L("Tamam")) {}
        } message: { Text(act.lastNote ?? "") }
        .onChange(of: act.autoEnded) { _, _ in showRecord = false }
        .task {
            // QA: örnek aktiviteler ve istenen ekranı açma (yalnızca simülatör denetiminde)
            if QA.has("-qaStore") && act.activities.isEmpty {   // mağaza görselleri: gerçekçi rotalar
                let now = Date(), h = 3600.0
                act.qaSeedRoute(id: "qa-run", type: .kosu, start: now.addingTimeInterval(-4 * h), lat0: 40.9772, lon0: 29.0262, secs: 1980, speed: 2.85, heading: 1.75, bend: 0.5, period: 160, climb: 12)
                act.qaSeedRoute(id: "qa-walk2", type: .yuruyus, start: now.addingTimeInterval(-27 * h), lat0: 40.9905, lon0: 29.0255, secs: 2400, speed: 1.3, heading: 0.8, bend: 1.3, period: 110, climb: 9)
                act.qaSeedRoute(id: "qa-bike", type: .bisiklet, start: now.addingTimeInterval(-51 * h), lat0: 41.0420, lon0: 29.0070, secs: 3720, speed: 5.4, heading: 0.62, bend: 0.14, period: 320, climb: 38)
                act.qaSeedRoute(id: "qa-hike", type: .tirmanis, start: now.addingTimeInterval(-75 * h), lat0: 41.1830, lon0: 28.9930, secs: 4700, speed: 1.15, heading: 0.5, bend: 1.2, period: 230, climb: 95)
                act.qaSeedRoute(id: "qa-motor", type: .motor, start: now.addingTimeInterval(-99 * h), lat0: 41.1700, lon0: 29.0600, secs: 3300, speed: 13.5, heading: 1.1, bend: 0.35, period: 500, climb: 140)
                _ = act.saveManual(type: .yuruyus, start: now.addingTimeInterval(-123 * h), duration: 2400, distance: 3100, kcal: nil)
            } else if QA.has("-qaSeed") && act.activities.isEmpty {
                let now = Date()
                _ = act.saveManual(type: .kosu, start: now.addingTimeInterval(-3 * 3600), duration: 1820, distance: 5200, kcal: 340)
                _ = act.saveManual(type: .yuruyus, start: now.addingTimeInterval(-26 * 3600), duration: 2700, distance: 3400, kcal: nil)
                _ = act.saveManual(type: .bisiklet, start: now.addingTimeInterval(-50 * 3600), duration: 3600, distance: 18500, kcal: 420)
                _ = act.qaSeedWalk(start: now.addingTimeInterval(-5 * 3600))
            }
            if QA.has("-qaDetail"), let w = act.activities.first(where: { $0.id == (QA.value("-qaDetailId") ?? "qa-walk") }) {
                try? await Task.sleep(nanoseconds: 1_000_000_000); path = [w]
            }
            switch QA.value("-qaPeriod") {   // QA: hafta / ay / yıl görünümü
            case "week": period = .week
            case "month": period = .month
            case "year": period = .year
            default: break
            }
            switch QA.value("-qaOpen") {
            case "record":
                try? await Task.sleep(nanoseconds: 800_000_000); showRecord = true
                if QA.has("-qaRecStart") { try? await Task.sleep(nanoseconds: 2_500_000_000); act.type = .kosu; act.start() }
            case "manual": try? await Task.sleep(nanoseconds: 800_000_000); showManual = true
            case "settings": try? await Task.sleep(nanoseconds: 800_000_000); showSettings = true
            default: break
            }
        }
        .onChange(of: model.closeRecordFlow) { _, _ in showRecord = false }
        .onAppear { health.refresh(); health.loadWeek(containing: selDay, force: true); loadDaySteps(); if act.state != .idle { showRecord = true } }
        .onChange(of: selDay) { _, d in
            loadDaySteps()
            health.loadWeek(containing: d)
            var cal = Calendar(identifier: .iso8601); cal.locale = Locale(identifier: "tr_TR")
            let a = cal.dateInterval(of: .weekOfYear, for: d)?.start ?? d, b = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
            weekBack = max(0, (cal.dateComponents([.weekOfYear], from: a, to: b).weekOfYear ?? 0))
        }
        .onChange(of: health.connected) { _, _ in loadDaySteps() }
        .onChange(of: health.tick) { _, _ in health.loadWeek(containing: selDay, force: true); loadDaySteps() }
        .onChange(of: scenePhase) { _, p in if p == .active { health.refresh(); loadDaySteps() } }
        .onReceive(Timer.publish(every: 20, on: .main, in: .common).autoconnect()) { _ in
            if health.connected, scenePhase == .active { health.loadWeek(containing: selDay, force: true); loadDaySteps() }
        }
    }

    private func loadDaySteps() {
        guard health.connected else { daySteps = 0; return }
        let end = Calendar.current.date(byAdding: .day, value: 1, to: selDay) ?? selDay
        health.steps(from: selDay, to: end) { daySteps = $0 ?? 0 }
    }

    // Bugün: kalori, süre, adım hedefleri
    private func todayCard(_ selDay: Date) -> some View {
        let list = dayList(selDay)
        let own = list.reduce(0.0) { $0 + (Cal.active($1) ?? 0) }
        // Sağlık'ta o günün aktif enerjisi varsa (Apple Watch dahil) o geçerli; yoksa kendi hesabımız
        let dk = Calendar.current.startOfDay(for: selDay)
        let hk = health.connected ? max(health.weekMove[dk] ?? 0, health.weekEnergy[dk] ?? 0) : 0
        let fromHealth = hk >= 1
        let kcal = fromHealth ? hk : own
        let mins = list.reduce(0.0) { $0 + $1.moving } / 60
        let steps = Double(stepsFor(selDay))
        let isToday = Calendar.current.isDateInToday(selDay)
        _ = isToday
        // Elle girilen kalori boy/kilo olmadan da bilinir: o günde varsa değer gösterilir
        let ready = Cal.ready || fromHealth || list.contains { $0.kcalManual != nil }
        let dist = distanceFor(selDay)
        let dGoal = GoalStore.shared.goals(.day, .sport).first(where: { $0.metric == .distance })?.target ?? 3000
        let nf: (Double) -> String = { Int($0).formatted(.number.locale(AppLang.locale)) }
        return Panel {
            VStack(alignment: .leading, spacing: 16) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                    heroRing(ready ? kcal : 0, goalKcal, Theme.cKcal, "flame.fill", ready ? Fmt.num(kcal) : "—", "kcal", "/ " + nf(goalKcal))
                    heroRing(dist, dGoal, Theme.cDist, "point.topleft.down.to.point.bottomright.curvepath.fill", Fmt.km(dist), Units.distUnit, "/ " + Fmt.num(dGoal / Units.distDiv, 1))
                    heroRing(mins, goalMin, Theme.cElev, "timer", Fmt.num(mins), L("dk"), "/ " + nf(goalMin))
                    heroRing(steps, goalSteps, Theme.cSteps, "figure.walk", health.connected ? nf(steps) : "—", L("adım"), "/ " + nf(goalSteps))
                }
                if !Cal.ready && !fromHealth {
                    Button { showSettings = true } label: {
                        Label(L("Kalori için boy ve kilonu gir"), systemImage: "person.crop.circle.badge.plus").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.acc)
                    }
                }
                if health.connected && showSteps && HealthManager.available { weekBars(selDay) }
            }
        }
    }
    /// Günün toplam mesafesi: kayıtlı spor aktiviteleri + kayıt başlatılmadan yürünen (Sağlık) fark
    private func distanceFor(_ d: Date) -> Double {
        let cal = Calendar.current
        let recorded = act.activities.filter { $0.type.kind.group == .sport && cal.isDate($0.start, inSameDayAs: d) }
            .map { GoalActivity(start: $0.start, kind: $0.type.kind, distance: $0.distance, moving: $0.moving) }
        let k = cal.startOfDay(for: d)
        let extra = health.connected ? GoalEngine.healthTopUp(acts: recorded, healthDaily: [k: health.weekDist[k] ?? 0]).reduce(0) { $0 + $1.distance } : 0
        return recorded.reduce(0) { $0 + $1.distance } + extra
    }
    private func heroRing(_ v: Double, _ g: Double, _ c: Color, _ icon: String, _ text: String, _ unit: String, _ goalText: String) -> some View {
        HStack(spacing: 10) {
            GlowRing(value: v, goal: g, color: c, icon: icon, size: 62, line: 7)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(text).font(.system(size: 22, weight: .heavy, design: .rounded)).monospacedDigit().foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6)
                    Text(unit).font(.caption.weight(.semibold)).foregroundStyle(c)
                }
                Text(goalText).font(.caption).foregroundStyle(Theme.text2).monospacedDigit()
            }
            Spacer(minLength: 0)
        }
    }
    /// Haftalık adım çubukları (ana kartın alt bölümü): bir güne dokununca o günün özeti açılır
    private func weekBars(_ selDay: Date) -> some View {
        let cal = Calendar.current
        return VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(Theme.track).frame(height: 1)
            Chart(health.week, id: \.day) { d in
                BarMark(x: .value(L("Gün"), d.day, unit: .day), y: .value(L("Adım"), max(d.steps, 60)), width: .ratio(0.5))
                    .foregroundStyle(cal.isDate(d.day, inSameDayAs: selDay) ? AnyShapeStyle(LinearGradient(colors: [Theme.cSteps, Theme.cSteps.opacity(0.55)], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(Theme.cSteps.opacity(0.28))).cornerRadius(5)
            }
            .chartYAxis(.hidden)
            .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow).locale(AppLang.locale)).foregroundStyle(Theme.text2) } }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle()).onTapGesture { loc in
                        guard let frame = proxy.plotFrame else { return }
                        let x = loc.x - geo[frame].origin.x
                        if let d: Date = proxy.value(atX: x), let hit = health.week.first(where: { cal.isDate($0.day, inSameDayAs: d) }), hit.day <= Date() {
                            let nd = cal.startOfDay(for: hit.day); withAnimation(.easeInOut(duration: 0.3)) { self.selDay = nd }
                        }
                    }
                }
            }
            .frame(height: 64)
            Text(L("Haftalık adımlar · bir güne dokun")).font(.caption2).foregroundStyle(Theme.text3)
        }
    }

    // Haftalık özet: günlere dokununca aşağıdaki özet ve liste o güne geçer; oklarla önceki haftalar
    private func weekCard(_ weekBack: Int, _ selDay: Date) -> some View {
        let cal = isoCal
        let wk = weekStart(weekBack)
        let wkEnd = cal.date(byAdding: .day, value: 7, to: wk) ?? wk
        let w = acts.filter { $0.start >= wk && $0.start < wkEnd }
        let days = (0..<7).map { i -> (date: Date, km: Double) in
            let d0 = cal.date(byAdding: .day, value: i, to: wk) ?? wk, d1 = cal.date(byAdding: .day, value: 1, to: d0) ?? d0
            return (d0, w.filter { $0.start >= d0 && $0.start < d1 }.reduce(0) { $0 + $1.distance } / Units.distDiv)
        }
        let mx = max(days.map { $0.km }.max() ?? 0, 0.1)
        return Panel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    StatCell(label: L("Mesafe"), value: Fmt.km(w.reduce(0) { $0 + $1.distance }), unit: Units.distUnit, tint: Theme.cDist, big: true)
                    StatCell(label: L("Süre"), value: Fmt.dur(w.reduce(0) { $0 + $1.moving }), tint: Theme.cTime, big: true)
                    StatCell(label: L("Aktivite"), value: "\(w.count)", big: true)
                }
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(days.indices, id: \.self) { i in
                        let d = days[i].date
                        let sel = cal.isDate(d, inSameDayAs: selDay)
                        let future = d > Date()
                        Button { let nd = cal.startOfDay(for: d); UISelectionFeedbackGenerator().selectionChanged(); withAnimation(.easeInOut(duration: 0.2)) { self.selDay = nd } } label: {
                            VStack(spacing: 6) {
                                ZStack(alignment: .bottom) {
                                    Capsule().fill(Theme.track).frame(height: 64)
                                    Capsule().fill(sel ? Theme.acc : Theme.cDist).frame(height: days[i].km > 0 ? max(8, 64 * days[i].km / mx) : 0)
                                }.frame(width: 26)
                                Text(d.formatted(.dateTime.weekday(.abbreviated).locale(AppLang.locale))).font(.caption2.weight(.semibold)).foregroundStyle(sel ? Theme.onAcc : Theme.text2)
                                    .padding(.horizontal, 6).padding(.vertical, 3).background(sel ? Theme.acc : .clear, in: Capsule())
                                Text(d.formatted(.dateTime.day().locale(AppLang.locale))).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(future ? Theme.text3 : Theme.text)
                            }.frame(maxWidth: .infinity).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(future)
                    }
                }
            }
        }
    }

    // MARK: Üst başlık, dönem seçici, gün/ay/yıl kartları
    private var header: some View {
        HStack(spacing: 8) {
            Text(L("Özet")).font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                ForEach([("sport", L("Spor")), ("drive", L("Sürüş"))], id: \.0) { g in
                    Button { withAnimation(.easeOut(duration: 0.15)) { groupRaw = g.0 } } label: {
                        Text(g.1).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                            .foregroundStyle(groupRaw == g.0 ? Theme.text : Theme.text3)
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(groupRaw == g.0 ? Theme.card2 : .clear, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }.padding(3).background(Theme.card, in: Capsule())
            Button { showManual = true } label: {
                Image(systemName: "plus").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    .frame(width: 38, height: 38).background(Theme.card, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel(L("Aktivite gir"))
            Button { showSettings = true } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    .frame(width: 38, height: 38).background(Theme.card, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel(L("Aktivite ayarları"))
        }
    }

    private var periodPicker: some View {
        HStack(spacing: 0) {
            ForEach(Period.allCases, id: \.self) { p in
                Button { UISelectionFeedbackGenerator().selectionChanged(); withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { period = p } } label: {
                    Text(L(p.rawValue)).font(.subheadline.weight(.semibold))
                        .foregroundStyle(period == p ? Theme.text : Theme.text3)
                        .frame(maxWidth: .infinity).frame(height: 32).contentShape(Capsule())
                        .background { if period == p { Capsule().fill(Theme.card2).matchedGeometryEffect(id: "periodPill", in: pickerNS) } }
                }.buttonStyle(.plain)
            }
        }.padding(3).background(Theme.card, in: Capsule())
    }

    /// Sabit tarih çubuğu: sayfalar kayarken yerinde durur, başlık değişir
    private var rangeTexts: (String, String) {
        let loc = AppLang.locale
        switch period {
        case .day:
            let d = selDay
            return (Calendar.current.isDateInToday(d) ? L("Bugün") : d.formatted(.dateTime.weekday(.wide).locale(loc)),
                    d.formatted(.dateTime.day().month(.wide).year().locale(loc)))
        case .week:
            let a = weekStart(weekBack), b = isoCal.date(byAdding: .day, value: 6, to: a) ?? a
            let title = weekBack == 0 ? L("Bu hafta") : weekBack == 1 ? L("Geçen hafta") : LF("%@ haftası", a.formatted(.dateTime.day().month(.abbreviated).locale(loc)))
            return (title, a.formatted(.dateTime.day().month(.abbreviated).locale(loc)) + " – " + b.formatted(.dateTime.day().month(.abbreviated).year().locale(loc)))
        case .month:
            let thisM = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
            let m = Calendar.current.date(byAdding: .month, value: -monthBack, to: thisM) ?? thisM
            return (m.formatted(.dateTime.month(.wide).locale(loc)), m.formatted(.dateTime.year().locale(loc)))
        case .year:
            let thisY = Calendar.current.dateInterval(of: .year, for: Date())?.start ?? Date()
            let y = Calendar.current.date(byAdding: .year, value: -yearBack, to: thisY) ?? thisY
            return (y.formatted(.dateTime.year().locale(loc)), "")
        }
    }
    private var rangeBar: some View {
        let t = rangeTexts, back = curBack, count = pageCount
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(t.0).font(.title3.weight(.bold)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
                if !t.1.isEmpty { Text(t.1).font(.footnote).foregroundStyle(Theme.text2).lineLimit(1) }
            }
            .contentTransition(.opacity).animation(.easeInOut(duration: 0.18), value: t.0 + t.1)
            Spacer(minLength: 8)
            if back > 0 {
                Button { go(0) } label: {
                    Text(L("Bugün")).font(.caption.weight(.bold)).foregroundStyle(Theme.acc).padding(.horizontal, 12).frame(height: 32)
                        .background(Theme.acc.opacity(0.15), in: Capsule())
                }.buttonStyle(.plain).transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            HStack(spacing: 6) {
                Button { go(back + 1) } label: { Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold)).frame(width: 32, height: 32).background(Theme.card, in: Circle()) }
                    .buttonStyle(.plain).opacity(back < count - 1 ? 1 : 0.3).disabled(back >= count - 1)
                Button { go(back - 1) } label: { Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).frame(width: 32, height: 32).background(Theme.card, in: Circle()) }
                    .buttonStyle(.plain).opacity(back > 0 ? 1 : 0.3).disabled(back == 0)
            }.foregroundStyle(Theme.text)
        }
        .animation(.easeInOut(duration: 0.2), value: back > 0)
    }

    /// Tek sayfa: kendi dikey kaydırması vardır; yana kaydırırken diğer sayfaların kaydırma konumu karışmaz
    @ViewBuilder private func pageView(back: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch period {
                case .day:
                    let d = dayFor(back)
                    if group == .sport { todayCard(d) }
                    goalsCard(back)
                    if group == .sport && HealthManager.available && showSteps && !health.connected { stepsCard(d) }
                    dayActivities(d)
                case .week:
                    let d = weekSelDay(back)
                    weekCard(back, d)
                    goalsCard(back)
                    if group == .sport { todayCard(d) }
                    if group == .sport && HealthManager.available && showSteps && !health.connected { stepsCard(d) }
                    dayActivities(d)
                case .month:
                    monthCard(back)
                    goalsCard(back)
                case .year:
                    yearCard(back)
                    goalsCard(back)
                }
                if act.activities.isEmpty {
                    Panel {
                        VStack(spacing: 8) {
                            Image(systemName: "figure.run").font(.system(size: 32, weight: .bold)).foregroundStyle(Theme.acc)
                            Text(L("İlk aktiviteni kaydet")).font(.headline).foregroundStyle(Theme.text)
                            Text(L("Yürüyüş, koşu, bisiklet ya da motor sürüşünü başlat; rota ve değerler burada birikir.")).font(.subheadline).multilineTextAlignment(.center).foregroundStyle(Theme.text2)
                        }.frame(maxWidth: .infinity).padding(.vertical, 10)
                    }
                }
            }.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 76 + Theme.tabBarSpace)   // son satırlar kayıt düğmesinin ve sekme çubuğunun üstüne kaydırılabilsin
        }
        .scrollIndicators(.hidden)
        .mask(VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
            Rectangle()
        })
        .onAppear { if group == .sport { switch period { case .day: prefetchSteps(dayFor(back)); case .week: prefetchSteps(weekSelDay(back)); default: break } } }
    }

    private func totals(_ list: [Activity]) -> some View {
        HStack(alignment: .top) {
            StatCell(label: L("Mesafe"), value: Fmt.km(list.reduce(0) { $0 + $1.distance }), unit: Units.distUnit, tint: Theme.cDist, big: true)
            StatCell(label: L("Süre"), value: Fmt.dur(list.reduce(0) { $0 + $1.moving }), tint: Theme.cTime, big: true)
            StatCell(label: L("Aktivite"), value: "\(list.count)", big: true)
        }
    }

    @ViewBuilder private func dayActivities(_ selDay: Date) -> some View {
        if !dayList(selDay).isEmpty {
            ForEach(dayList(selDay)) { a in
                NavigationLink(value: a) { ActivityCard(act: act, a: a) }.buttonStyle(.plain)
            }
        } else if !act.activities.isEmpty {
            Panel { Text(group == .sport ? L("Bu gün kayıtlı spor aktivitesi yok.") : L("Bu gün kayıtlı sürüş yok.")).font(.subheadline).foregroundStyle(Theme.text2).frame(maxWidth: .infinity) }
        }
    }

    private func monthCard(_ monthBack: Int) -> some View {
        let cal = Calendar.current
        let thisM = cal.dateInterval(of: .month, for: Date())?.start ?? Date()
        let m0 = cal.date(byAdding: .month, value: -monthBack, to: thisM) ?? thisM
        let m1 = cal.date(byAdding: .month, value: 1, to: m0) ?? m0
        let list = acts.filter { $0.start >= m0 && $0.start < m1 }
        let n = cal.range(of: .day, in: .month, for: m0)?.count ?? 30
        let perDay = (0..<n).map { i -> Double in
            let d0 = cal.date(byAdding: .day, value: i, to: m0) ?? m0, d1 = cal.date(byAdding: .day, value: 1, to: d0) ?? d0
            return list.filter { $0.start >= d0 && $0.start < d1 }.reduce(0) { $0 + $1.distance } / Units.distDiv
        }
        let mx = max(perDay.max() ?? 0, 0.1)
        return VStack(alignment: .leading, spacing: 14) {
            Panel {
                VStack(alignment: .leading, spacing: 14) {
                    totals(list)
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(0..<n, id: \.self) { i in
                            Capsule().fill(perDay[i] > 0 ? Theme.cDist : Theme.track)
                                .frame(height: perDay[i] > 0 ? max(6, 56 * perDay[i] / mx) : 6)
                                .frame(maxWidth: .infinity)
                        }
                    }.frame(height: 56, alignment: .bottom)
                    HStack { Text("1"); Spacer(); Text("\(n)") }.font(.caption2).foregroundStyle(Theme.text3)
                }
            }
            if list.isEmpty {
                Panel { Text(group == .sport ? L("Bu ay kayıtlı spor aktivitesi yok.") : L("Bu ay kayıtlı sürüş yok.")).font(.subheadline).foregroundStyle(Theme.text2).frame(maxWidth: .infinity) }
            } else {
                ForEach(list) { a in NavigationLink(value: a) { ActivityCard(act: act, a: a) }.buttonStyle(.plain) }
            }
        }
    }

    private func yearCard(_ yearBack: Int) -> some View {
        let cal = Calendar.current
        let thisY = cal.dateInterval(of: .year, for: Date())?.start ?? Date()
        let y0 = cal.date(byAdding: .year, value: -yearBack, to: thisY) ?? thisY
        let y1 = cal.date(byAdding: .year, value: 1, to: y0) ?? y0
        let list = acts.filter { $0.start >= y0 && $0.start < y1 }
        let months = (0..<12).map { i -> (date: Date, km: Double) in
            let m0 = cal.date(byAdding: .month, value: i, to: y0) ?? y0, m1 = cal.date(byAdding: .month, value: 1, to: m0) ?? m0
            return (m0, list.filter { $0.start >= m0 && $0.start < m1 }.reduce(0) { $0 + $1.distance } / Units.distDiv)
        }
        let mx = max(months.map { $0.km }.max() ?? 0, 0.1)
        return Panel {
            VStack(alignment: .leading, spacing: 14) {
                totals(list)
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(months.indices, id: \.self) { i in
                        let m = months[i]
                        Button {
                            let nowM = cal.dateInterval(of: .month, for: Date())?.start ?? Date()
                            self.monthBack = max(0, cal.dateComponents([.month], from: m.date, to: nowM).month ?? 0)
                            self.period = .month
                        } label: {
                            VStack(spacing: 6) {
                                ZStack(alignment: .bottom) {
                                    Capsule().fill(Theme.track).frame(height: 90)
                                    Capsule().fill(Theme.cDist).frame(height: m.km > 0 ? max(8, 90 * m.km / mx) : 0)
                                }
                                Text(m.date.formatted(.dateTime.month(.narrow).locale(AppLang.locale))).font(.caption2.weight(.semibold)).foregroundStyle(Theme.text2)
                            }.frame(maxWidth: .infinity).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // Apple Sağlık adımları
    private func stepsCard(_ selDay: Date) -> some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(L("Adımlar"), systemImage: "figure.walk").font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                    Spacer()
                    if health.connected {
                        // Adım sayısı üstteki halkada zaten var; burada yalnızca yürünen mesafe ve haftalık görünüm
                        let d = health.weekDist[Calendar.current.startOfDay(for: selDay)] ?? 0
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(Fmt.km(d)).font(.title3.weight(.bold)).foregroundStyle(Theme.cDist)
                            Text(Units.distUnit).font(.footnote.weight(.semibold)).foregroundStyle(Theme.cDist.opacity(0.8))
                        }
                    } else {
                        Label(L("Apple Sağlık"), systemImage: "heart.fill").font(.caption.weight(.semibold)).foregroundStyle(Theme.cKcal)
                    }
                }
                if health.connected {
                    let cal = Calendar.current
                    Chart(health.week, id: \.day) { d in
                        BarMark(x: .value(L("Gün"), d.day, unit: .day), y: .value(L("Adım"), max(d.steps, 60)), width: .ratio(0.55))
                            .foregroundStyle(cal.isDate(d.day, inSameDayAs: selDay) ? Theme.cSteps : Theme.cSteps.opacity(0.32)).cornerRadius(5)
                    }
                    .chartYAxis(.hidden)
                    .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated).locale(AppLang.locale)).foregroundStyle(Theme.text2) } }
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            Rectangle().fill(.clear).contentShape(Rectangle()).onTapGesture { loc in
                                guard let frame = proxy.plotFrame else { return }
                                let x = loc.x - geo[frame].origin.x
                                if let d: Date = proxy.value(atX: x), let hit = health.week.first(where: { cal.isDate($0.day, inSameDayAs: d) }), hit.day <= Date() {
                                    let nd = cal.startOfDay(for: hit.day); withAnimation(.easeInOut(duration: 0.3)) { self.selDay = nd }
                                }
                            }
                        }
                    }
                    .frame(height: 70)
                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill").font(.system(size: 10)).foregroundStyle(Theme.cKcal)
                        Text(L("Apple Sağlık · bir güne dokun: o günün özeti açılır.")).font(.caption).foregroundStyle(Theme.text3)
                    }
                } else {
                    Text(L("Günlük adımların ve yürüyüşlerin burada görünsün. Bitirdiğin aktiviteler de Sağlık uygulamasına antrenman olarak yazılır.")).font(.subheadline).foregroundStyle(Theme.text2)
                    Button { health.connect() } label: { Label(L("Apple Sağlık'a bağlan"), systemImage: "heart.fill") }.buttonStyle(AccButton(height: 46, color: Theme.cKcal))
                    if let e = health.lastError { Text(e).font(.caption).foregroundStyle(Theme.err) }
                }
            }
        }
    }
}

struct ActivityCard: View {
    @AppStorage("units") private var unitsPref = "metric"   // birim değişince ekran yenilensin
    @AppStorage("lang") private var langPref = "auto"
    let act: ActivityRecorder
    let a: Activity
    var body: some View {
        let avg = a.distance / max(1, a.moving)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                TypeIcon(t: a.type)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.type.title(a.start)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    Text(a.start.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(AppLang.locale))).font(.caption).foregroundStyle(Theme.text2)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.text3)
            }.padding(14)
            HStack(alignment: .top, spacing: 8) {
                StatCell(label: L("Mesafe"), value: Fmt.km(a.distance), unit: Units.distUnit, tint: Theme.cDist)
                StatCell(label: L("Süre"), value: Fmt.dur(a.moving), tint: Theme.cTime)
                if a.type.pace { StatCell(label: L("Tempo"), value: Fmt.pace(avg), unit: Units.paceUnit, tint: Theme.cPace) }
                else { StatCell(label: L("Hız"), value: Fmt.num(Units.speed(avg), 1), unit: Units.speedUnit, tint: Theme.cPace) }
            }.padding(.horizontal, 14).padding(.bottom, 12)
            if a.manual == true {
                Label(L("Elle girildi"), systemImage: "square.and.pencil").font(.caption.weight(.semibold)).foregroundStyle(Theme.text3)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 14)
            } else {
                RouteThumb(act: act, a: a).frame(height: 150)
            }
        }
        .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

// MARK: Tam ekran kayıt

struct RecordScreen: View {
    @AppStorage("canShare") private var canShare = false
    @AppStorage("units") private var unitsPref = "metric"   // birim değişince ekran yenilensin
    @AppStorage("lang") private var langPref = "auto"
    @EnvironmentObject var model: AppModel
    @ObservedObject var act: ActivityRecorder
    @ObservedObject var health: HealthManager
    let done: (Activity?) -> Void
    @State private var cam: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var confirmEnd = false
    @State private var showGoPro = false
    @AppStorage("keepAwake") private var keepAwake = false
    @State private var collapsed = false


    var body: some View {
        ZStack(alignment: .bottom) {
            Map(position: $cam) {
                UserAnnotation()
                if act.route.count > 1 {
                    MapPolyline(coordinates: act.route).stroke(.black.opacity(0.5), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: act.route).stroke(act.type.color, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))   // harita uygulamanın temasını izler
            .ignoresSafeArea()

            VStack(spacing: 0) {
                if act.state == .idle {
                    HStack {
                        Button { done(nil) } label: {
                            Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                                .frame(width: 40, height: 40).background(Theme.bg.opacity(0.85), in: Circle())
                        }.buttonStyle(.plain)
                        Spacer()
                        signal
                    }.padding(.horizontal, 16).padding(.top, 8)
                } else if act.autoPaused && act.autoPause && act.state == .running {
                    badge(L("Otomatik duraklatıldı"), Theme.mid)
                } else if act.state == .paused {
                    badge(L("Duraklatıldı"), Theme.text2)
                }
                Spacer()
                panel
            }
        }
        .background(Theme.bg)
        .onAppear { act.preview() }
        .onDisappear { act.stopPreview(); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: act.state) { _, st in UIApplication.shared.isIdleTimerDisabled = keepAwake && st != .idle }
        .onChange(of: model.closeRecordFlow) { _, _ in showGoPro = false }
        .sheet(isPresented: $showGoPro) { RecordView().environmentObject(model) }
        .confirmationDialog(L("Aktivite bitirilsin mi?"), isPresented: $confirmEnd, titleVisibility: .visible) {
            Button(L("Bitir ve kaydet")) {
                if let a = act.finish() { health.save(a, points: act.readPoints(a.id)); done(a) } else { done(nil) }
            }
            Button(L("Kaydetmeden sil"), role: .destructive) { act.discard(); done(nil) }
            Button(L("Vazgeç"), role: .cancel) {}
        }
    }

    private func badge(_ t: String, _ c: Color) -> some View {
        Text(t).font(.footnote.weight(.bold)).foregroundStyle(c).padding(.horizontal, 14).padding(.vertical, 7)
            .background(Theme.bg.opacity(0.9), in: Capsule()).padding(.top, 10)
    }

    private var signal: some View {
        let acc = act.accuracy
        let (txt, col): (String, Color) = acc == nil ? (L("Konum bekleniyor"), Theme.text2) : acc! <= 10 ? (L("GPS iyi"), Theme.ok) : acc! <= 25 ? (L("GPS orta"), Theme.mid) : (L("GPS zayıf"), Theme.err)
        return HStack(spacing: 6) { Circle().fill(col).frame(width: 8, height: 8); Text(txt).font(.footnote.weight(.semibold)).foregroundStyle(Theme.text) }
            .padding(.horizontal, 12).frame(height: 34).background(Theme.bg.opacity(0.85), in: Capsule())
    }

    @ViewBuilder private var panel: some View {
        VStack(spacing: 16) {
            // Tutamaç: aşağı kaydır ya da dokun → panel küçülür, harita tam görünür; yukarı kaydır → açılır
            Capsule().fill(Theme.text3.opacity(0.7)).frame(width: 40, height: 5)
                .frame(maxWidth: .infinity, minHeight: 26).contentShape(Rectangle()).padding(.top, -12).padding(.bottom, -10)
                .onTapGesture { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { collapsed.toggle() } }
                .gesture(DragGesture(minimumDistance: 8).onEnded { v in
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        if v.translation.height > 24 { collapsed = true } else if v.translation.height < -24 { collapsed = false }
                    }
                })
                .accessibilityLabel(collapsed ? L("Paneli büyüt") : L("Paneli küçült"))
            if collapsed { compactPanel } else if act.state == .idle { idlePanel } else { livePanel }
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background(Theme.bg.opacity(0.96).clipShape(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)).ignoresSafeArea(edges: .bottom))
    }

    /// Küçültülmüş panel: harita neredeyse tam ekran; yalnızca temel bilgi ve ana düğme
    @ViewBuilder private var compactPanel: some View {
        if act.state == .idle {
            HStack(spacing: 12) {
                Image(systemName: act.type.icon).font(.system(size: 18, weight: .bold)).foregroundStyle(act.type.color)
                    .frame(width: 44, height: 44).background(act.type.color.opacity(0.16), in: Circle())
                Text(act.type.name).font(.headline).foregroundStyle(Theme.text)
                Spacer()
                Button { act.start() } label: {
                    Text(L("BAŞLA")).font(.system(size: 17, weight: .heavy, design: .rounded)).foregroundStyle(Theme.onAcc)
                        .padding(.horizontal, 28).frame(height: 48).background(act.type.color, in: Capsule())
                }.buttonStyle(.plain)
            }
        } else {
            let a = act.current
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Fmt.dur(act.moving)).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Theme.cTime)
                    Text("\(Fmt.km(a?.distance ?? 0)) \(Units.distUnit)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.cDist)
                }
                Spacer()
                if act.state == .running {
                    Button { act.pause() } label: { circle("pause.fill", fg: Theme.onAcc, bg: act.type.color, size: 56) }.buttonStyle(.plain)
                } else {
                    Button { confirmEnd = true } label: { circle("stop.fill", fg: Theme.text, bg: Theme.card2, size: 48) }.buttonStyle(.plain)
                    Button { act.resume() } label: { circle("play.fill", fg: Theme.onAcc, bg: act.type.color, size: 56) }.buttonStyle(.plain)
                }
            }
        }
    }

    /// Sesli bildirim açıklaması: türe (tempo ya da hız) ve birime göre
    private var voiceNote: String {
        switch (act.type.pace, Units.imperial) {
        case (true, false): return L("Her kilometrede süre ve tempo söylenir")
        case (true, true): return L("Her milde süre ve tempo söylenir")
        case (false, false): return L("Her kilometrede son ve ortalama hız söylenir")
        case (false, true): return L("Her milde son ve ortalama hız söylenir")
        }
    }

    private func typeChip(_ t: ActType) -> some View {
        Button { act.type = t } label: {
            VStack(spacing: 5) {
                Image(systemName: t.icon).font(.system(size: 20, weight: .bold))
                Text(t.name).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(act.type == t ? Theme.onAcc : t.color)
            .padding(.horizontal, 4)
            .frame(width: 64, height: 62)
            .background(act.type == t ? t.color : t.color.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.buttonStyle(.plain)
    }

    /// Kayıt öncesi seçenek satırı: renkli küçük simge, başlık, kısa açıklama, sağda denetim
    private func optionRow<C: View>(_ icon: String, _ title: String, _ sub: String, @ViewBuilder _ trailing: () -> C) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(act.type.color)
                .frame(width: 32, height: 32).background(act.type.color.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(sub).font(.caption).foregroundStyle(Theme.text2).lineLimit(2)
            }
            Spacer(minLength: 8)
            trailing()
        }.padding(.vertical, 10)
    }

    private var idlePanel: some View {
        VStack(spacing: 16) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ActType.sport) { typeChip($0) }
                    Rectangle().fill(Theme.line).frame(width: 1, height: 40).padding(.horizontal, 2)
                    ForEach(ActType.drive) { typeChip($0) }
                }.padding(.horizontal, 2)
            }
            Button { act.start() } label: {
                Text(L("BAŞLA")).font(.system(size: 19, weight: .bold, design: .rounded)).tracking(0.5).foregroundStyle(Theme.onAcc)
                    .frame(width: 100, height: 100).background(act.type.color, in: Circle())
                    .overlay(Circle().stroke(act.type.color.opacity(0.28), lineWidth: 6).padding(-8))
                    .shadow(color: act.type.color.opacity(0.28), radius: 14, y: 4)
            }.buttonStyle(.plain).padding(.vertical, 6)
            VStack(spacing: 0) {
                if act.type.kind.supportsAutoPause {
                    optionRow("pause.circle.fill", L("Otomatik duraklat"), L("Durunca kayıt kendiliğinden bekler")) { Toggle("", isOn: $act.autoPause).labelsHidden() }
                    Divider().overlay(Theme.line).padding(.leading, 48)
                }
                optionRow("speaker.wave.2.fill", L("Sesli bildirim"), voiceNote) { Toggle("", isOn: $act.voice).labelsHidden() }
            }
            .tint(act.type.color)
            .padding(.horizontal, 14).background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if act.type.kind.group == .drive {
                // İsteğe bağlı: GoPro ile birlikte kayıt (kamera bağlanır, GPS ile birlikte başlar; sonra videoya eklenir)
                Button { showGoPro = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "gauge.with.dots.needle.67percent").font(.title3).foregroundStyle(act.type.color).frame(width: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("GoPro ile başlat")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                            Text(L("Kamerayı bağla, GPS ile birlikte kaydet; sonra videoya göstergeleri ekle")).font(.caption).foregroundStyle(Theme.text2).multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.text3)
                    }.padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }.buttonStyle(.plain)
            }
        }
    }

    private var livePanel: some View {
        let a = act.current
        let avg = (a?.distance ?? 0) / max(1, act.moving)
        let pace = act.type.pace
        let kcal = a.flatMap { Cal.active(act.type, dist: $0.distance, moving: act.moving) }
        return VStack(spacing: 14) {
            VStack(spacing: 0) {
                Text(Fmt.dur(act.moving)).font(.system(size: 68, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Theme.text)
                Text(L("Süre")).font(.footnote.weight(.semibold)).foregroundStyle(Theme.text2)
            }
            HStack(alignment: .top, spacing: 0) {
                big(Fmt.km(a?.distance ?? 0), LF("Mesafe (%@)", Units.distUnit), Theme.cDist)
                big(pace ? Fmt.pace(act.speed ?? 0) : (act.speed.map { Fmt.num(Units.speed($0), 1) } ?? "—"), pace ? L("Anlık tempo") : LF("Hız (%@)", Units.speedUnit), Theme.cPace)
                if let k = kcal { big(Fmt.num(k), L("Kalori"), Theme.cKcal) }
                else { big(pace ? Fmt.pace(avg) : Fmt.num(Units.speed(avg), 1), pace ? L("Ort. tempo") : L("Ort. hız"), Theme.text) }
            }
            HStack(spacing: 28) {
                if act.state == .running {
                    Button { act.pause() } label: { circle("pause.fill", fg: Theme.onAcc, bg: act.type.color, size: 88) }.buttonStyle(.plain)
                } else {
                    Button { confirmEnd = true } label: { circle("stop.fill", fg: Theme.text, bg: Theme.card2, size: 72) }.buttonStyle(.plain)
                    Button { act.resume() } label: { circle("play.fill", fg: Theme.onAcc, bg: act.type.color, size: 88) }.buttonStyle(.plain)
                }
            }.padding(.top, 4)
            if act.type.kind.supportsAutoPause {
                Toggle(L("Otomatik duraklat"), isOn: $act.autoPause).font(.subheadline).foregroundStyle(Theme.text)
                    .tint(act.type.color).padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            if act.state == .running {
                Button { confirmEnd = true } label: { Text(L("Bitir")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text2).frame(height: 36) }
            }
        }
    }

    private func big(_ v: String, _ k: String, _ c: Color) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Theme.text)
            HStack(spacing: 4) {
                if c != Theme.text { Circle().fill(c).frame(width: 6, height: 6) }
                Text(k).font(.caption).foregroundStyle(Theme.text2)
            }
        }.frame(maxWidth: .infinity)
    }
    private func circle(_ icon: String, fg: Color, bg: Color, size: CGFloat) -> some View {
        Image(systemName: icon).font(.system(size: size * 0.34, weight: .bold)).foregroundStyle(fg)
            .frame(width: size, height: size).background(bg, in: Circle()).shadow(color: bg.opacity(0.4), radius: 14)
    }
}

// MARK: Özet ekranı
struct ActivityDetail: View {
    @AppStorage("canShare") private var canShare = false
    @AppStorage("units") private var unitsPref = "metric"   // birim değişince ekran yenilensin
    @AppStorage("lang") private var langPref = "auto"
    @EnvironmentObject var model: AppModel
    @ObservedObject var act: ActivityRecorder
    @ObservedObject var health: HealthManager
    private let a0: Activity
    private var a: Activity { act.activities.first { $0.id == a0.id } ?? a0 }
    init(act: ActivityRecorder, health: HealthManager, a: Activity) {
        _act = ObservedObject(wrappedValue: act); _health = ObservedObject(wrappedValue: health); a0 = a
    }
    @State private var coords: [CLLocationCoordinate2D] = []
    @State private var segs: [RouteSeg] = []
    @State private var stats = ActivityStats.empty   // bölümler, yükseklik profili, iniş, rakım (tek kaynaktan)
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 56
    @State private var steps: Int?
    @State private var stepMetrics: StepMetrics?   // adım ve mesafe yalnızca hareket aralıklarında
    @State private var cam: MapCameraPosition = .automatic
    @State private var photo = false
    @State private var videoPick = false
    @State private var showSettings = false
    @State private var confirmDel = false
    @State private var flyover = false
    @State private var editManual = false
    @Environment(\.dismiss) private var dismiss
    private var isManual: Bool { a.manual == true }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if isManual { manualHero } else { mapHero }
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        TypeIcon(t: a.type, size: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.type.title(a.start)).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                            Text(a.start.formatted(Date.FormatStyle(date: .long, time: .shortened).locale(AppLang.locale))).font(.subheadline).foregroundStyle(Theme.text2)
                        }
                    }
                    typeSuggestion
                    cutNote
                    statsPanel
                    if !isManual { detailsPanel }
                    qualityNote
                    VStack(spacing: 10) {
                        Button { photo = true } label: { Label(L("Fotoğrafa ekle"), systemImage: "photo") }.buttonStyle(AccButton(height: 52))
                        Button { if isManual { model.openVideo(mode: "card", lead: a) } else { videoPick = true } } label: { Label(L("Videoya ekle"), systemImage: "film") }.buttonStyle(GhostButton(height: 52))
                        if !isManual {
                            if coords.count > 1 { Button { flyover = true } label: { Label(L("Flyover videosu"), systemImage: "globe.europe.africa.fill") }.buttonStyle(GhostButton(height: 52)) }
                        }
                    }
                    if stats.profile.count > 2 { elevationPanel }
                    if !stats.splits.isEmpty { splitsPanel }
                    Color.clear.frame(height: 1).id("end")
                }.padding(.horizontal, 16)
            }.padding(.bottom, 24 + Theme.tabBarSpace)
        }
        .task {   // QA: fotoğraf editörü / flyover
            if QA.has("-qaPhoto") { try? await Task.sleep(nanoseconds: 3_000_000_000); photo = true }
            if QA.has("-qaFlyover") { try? await Task.sleep(nanoseconds: 3_000_000_000); flyover = true }
        }
        .task {   // QA: alt bölümü görmek için
            guard QA.has("-qaBottom") else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000); withAnimation { proxy.scrollTo("end", anchor: .bottom) }
        }
        }
        .background(Glow(color: a.type.color))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if isManual { Button { editManual = true } label: { Label(L("Düzenle"), systemImage: "pencil") } }
                    if !isManual { ShareLink(item: act.gpxURL(a)) { Label(L("GPX paylaş"), systemImage: "square.and.arrow.up") } }
                    Button(role: .destructive) { confirmDel = true } label: { Label(L("Sil"), systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .task { compute() }
        .onChange(of: unitsPref) { _, _ in compute() }
        .sheet(isPresented: $editManual) { ManualEntrySheet(act: act, editing: a) { _ in }.modifier(AppearanceScheme()) }
        .sheet(isPresented: $photo) { PhotoEditorSheet(gpx: act.gpxText(a), name: a.type.title(a.start), type: a.type.rawValue, steps: steps, kcal: Cal.active(a), lead: a,
                                       restore: QA.has("-qaStore") ? QAArt.restore(kind: a.type == .bisiklet ? 2 : (a.type == .tirmanis ? 1 : 0)) : nil).environmentObject(model) }
        .sheet(isPresented: $videoPick) {
            SourceSheet(a: a, videoOnly: true) { choice in
                videoPick = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.openVideo(mode: choice == .card ? "card" : "live", lead: a) }
            }
            .presentationDetents([.height(330), .medium]).presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSettings) { ActivitySettings(act: act, health: health).modifier(AppearanceScheme()) }
        .fullScreenCover(isPresented: $flyover) { FlyoverView(a: a, points: act.readPoints(a.id)) }
        .confirmationDialog(L("Aktivite silinsin mi? Bu işlem geri alınamaz."), isPresented: $confirmDel, titleVisibility: .visible) {
            Button(L("Sil"), role: .destructive) { act.delete(a); dismiss() }
        }
    }

    private var mapHero: some View {
        Group {
            if coords.count > 1 {
                Map(position: $cam, interactionModes: [.pan, .zoom]) {
                    MapPolyline(coordinates: coords).stroke(.black.opacity(0.55), style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                    ForEach(segs) { s in
                        MapPolyline(coordinates: s.coords).stroke(s.color, style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round))
                    }
                    Annotation("", coordinate: coords[0]) { Circle().fill(Theme.ok).frame(width: 15, height: 15).overlay(Circle().stroke(.white, lineWidth: 2.5)) }
                    Annotation("", coordinate: coords[coords.count - 1]) { Circle().fill(Theme.err).frame(width: 15, height: 15).overlay(Circle().stroke(.white, lineWidth: 2.5)) }
                }
                .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))   // harita uygulamanın temasını izler
                .frame(height: 330)
                .overlay(alignment: .bottomTrailing) {   // sol alt köşe Apple'ın harita yazısına ayrılmış
                    HStack(spacing: 8) {
                        Text(L("Yavaş")).font(.caption2.weight(.bold)).foregroundStyle(.white)   // harita her zaman koyu
                        Capsule().fill(LinearGradient(colors: [speedColor(0), speedColor(0.5), speedColor(1)], startPoint: .leading, endPoint: .trailing)).frame(width: 64, height: 6)
                        Text(L("Hızlı")).font(.caption2.weight(.bold)).foregroundStyle(.white)
                    }.padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.6), in: Capsule()).padding(12)
                }
            } else {
                Theme.card.frame(height: 220).overlay(ProgressView())
            }
        }
    }

    /// Araca binilen / hareketsiz kalınan noktada kesilmiş kayıt notu
    @ViewBuilder private var cutNote: some View {
        if let r = a.cutReason {
            Label(r == "vehicle" ? L("Araca binilen noktada kesildi.") : L("Hareketsiz kalınan noktada kesildi."), systemImage: "scissors")
                .font(.footnote).foregroundStyle(Theme.text2)
        }
    }

    /// Hıza göre daha uygun tür öneri satırı
    @ViewBuilder private var typeSuggestion: some View {
        if a.moving >= 60, let k = a.type.kind.suggested(avgSpeed: a.distance / max(1, a.moving)),
           let t = ActType.allCases.first(where: { $0.kind == k }) {
            Panel {
                HStack(spacing: 12) {
                    Image(systemName: t.icon).font(.title3.weight(.bold)).foregroundStyle(t.color)
                    Text(LF("Bu hızda %@ gibi görünüyor. Türü değiştirirsen kalori de ona göre hesaplanır.", t.name.lowercased())).font(.subheadline).foregroundStyle(Theme.text2)
                    Button(L("Değiştir")) { act.setType(a.id, to: t) }.font(.subheadline.weight(.bold)).foregroundStyle(Theme.acc).buttonStyle(.plain)
                }
            }
        }
    }

    /// GPS çok zayıfsa kullanıcı bilsin: mesafe ve rota eksik olabilir
    @ViewBuilder private var qualityNote: some View {
        if let w = a.weakPct, w >= 0.2 {
            Label(LF("GPS sinyali kaydın %%%d'inde zayıftı; mesafe ve rota gerçekten biraz farklı olabilir.", Int((w * 100).rounded())), systemImage: "antenna.radiowaves.left.and.right.slash")
                .font(.footnote).foregroundStyle(Theme.text2)
        }
    }

    private var statsPanel: some View {
        let avg = a.distance / max(1, a.moving)
        let kcal = Cal.active(a)
        return Panel {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Fmt.km(a.distance)).font(.system(size: heroSize, weight: .heavy, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Theme.text)
                    Text(Units.distUnit).font(.title3.weight(.bold)).foregroundStyle(Theme.text2)
                }
                Divider().overlay(Theme.line)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 18) {
                    StatCell(label: isManual ? L("Süre") : L("Hareket süresi"), value: Fmt.dur(a.moving), tint: Theme.cTime, big: true)
                    if let k = kcal { StatCell(label: L("Aktif kalori"), value: Fmt.num(k), unit: "kcal", tint: Theme.cKcal, big: true) }
                    else if a.type.kind.countsCalories {
                        // Kilo girilmemiş: boş değer yerine ne yapılacağı söylenir
                        Button { showSettings = true } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    Circle().fill(Theme.cKcal).frame(width: 7, height: 7)
                                    Text(L("Aktif kalori")).font(.caption.weight(.semibold)).foregroundStyle(Theme.text2)
                                }
                                Label(L("Kilonu gir"), systemImage: "plus.circle.fill").font(.headline).foregroundStyle(Theme.acc).padding(.top, 6)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                    }
                    if a.type.pace { StatCell(label: L("Ort. tempo"), value: Fmt.pace(avg), unit: Units.paceUnit, tint: Theme.cPace, big: true) }
                    else { StatCell(label: L("Ort. hız"), value: Fmt.num(Units.speed(avg), 1), unit: Units.speedUnit, tint: Theme.cPace, big: true) }
                    if !isManual {
                        StatCell(label: a.baro == true ? L("Yükseliş (barometre)") : L("Yükseliş"), value: Fmt.num(Units.elev(a.gain)), unit: Units.elevUnit, tint: Theme.cElev, big: true)
                        // Tempoda anlık GPS hızı yanıltıcı (tek sıçrama yeter): en hızlı tam km/mil gösterilir
                        if a.type.pace {
                            if let f = stats.fastest { StatCell(label: Units.imperial ? L("En hızlı mil") : L("En hızlı km"), value: Fmt.pace(f.length / max(1, f.time)), unit: Units.paceUnit, tint: Theme.cMax, big: true) }
                        } else { StatCell(label: L("Maks hız"), value: Fmt.num(Units.speed(min(a.maxSpeed, a.type.maxPlausible))), unit: Units.speedUnit, tint: Theme.cMax, big: true) }
                    }
                    if let s = steps, s > 0 { StatCell(label: L("Adım"), value: s.formatted(.number.locale(AppLang.locale)), tint: Theme.cSteps, big: true) }
                }
            }
        }
    }

    /// Ek değerler: toplam süre, iniş, rakım, kadans, adım uzunluğu (yalnızca anlamlı olanlar)
    @ViewBuilder private var detailsPanel: some View {
        let elapsed = (a.end ?? a.start).timeIntervalSince(a.start)
        let sm = stepMetrics?.plausible(run: a.type == .kosu)
        let cadOK = a.type.pace && sm != nil, strideOK = cadOK
        let hasAlt = stats.minAlt != nil && stats.maxAlt != nil
        let showElapsed = elapsed - a.moving >= 60          // duraklama yoksa aynı sayıyı tekrar gösterme
        if showElapsed || stats.descent != nil || hasAlt || cadOK || strideOK {
        Panel {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 14) {
                if showElapsed { StatCell(label: L("Toplam süre"), value: Fmt.dur(elapsed)) }
                if let d = stats.descent { StatCell(label: L("İniş"), value: Fmt.num(Units.elev(d)), unit: Units.elevUnit, tint: Theme.cElev) }
                if hasAlt, let lo = stats.minAlt, let hi = stats.maxAlt {
                    StatCell(label: L("Rakım"), value: Fmt.num(Units.elev(lo)) + "–" + Fmt.num(Units.elev(hi)), unit: Units.elevUnit, tint: Theme.cElev)
                }
                if cadOK, let c = sm?.cadence { StatCell(label: L("Kadans"), value: Fmt.num(c), unit: L("adım/dk"), tint: Theme.cSteps) }
                if strideOK, let st = sm?.stride { StatCell(label: L("Adım uzunluğu"), value: Fmt.num(Units.imperial ? st * 3.28084 : st, 2), unit: Units.imperial ? "ft" : "m", tint: Theme.cSteps) }
            }
        }
        }
    }

    private var elevationPanel: some View {
        let ys = stats.profile.map { Units.elev($0.alt) }
        let lo0 = ys.min() ?? 0, hi0 = ys.max() ?? 0
        let minSpan = Units.imperial ? 60.0 : 20.0                 // düz rotada küçük oynamalar dağ gibi görünmesin
        let pad = max(minSpan - (hi0 - lo0), 0) / 2 + (hi0 - lo0) * 0.1
        let lo = (lo0 - pad).rounded(.down), hi = (hi0 + pad).rounded(.up)
        return Panel {
            VStack(alignment: .leading, spacing: 10) {
                Label(L("Yükseklik"), systemImage: "mountain.2.fill").font(.subheadline.weight(.bold)).foregroundStyle(Theme.cElev)
                Chart(stats.profile.indices, id: \.self) { i in
                    let x = stats.profile[i].distance / Units.distDiv, y = ys[i]
                    AreaMark(x: .value(Units.distUnit, x), yStart: .value(Units.elevUnit, lo), yEnd: .value(Units.elevUnit, y))
                        .foregroundStyle(LinearGradient(colors: [Theme.cElev.opacity(0.35), Theme.cElev.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value(Units.distUnit, x), y: .value(Units.elevUnit, y)).foregroundStyle(Theme.cElev)
                }
                .chartYScale(domain: lo...hi)
                .chartXAxisLabel(Units.distUnit, alignment: .trailing)
                .chartYAxisLabel(Units.elevUnit)
                .frame(height: 140)
            }
        }
    }

    private var splitsPanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: 4) {
                Text(Units.imperial ? L("Mil bölümleri") : L("Kilometre bölümleri")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.text).padding(.bottom, 6)
                let rows = stats.splits
                let rates = rows.map { $0.time / max($0.length, 1) }
                let best = rates.min() ?? 1, worst = rates.max() ?? 1
                let fastestId = rows.filter(\.full).count >= 2 ? stats.fastest?.id : nil
                HStack {
                    Text(Units.imperial ? "Mi" : "Km").frame(width: 40, alignment: .leading)
                    Text(a.type.pace ? L("Tempo") : L("Hız")).frame(width: 84, alignment: .leading)
                    Text(L("Yükseliş")).lineLimit(1).minimumScaleFactor(0.6).frame(width: 70, alignment: .leading)
                    Spacer()
                }.font(.caption).foregroundStyle(Theme.text3)
                ForEach(rows) { s in
                    let r = s.time / max(s.length, 1)
                    let t = worst > best ? 1 - (r - best) / (worst - best) : 1
                    HStack {
                        Text(s.full ? "\(s.id)" : Fmt.num(s.length / Units.distDiv, 2)).frame(width: 40, alignment: .leading)
                        HStack(spacing: 4) {
                            Text(a.type.pace ? Fmt.pace(s.length / max(1, s.time)) : Fmt.num(Units.speed(s.length / max(1, s.time)), 1)).foregroundStyle(Theme.text)
                            if s.id == fastestId { Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(Theme.cMax).accessibilityLabel(L("En hızlı")) }
                        }.frame(width: 84, alignment: .leading)
                        Text(s.gain.map { "+" + Fmt.num(Units.elev($0)) + " " + Units.elevUnit } ?? "—").foregroundStyle(Theme.text2).frame(width: 70, alignment: .leading)
                        GeometryReader { g in
                            Capsule().fill(speedColor(1 - t)).frame(width: max(8, g.size.width * (0.35 + 0.65 * t)), height: 8).frame(maxHeight: .infinity, alignment: .center)
                        }
                    }.font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.text).frame(height: 34)
                }
            }
        }
    }

    /// Elle girilen aktivitenin üst bölümü: harita yerine sakin bir başlık
    private var manualHero: some View {
        ZStack {
            LinearGradient(colors: [a.type.color.opacity(0.30), a.type.color.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 8) {
                Image(systemName: a.type.icon).font(.system(size: 40, weight: .semibold)).foregroundStyle(a.type.color)
                Label(L("Elle girildi"), systemImage: "square.and.pencil").font(.footnote.weight(.semibold)).foregroundStyle(Theme.text2)
            }
        }.frame(height: 170)
    }

    private func compute() {
        if a.manual == true {
            // Rota yok; telefon cebindeyken sayılan adım Sağlık'tan alınır
            if a.type.pace { health.steps(from: a.start, to: a.end ?? Date()) { steps = $0 } }
            return
        }
        let pts = act.readPoints(a.id).filter { $0.ha <= 30 }
        guard pts.count > 1 else { return }
        coords = pts.map { CLLocationCoordinate2D(latitude: $0.la, longitude: $0.lo) }
        segs = routeSegments(pts)
        let lats = coords.map { $0.latitude }, lons = coords.map { $0.longitude }
        let c = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2, longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max((lats.max()! - lats.min()!) * 1.5, 0.004), longitudeDelta: max((lons.max()! - lons.min()!) * 1.5, 0.004))
        cam = .region(MKCoordinateRegion(center: c, span: span))
        if a.type.pace { health.steps(from: a.start, to: a.end ?? Date()) { steps = $0 } }
        let samples = pts.map { TrackSample(t: $0.t, lat: $0.la, lon: $0.lo, alt: $0.al, speed: $0.sp) }
        if a.type.pace {
            let mv = StepMetrics.movingIntervals(samples, stopSpeed: a.type.stopSpeed)
            health.stepBuckets(from: a.start, to: a.end ?? Date()) { stepMetrics = StepMetrics.compute(buckets: $0, moving: mv) }
        }
        stats = ActivityStats.compute(samples, totalDistance: a.distance, movingTime: a.moving, totalGain: a.gain,
                                      unit: Units.distDiv, stopSpeed: a.type.stopSpeed)
    }
}

// MARK: Fotoğraf editörü (web: aktivite sayfası)
struct PhotoEditorSheet: View {
    @AppStorage("lang") private var langPref = "auto"   // dil değişince bu ekran da yeniden çizilsin
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let gpx: String, name: String, type: String
    var steps: Int? = nil
    var kcal: Double? = nil
    var lead: Activity? = nil
    var manual: [String: Any]? { lead?.manual == true ? ["dist": lead!.distance, "moving": lead!.moving] : nil }
    /// GPS aktivitesinde editör de uygulamanın mesafe ve süresini kullansın (görseldeki değerler gönderi altındakilerle aynı olsun)
    var fix: [String: Any]? {
        guard let l = lead, l.manual != true, l.distance > 0, l.moving > 0 else { return nil }
        return ["dist": l.distance, "moving": l.moving, "gain": l.gain, "max": min(l.maxSpeed, l.type.maxPlausible)]
    }
    var replacing: ProfilePost? = nil      // profildeki bir paylaşımı düzenliyorsak: yeni görsel onun yerine geçer
    var restore: [String: Any]? = nil      // önceki editör ayarları ve kaynak fotoğraf
    @State private var editState: String?
    @State private var editPhoto: String?
    @State private var shareData: (Data, String)?
    @State private var caption = ""
    @State private var askCaption = false
    @State private var webLoaded = false
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(replacing == nil ? L("Fotoğrafa ekle") : L("Paylaşımı düzenle")).font(.headline).foregroundStyle(Theme.text)
                HStack {
                    SheetCloseButton { dismiss() }
                    Spacer()
                }
            }.padding(.horizontal, 16).frame(height: 56).background(Theme.bg)
            Divider().overlay(Theme.line)
            ActivityWeb(gpx: gpx, name: name, type: type, steps: steps, kcal: kcal, manual: manual, fix: fix, restore: restore, toVideo: { g, n in
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    if let l = lead { model.openVideo(mode: l.manual == true ? "card" : "live", lead: l) } else { model.pendingGpx = (n, g); model.openVideo(mode: "live", lead: nil) }
                }
            }, onImage: { _ in }, onProfile: { d, ext, st, ph in
                shareData = (d, ext); editState = st; editPhoto = ph; caption = replacing?.caption ?? ""; askCaption = true
            }, onLoaded: { webLoaded = true })
            .overlay { if !webLoaded { ProgressView().controlSize(.large).tint(Theme.text2) } }   // editör açılırken boş siyah ekran kalmasın
        }
        .background(Theme.bg.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .presentationDragIndicator(.visible)
        .alert(replacing == nil ? L("Açıklama ekle") : L("Açıklamayı düzenle"), isPresented: $askCaption) {
            TextField(L("İsteğe bağlı"), text: $caption)
            Button(replacing == nil ? L("Profilde paylaş") : L("Güncelle")) {
                guard let (d, ext) = shareData else { return }
                if let r = replacing { model.profile.replace(r, data: d, ext: ext, caption: caption, editState: editState, editPhoto: editPhoto) }
                else { model.profile.add(data: d, ext: ext, title: name, type: type, caption: caption, activityId: lead?.id, editState: editState, editPhoto: editPhoto) }
                model.tab = AppTab.profile; dismiss()
            }
            Button(L("Vazgeç"), role: .cancel) {}
        }
    }
}

struct ActivityWeb: UIViewRepresentable {
    let gpx: String, name: String, type: String
    var steps: Int? = nil
    var kcal: Double? = nil
    var manual: [String: Any]? = nil
    var fix: [String: Any]? = nil          // uygulamanın ölçtüğü mesafe (m) ve hareket süresi (sn)
    var restore: [String: Any]? = nil
    let toVideo: (String, String) -> Void
    var onImage: ((URL) -> Void)? = nil     // dışa aktarılan görsel (profil galerisine eklenir)
    var onProfile: ((Data, String, String?, String?) -> Void)? = nil   // L("Profilde paylaş"): ham görsel verisi + uzantı
    var onLoaded: (() -> Void)? = nil       // sayfa yüklendi (yükleniyor göstergesi kalkar)
    static let url = URL(string: "https://telemetrigo.rahimov.tr/aktivite.html?app=1")!

    func makeCoordinator() -> C { C(self) }
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.applicationNameForUserAgent = "TelemetriGoApp/1.0"
        cfg.websiteDataStore = .default()
        cfg.userContentController.add(context.coordinator, name: "tg")
        // Aktivite, sayfa açılmadan önce verilir: yükleme sırasına bağlı kalmaz (editör her seferinde açılır)
        var payload: [String: Any] = ["gpx": gpx, "name": name, "type": type, "view": "photo"]
        payload["steps"] = steps ?? NSNull()
        payload["kcal"] = kcal.map { Int($0.rounded()) } ?? NSNull()
        if let manual { payload["manual"] = manual }
        if let fix { payload["fix"] = fix }
        if let restore { payload["restore"] = restore }
        if let d = safeJSON(payload), let j = String(data: d, encoding: .utf8) {
            cfg.userContentController.addUserScript(WKUserScript(source: "window.__TG_LANG = \"\(AppLang.isEnglish ? "en" : "tr")\"; window.__TG_PENDING = \(j);", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.isOpaque = false; wv.backgroundColor = .black; wv.scrollView.backgroundColor = .black
        wv.scrollView.pinchGestureRecognizer?.isEnabled = false
        wv.scrollView.bouncesZoom = false
        context.coordinator.web = wv
        // Sunucunun önbellek kuralları geçerli: sayfa kısa süre önbellekten açılır, dosya adları sürümlü olduğu için eski kod kalmaz
        wv.load(URLRequest(url: Self.url, cachePolicy: .useProtocolCachePolicy))
        return wv
    }
    func updateUIView(_ wv: WKWebView, context: Context) {}
    static func dismantleUIView(_ wv: WKWebView, coordinator: C) { wv.configuration.userContentController.removeScriptMessageHandler(forName: "tg") }

    final class C: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WKDownloadDelegate {
        let p: ActivityWeb; weak var web: WKWebView?; private var dest: URL?
        init(_ p: ActivityWeb) { self.p = p }
        func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let b = m.body as? [String: Any] else { return }
            if b["action"] as? String == "profile", let s = b["image"] as? String, let d = Data(base64Encoded: s) {
                p.onProfile?(d, b["ext"] as? String ?? "jpg", b["state"] as? String, b["photo"] as? String); return
            }
            if b["action"] as? String == "savephoto", let s = b["image"] as? String, let d = Data(base64Encoded: s) {
                let ext = (b["ext"] as? String) == "png" ? "png" : "jpg"
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] st in
                    func reply(_ ok: Bool, _ err: String = "") {
                        let e = err.replacingOccurrences(of: "'", with: " ").replacingOccurrences(of: "\n", with: " ")
                        DispatchQueue.main.async { self?.web?.evaluateJavaScript("window.tgSaved && tgSaved(\(ok), '\(e)')") }
                    }
                    guard st == .authorized || st == .limited else { reply(false, L("Fotoğraflar izni verilmedi (Ayarlar > KROVA > Fotoğraflar)")); return }
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("KROVA-\(Int(Date().timeIntervalSince1970)).\(ext)")
                    do { try d.write(to: url, options: .atomic) } catch { reply(false, error.localizedDescription); return }
                    PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url) }) { ok, e in
                        try? FileManager.default.removeItem(at: url)
                        reply(ok, e?.localizedDescription ?? "")
                    }
                }
                return
            }
            guard b["action"] as? String == "video", let g = b["gpx"] as? String else { return }
            p.toVideo(g, b["name"] as? String ?? "aktivite.gpx")
        }
        func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) { p.onLoaded?() }
        func webView(_ w: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { p.onLoaded?() }
        func webView(_ w: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { p.onLoaded?() }
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, preferences: WKWebpagePreferences,
                     decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
            decisionHandler(a.shouldPerformDownload ? .download : .allow, preferences)
        }
        func webView(_ w: WKWebView, navigationAction: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
        func webView(_ w: WKWebView, navigationResponse: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }
        func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent(suggestedFilename.isEmpty ? "KROVA.jpg" : suggestedFilename)
            try? FileManager.default.removeItem(at: u); dest = u; completionHandler(u)
        }
        func downloadDidFinish(_ d: WKDownload) {
            guard let u = dest, let web else { return }
            p.onImage?(u)
            let vc = UIActivityViewController(activityItems: [u], applicationActivities: nil)
            vc.popoverPresentationController?.sourceView = web
            web.window?.rootViewController?.topMost.present(vc, animated: true)
        }
    }
}


// MARK: Aktivite ayarları
struct ActivitySettings: View {
    @ObservedObject var act: ActivityRecorder
    @ObservedObject var health: HealthManager
    var embedded = false      // true: Profil sekmesi (Bitti düğmesi yok)
    @EnvironmentObject var model: AppModel
    @AppStorage("showSteps") private var showSteps = true
    @AppStorage("keepAwake") private var keepAwake = false
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("units") private var units = "metric"
    @AppStorage("lang") private var lang = "auto"
    @AppStorage("profKg") private var kg = 0.0
    @AppStorage("profCm") private var cm = 0.0
    @AppStorage("goalKcal") private var goalKcal = 300.0
    @AppStorage("goalMin") private var goalMin = 30.0
    @AppStorage("goalSteps") private var goalSteps = 8000.0
    @Environment(\.dismiss) private var dismiss
    @State private var profMsg: String?
    @State private var apW = ActivityRecorder.autoPauseSetting(.yuruyus)
    @State private var apR = ActivityRecorder.autoPauseSetting(.kosu)
    @State private var apB = ActivityRecorder.autoPauseSetting(.bisiklet)
    @State private var apT = ActivityRecorder.autoPauseSetting(.tirmanis)

    private func save(_ t: ActType, _ v: Bool) {
        if act.type == t { act.autoPause = v } else { UserDefaults.standard.set(v, forKey: "autoPause2_" + t.rawValue) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    OptionTiles(selection: $appearance, tint: .orange, options: [
                        TileOption(value: "system", title: L("Sistem"), icon: "circle.lefthalf.filled"),
                        TileOption(value: "dark", title: L("Koyu"), icon: "moon.stars.fill"),
                        TileOption(value: "light", title: L("Açık"), icon: "sun.max.fill")])
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                } header: { head(L("Görünüm")) } footer: { foot(L("Video ekranı şimdilik her zaman koyu kalır.")) }

                Section {
                    OptionTiles(selection: $lang, tint: .blue, options: [
                        TileOption(value: "auto", title: L("Otomatik"), icon: "globe"),
                        TileOption(value: "tr", title: "Türkçe", emoji: "🇹🇷"),
                        TileOption(value: "en", title: "English", emoji: "🇬🇧")])
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                } header: { head(L("Dil")) } footer: { foot(L("Otomatik: telefon Türkçeyse Türkçe, değilse İngilizce. Fotoğraf ve video editörü şimdilik Türkçe kalır.")) }

                Section {
                    OptionTiles(selection: $units, tint: .green, options: [
                        TileOption(value: "metric", title: "km · m", subtitle: L("Kilometre"), icon: "ruler"),
                        TileOption(value: "imperial", title: "mi · ft", subtitle: L("Mil"), icon: "ruler.fill")])
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                } header: { head(L("Birimler")) } footer: { foot(L("Mesafe, hız, tempo ve yükseklik gösterimini değiştirir. Kayıtlar değişmez.")) }

                if FlyoverAd.privacyOptionsRequired {
                    Section {
                        Button(L("Reklam gizlilik seçenekleri")) { FlyoverAd.showPrivacyOptions() }
                    } header: { head(L("Gizlilik")) }
                    .listRowBackground(Theme.card)
                }

                Section {
                    HStack { Text(L("Kilo")); Spacer(); TextField("0", value: $kg, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80); Text("kg").foregroundStyle(Theme.text2) }
                    HStack { Text(L("Boy")); Spacer(); TextField("0", value: $cm, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80); Text("cm").foregroundStyle(Theme.text2) }
                    if HealthManager.available && health.connected {
                        Button { health.fetchProfile { w, h, msg in if let w { kg = w }; if let h { cm = h }; profMsg = msg } } label: { Label(L("Sağlık'tan al"), systemImage: "heart.fill").foregroundStyle(Theme.cKcal) }
                    }
                    if let m = profMsg { Text(m).font(.footnote).foregroundStyle(Theme.text2) }
                } header: { head(L("Vücut bilgileri")) } footer: { foot(L("Kalori hesabı için kullanılır; yalnızca bu cihazda tutulur. Aktif kalori = hareketle yakılan enerji (dinlenme enerjisi çıkarılmış), Apple Fitness'taki gibi.")) }
                .listRowBackground(Theme.card)

                Section {
                    HStack { Text(L("Kalori")); Spacer(); TextField("300", value: $goalKcal, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 80); Text("kcal").foregroundStyle(Theme.text2) }
                    HStack { Text(L("Süre")); Spacer(); TextField("30", value: $goalMin, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 80); Text(L("dk")).foregroundStyle(Theme.text2) }
                    HStack { Text(L("Adım")); Spacer(); TextField("8000", value: $goalSteps, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 80); Text(L("adım")).foregroundStyle(Theme.text2) }
                } header: { head(L("Günlük hedefler")) }
                .listRowBackground(Theme.card)

                Section {
                    Toggle(L("Yürüyüş"), isOn: $apW).onChange(of: apW) { _, v in save(.yuruyus, v) }
                    Toggle(L("Koşu"), isOn: $apR).onChange(of: apR) { _, v in save(.kosu, v) }
                    Toggle(L("Tırmanış"), isOn: $apT).onChange(of: apT) { _, v in save(.tirmanis, v) }
                    Toggle(L("Bisiklet"), isOn: $apB).onChange(of: apB) { _, v in save(.bisiklet, v) }
                } header: { head(L("Otomatik duraklat")) } footer: { foot(L("Yaklaşık 10 saniye yerinde durursan kayıt kendiliğinden bekler, yürümeye başlayınca devam eder. Yürüyüşte varsayılan kapalıdır.")) }
                .listRowBackground(Theme.card)

                Section {
                    Toggle(L("Sesli bildirim"), isOn: $act.voice)
                    if act.voice {
                        Picker(L("Sıklık"), selection: $act.voiceEvery) {
                            ForEach([1, 2, 5], id: \.self) { n in Text(LF("Her %d ", n) + Units.distUnit).tag(n) }
                        }.pickerStyle(.menu)
                    }
                    Toggle(L("Ekran açık kalsın"), isOn: $keepAwake)
                } header: { head(L("Kayıt sırasında")) } footer: { foot(L("Ekran açık kalırsa pil daha hızlı biter. Kapalıyken de kayıt sürer.")) }
                .listRowBackground(Theme.card)

                if HealthManager.available {
                    Section {
                        if health.connected {
                            Toggle(L("Adım kartını göster"), isOn: $showSteps)
                            Toggle(L("Aktiviteyi Sağlık'a kaydet"), isOn: $health.write)
                            Toggle(L("Kaloriyi de yaz (saat takıyorsan kapat)"), isOn: $health.writeEnergy).disabled(!health.write)
                            Button(L("Bağlantıyı kes"), role: .destructive) { health.disconnect() }
                        } else {
                            Button { health.connect() } label: { Label(L("Apple Sağlık'a bağlan"), systemImage: "heart.fill").foregroundStyle(Theme.acc) }
                        }
                    } header: { head(L("Apple Sağlık")) } footer: { foot(L("Adımlar yalnızca bu cihazda gösterilir. İstersen fotoğrafa ekleyeceğin değerler arasından \"Adım\"ı seçebilirsin. Erişimi iPhone Ayarlar > Sağlık > Veri Erişimi bölümünden de değiştirebilirsin.")) }
                    .listRowBackground(Theme.card)
                }

                Section {
                    Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: { Label(L("Konum izni ayarları"), systemImage: "location") }
                } header: { head(L("İzinler")) } footer: { foot(L("Kayıt ekran kilitliyken de sürsün diye konum izni \"Her zaman\" olmalı.")) }
                .listRowBackground(Theme.card)
            }
            .foregroundStyle(Theme.text)
            .tint(Theme.acc)
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .safeAreaInset(edge: .top, spacing: 0) {
                ZStack {
                    Text(embedded ? L("Profil") : L("Aktivite ayarları")).font(.headline).foregroundStyle(Theme.text)
                    if !embedded { HStack { Spacer(); Button { dismiss() } label: { Text(L("Bitti")).font(.body.weight(.semibold)).foregroundStyle(Theme.onAcc).padding(.horizontal, 16).frame(height: 36).background(Theme.acc, in: Capsule()) }.buttonStyle(.plain) } }
                }.padding(.horizontal, 16).frame(height: 56).background(Theme.bg)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .presentationDragIndicator(.visible)
    }
    private func head(_ t: String) -> some View { Text(t).foregroundStyle(Theme.text2) }
    private func foot(_ t: String) -> some View { Text(t).foregroundStyle(Theme.text3) }
}


// MARK: Ayarlarda seçenek kutucukları

struct TileOption<V: Hashable>: Identifiable {
    let value: V
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var emoji: String? = nil
    var id: V { value }
}

/// Bölümlü seçici yerine küçük simgeli seçenekler: seçili olan renkli çerçeve ve dolgu alır
struct OptionTiles<V: Hashable>: View {
    @Binding var selection: V
    var tint: Color
    let options: [TileOption<V>]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options) { o in
                let on = selection == o.value
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeOut(duration: 0.18)) { selection = o.value }
                } label: {
                    HStack(spacing: 6) {
                        if let e = o.emoji { Text(e).font(.system(size: 14)) }
                        else if let i = o.icon { Image(systemName: i).font(.system(size: 12, weight: .semibold)).foregroundStyle(on ? tint : Theme.text2) }
                        Text(o.title).font(.footnote.weight(.semibold)).foregroundStyle(on ? Theme.text : Theme.text2).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity).frame(height: 38)
                    .background(on ? tint.opacity(0.16) : Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(on ? tint : Color.clear, lineWidth: 1.5))
                }.buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Seçilen tema anında uygulanır: açık duran sayfa (sheet) kapanmayı beklemeden değişir
struct AppearanceScheme: ViewModifier {
    @AppStorage("appearance") private var appearance = "system"
    func body(content: Content) -> some View {
        content.preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
    }
}
