import SwiftUI
import KrovaCore

/// Aktiviteden fotoğraf/video ekleme seçenekleri ve video editörü kapağı (eski Stüdyo sekmesinden taşındı)
enum SourceChoice { case photo, card, live }

/// "Bu aktiviteyle ne yapalım?" iki adımlı seçim: Fotoğraf / Video → Kart / Canlı veri
struct SourceSheet: View {
    @AppStorage("lang") private var langPref = "auto"   // dil değişince bu ekran da yeniden çizilsin
    let a: Activity
    var videoOnly = false
    let pick: (SourceChoice) -> Void
    @State private var step = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if step == 1 && !videoOnly {
                    Button { withAnimation(.easeOut(duration: 0.15)) { step = 0 } } label: { Image(systemName: "chevron.left").font(.body.weight(.semibold)) }
                        .foregroundStyle(Theme.text2)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(step == 0 ? "Ne ekleyelim?" : L("Videoya nasıl eklensin?")).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                    Text(a.type.title(a.start)).font(.subheadline).foregroundStyle(Theme.text2)
                }
                Spacer()
            }.padding(.top, 22)
            if step == 0 {
                option("photo.on.rectangle.angled", L("Fotoğrafa ekle"), L("Rota ve değerlerle paylaşılabilir görsel"), Theme.acc) { pick(.photo) }
                option("film.stack.fill", L("Videoya ekle"), L("Kart ya da canlı veri"), ActType.motor.color) { withAnimation(.easeOut(duration: 0.15)) { step = 1 } }
            } else {
                option("rectangle.on.rectangle.angled", L("Aktivite kartı"), L("Rota ve değerler sabit kart olarak belirir; hangi saniyede ve ne kadar süre kalacağını sen seçersin"), Theme.acc) { pick(.card) }
                option("speedometer", L("Canlı veri"), L("Hız, rota ve eğim göstergeleri videoyla birlikte akar"), ActType.motor.color) { pick(.live) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18).background(Theme.bg.ignoresSafeArea())
        .onAppear { if videoOnly { step = 1 } }
    }

    private func option(_ icon: String, _ title: String, _ sub: String, _ tint: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 48, height: 48).background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(Theme.text)
                    Text(sub).font(.caption).foregroundStyle(Theme.text2).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.text3)
            }
            .padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }.buttonStyle(.plain)
    }
}


/// Video editörü sayfası (Stüdyo ve Özet'ten aynı yerden açılır)
struct VideoRoute: Identifiable { let id = UUID(); var mode: String; var lead: Activity? }

struct VideoCover: View {
    @AppStorage("lang") private var langPref = "auto"   // dil değişince bu ekran da yeniden çizilsin
    @EnvironmentObject var model: AppModel
    let v: VideoRoute
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { model.videoRoute = nil } label: {
                    Text(L("Kapat")).font(.body.weight(.medium)).foregroundStyle(.white).padding(.horizontal, 14).frame(height: 34)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                Spacer()
                Text(v.mode == "card" ? L("Aktivite kartı") : L("Canlı veri")).font(.headline).foregroundStyle(.white)
                Spacer()
                Color.clear.frame(width: 66, height: 1)
            }.padding(.horizontal, 16).padding(.vertical, 8)
            VideoTab(mode: v.mode, lead: v.lead).environmentObject(model)
        }.background(Color.black.ignoresSafeArea())
    }
}
