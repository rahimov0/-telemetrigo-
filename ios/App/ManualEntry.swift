import SwiftUI
import KrovaCore

/// "Aktivite gir": koşu bandı, saatten ya da başka bir uygulamadan gelen bilgi, açılmayı unutulan kayıt.
/// Rota olmadığı için haritaya ve alan oyununa girmez, Apple Sağlık'a yazılmaz.
struct ManualEntrySheet: View {
    @ObservedObject var act: ActivityRecorder
    var editing: Activity? = nil
    var onSaved: (Activity) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("units") private var unitsPref = "metric"

    @State private var type: ActType = .kosu
    @State private var start = Date().addingTimeInterval(-30 * 60)
    @State private var hours = ""
    @State private var minutes = "30"
    @State private var dist = ""
    @State private var kcal = ""
    @State private var loaded = false
    @FocusState private var focus: Field?
    private enum Field { case h, m, d, k }

    private func num(_ s: String) -> Double? { Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
    private var durationSec: Double { (Double(hours) ?? 0) * 3600 + (Double(minutes) ?? 0) * 60 }
    private var distanceM: Double { (num(dist) ?? 0) * Units.distDiv }

    /// Girişin neden kaydedilemediği (boşsa kaydedilebilir)
    private var problem: String? {
        if durationSec < 60 { return nil }   // henüz doldurulmadı: sessizce kapalı
        if durationSec > 24 * 3600 { return L("Süre 24 saatten uzun olamaz.") }
        if !hours.isEmpty, Int(hours) == nil { return L("Süreyi sayı olarak yaz.") }
        if !minutes.isEmpty, Int(minutes) == nil { return L("Süreyi sayı olarak yaz.") }
        if (Double(minutes) ?? 0) >= 60 { return L("Dakika 0–59 olmalı.") }
        if start.addingTimeInterval(durationSec) > Date().addingTimeInterval(60) { return L("Gelecekte bir aktivite girilemez.") }
        if distanceM > 0, distanceM / durationSec > type.kind.maxPlausibleSpeed { return L("Bu süre ve mesafeye göre hız çok yüksek görünüyor.") }
        if !kcal.isEmpty, num(kcal) == nil || (num(kcal) ?? 0) < 0 || (num(kcal) ?? 0) > 6000 { return L("Kalori 0–6000 arasında olmalı.") }
        return nil
    }
    private var canSave: Bool { durationSec >= 60 && distanceM >= 10 && problem == nil && (Int(hours.isEmpty ? "0" : hours) != nil) && (Int(minutes.isEmpty ? "0" : minutes) != nil) }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: editing == nil ? L("Aktivite gir") : L("Aktiviteyi düzenle"), close: { dismiss() }) {
                SheetSaveButton(enabled: canSave) { save() }
            }
            ScrollView {
                VStack(spacing: 18) {
                    typeRow
                    card {
                        row(L("Başlangıç")) {
                            DatePicker("", selection: $start, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                                .labelsHidden().environment(\.locale, AppLang.locale)
                        }
                        Divider().overlay(Theme.line)
                        row(L("Süre")) {
                            HStack(spacing: 6) {
                                field($hours, "0", .h); Text(L("sa")).foregroundStyle(Theme.text2)
                                field($minutes, "30", .m); Text(L("dk")).foregroundStyle(Theme.text2)
                            }
                        }
                        Divider().overlay(Theme.line)
                        row(L("Mesafe")) {
                            HStack(spacing: 6) { field($dist, "0", .d, decimal: true, width: 76); Text(Units.distUnit).foregroundStyle(Theme.text2) }
                        }
                        Divider().overlay(Theme.line)
                        row(L("Kalori")) {
                            HStack(spacing: 6) { field($kcal, L("isteğe bağlı"), .k, decimal: true, width: 96); Text("kcal").foregroundStyle(Theme.text2) }
                        }
                    }
                    if let p = problem { Text(p).font(.footnote).foregroundStyle(Theme.err).frame(maxWidth: .infinity, alignment: .leading) }
                    Text(L("Elle girilen aktiviteler haritaya ve alan oyununa girmez; Apple Sağlık'a yazılmaz. Kalori boşsa kilona göre tahmin edilir."))
                        .font(.footnote).foregroundStyle(Theme.text3).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(16).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Theme.bg.ignoresSafeArea())
        .onAppear {
            guard !loaded else { return }; loaded = true
            if let e = editing {
                type = e.type; start = e.start
                let s = Int(e.moving.rounded()); hours = s >= 3600 ? "\(s / 3600)" : ""; minutes = "\(s / 60 % 60)"
                dist = Fmt.num(e.distance / Units.distDiv, 2); kcal = e.kcalManual.map { Fmt.num($0, 0) } ?? ""
            }
        }
    }

    private var typeRow: some View {
        HStack(spacing: 8) {
            ForEach(ActType.sport) { t in
                Button { type = t } label: {
                    VStack(spacing: 5) {
                        Image(systemName: t.icon).font(.system(size: 20, weight: .bold))
                        Text(t.name).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(type == t ? Theme.onAcc : t.color)
                    .frame(maxWidth: .infinity).frame(height: 64)
                    .background(type == t ? t.color : t.color.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }.buttonStyle(.plain)
            }
        }
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) { c() }
            .padding(.horizontal, 14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private func row<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack { Text(t).foregroundStyle(Theme.text); Spacer(minLength: 8); c() }.font(.subheadline).frame(minHeight: 48)
    }
    private func field(_ b: Binding<String>, _ ph: String, _ f: Field, decimal: Bool = false, width: CGFloat = 48) -> some View {
        TextField(ph, text: b).keyboardType(decimal ? .decimalPad : .numberPad).multilineTextAlignment(.trailing)
            .focused($focus, equals: f).frame(width: width).foregroundStyle(Theme.text).monospacedDigit()
            .padding(.vertical, 6).padding(.horizontal, 8).background(Theme.card2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func save() {
        guard canSave else { return }
        let k = num(kcal).flatMap { $0 > 0 ? $0 : nil }
        let a = act.saveManual(id: editing?.id, type: type, start: start, duration: durationSec, distance: distanceM, kcal: k)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onSaved(a)
        dismiss()
    }
}
