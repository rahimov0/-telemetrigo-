import SwiftUI
import PhotosUI

/// Kırpılacak bir görsel isteği (profil fotoğrafı ya da kapak)
struct CropRequest: Identifiable {
    enum Kind { case avatar, cover }
    let id = UUID()
    let image: UIImage
    let kind: Kind
}

/// Çerçevenin içinde sürükle ve yakınlaştır; çerçevede görünen kısım kaydedilir.
struct ImageCropSheet: View {
    let image: UIImage
    let aspect: CGFloat          // genişlik / yükseklik
    let circle: Bool
    let outWidth: CGFloat
    var onDone: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero

    private func geometry(_ w: CGFloat) -> (fw: CGFloat, fh: CGFloat) {
        let fw = circle ? min(w - 48, 320) : w - 32
        return (fw, fw / aspect)
    }
    private func baseScale(_ fw: CGFloat, _ fh: CGFloat) -> CGFloat { max(fw / image.size.width, fh / image.size.height) }
    private func clampOffset(_ o: CGSize, s: CGFloat, fw: CGFloat, fh: CGFloat) -> CGSize {
        let mx = max(0, (image.size.width * s - fw) / 2), my = max(0, (image.size.height * s - fh) / 2)
        return CGSize(width: min(max(o.width, -mx), mx), height: min(max(o.height, -my), my))
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: circle ? L("Profil fotoğrafı") : L("Kapak fotoğrafı"), close: { dismiss() }) {
                Button { done() } label: {
                    Text(L("Bitti")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAcc)
                        .padding(.horizontal, 16).frame(height: 36).background(Theme.acc, in: Capsule())
                }.buttonStyle(.plain)
            }
            GeometryReader { geo in
                let g = geometry(geo.size.width)
                let s0 = baseScale(g.fw, g.fh)
                let cur = min(max(scale * pinch, 1), 6)
                let s = s0 * cur
                let off = clampOffset(CGSize(width: offset.width + drag.width, height: offset.height + drag.height), s: s, fw: g.fw, fh: g.fh)
                ZStack {
                    Image(uiImage: image).resizable()
                        .frame(width: image.size.width * s, height: image.size.height * s)
                        .offset(off)
                        .frame(width: g.fw, height: g.fh).clipped()
                        .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
                        .overlay((circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous))).stroke(Color.white.opacity(0.35), lineWidth: 1))
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture().updating($drag) { v, st, _ in st = v.translation }
                        .onEnded { v in
                            let c = min(max(scale, 1), 6)
                            offset = clampOffset(CGSize(width: offset.width + v.translation.width, height: offset.height + v.translation.height), s: s0 * c, fw: g.fw, fh: g.fh)
                        }
                        .simultaneously(with: MagnifyGesture().updating($pinch) { v, st, _ in st = v.magnification }
                            .onEnded { v in
                                scale = min(max(scale * v.magnification, 1), 6)
                                offset = clampOffset(offset, s: s0 * scale, fw: g.fw, fh: g.fh)
                            })
                )
            }
            Text(L("Sürükle ve yakınlaştır"))
                .font(.footnote).foregroundStyle(Theme.text3).padding(.bottom, 24)
        }
        .background(Color.black.ignoresSafeArea())
    }

    private func done() {
        // Görünen çerçeveyi gerçek görselden keserek üretir
        let w = UIScreen.main.bounds.width
        let g = geometry(w)
        let s0 = baseScale(g.fw, g.fh)
        let sc = min(max(scale, 1), 6)
        let s = s0 * sc
        let off = clampOffset(offset, s: s, fw: g.fw, fh: g.fh)
        let x0 = ((image.size.width * s - g.fw) / 2 - off.width) / s      // görselde çerçevenin sol kenarı
        let y0 = ((image.size.height * s - g.fh) / 2 - off.height) / s
        let k = outWidth / (g.fw / s)
        let outSize = CGSize(width: outWidth, height: (outWidth / aspect).rounded())
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let out = UIGraphicsImageRenderer(size: outSize, format: fmt).image { _ in
            image.draw(in: CGRect(x: -x0 * k, y: -y0 * k, width: image.size.width * k, height: image.size.height * k))
        }
        onDone(out)
        dismiss()
    }
}

/// Seçilen fotoğrafı yükler (kırpmaya hazır)
func loadPickedImage(_ item: PhotosPickerItem) async -> UIImage? {
    guard let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) else { return nil }
    // Çok büyük görselleri belleği şişirmeden 2400 px'e indir
    let m = max(img.size.width, img.size.height)
    guard m > 2400 else { return img }
    let r = 2400 / m
    let size = CGSize(width: img.size.width * r, height: img.size.height * r)
    let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
    return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
}
