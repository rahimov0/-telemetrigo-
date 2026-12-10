import UIKit

/// Yalnızca simülatör mağaza görselleri (-qaStore): üretilmiş manzara görüntüleri. Normal açılışta kullanılmaz.
enum QAArt {
    /// 0 gün doğumu + deniz, 1 orman + sis, 2 gün batımı + dağ
    static func scene(_ k: Int, size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { ctx in
            let c = ctx.cgContext, W = size.width, H = size.height
            func col(_ r: Double, _ g: Double, _ b: Double) -> UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }
            let skies: [[UIColor]] = [
                [col(0.13, 0.20, 0.45), col(0.93, 0.45, 0.45), col(1.0, 0.76, 0.45)],
                [col(0.38, 0.62, 0.78), col(0.72, 0.86, 0.86), col(0.95, 0.93, 0.80)],
                [col(0.20, 0.14, 0.40), col(0.85, 0.32, 0.42), col(1.0, 0.64, 0.30)],
            ]
            let sk = skies[k % 3]
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: sk.map { $0.cgColor } as CFArray, locations: [0, 0.55, 1])!
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H * 0.7), options: [.drawsAfterEndLocation])
            // güneş
            let sx = W * [0.68, 0.30, 0.55][k % 3], sy = H * [0.52, 0.34, 0.50][k % 3], sr = W * 0.13
            for i in stride(from: 6, to: 0, by: -1) {
                c.setFillColor(UIColor(white: 1, alpha: 0.05 * Double(7 - i)).cgColor)
                c.fillEllipse(in: CGRect(x: sx - sr * Double(i) * 0.7, y: sy - sr * Double(i) * 0.7, width: sr * Double(i) * 1.4, height: sr * Double(i) * 1.4))
            }
            c.setFillColor(UIColor(white: 1, alpha: 0.95).cgColor)
            c.fillEllipse(in: CGRect(x: sx - sr, y: sy - sr, width: sr * 2, height: sr * 2))
            func ridge(_ base: Double, _ amp: Double, _ f: Double, _ ph: Double, _ color: UIColor) {
                c.setFillColor(color.cgColor)
                c.move(to: CGPoint(x: 0, y: H))
                var x = 0.0
                while x <= W + 6 {
                    let y = H * base - amp * (0.6 * sin(x / W * f + ph) + 0.3 * sin(x / W * f * 2.3 + ph * 1.7) + 0.1 * sin(x / W * f * 5 + ph))
                    c.addLine(to: CGPoint(x: x, y: y)); x += 6
                }
                c.addLine(to: CGPoint(x: W, y: H)); c.closePath(); c.fillPath()
            }
            switch k % 3 {
            case 0:   // deniz
                let sea = [col(0.10, 0.22, 0.42), col(0.30, 0.45, 0.62)]
                let sg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: sea.map { $0.cgColor } as CFArray, locations: [0, 1])!
                c.saveGState(); c.clip(to: CGRect(x: 0, y: H * 0.58, width: W, height: H * 0.42))
                c.drawLinearGradient(sg, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: H * 0.58), options: []); c.restoreGState()
                for i in 0..<14 {
                    c.setFillColor(UIColor(white: 1, alpha: 0.35 - Double(i) * 0.02).cgColor)
                    let w = sr * (1.6 - Double(i) * 0.09)
                    c.fill(CGRect(x: sx - w / 2, y: H * 0.585 + Double(i) * 26, width: w, height: 6))
                }
                ridge(0.60, 40, 5, 1.0, col(0.14, 0.17, 0.30))
            case 1:   // orman
                ridge(0.62, 90, 4, 0.4, col(0.55, 0.72, 0.68))
                ridge(0.70, 80, 5, 2.1, col(0.33, 0.55, 0.50))
                ridge(0.80, 70, 6, 3.3, col(0.16, 0.36, 0.33))
                ridge(0.92, 50, 7, 0.9, col(0.07, 0.20, 0.18))
            default:  // dağ
                ridge(0.58, 150, 3, 0.8, col(0.45, 0.28, 0.48))
                ridge(0.70, 120, 4, 2.6, col(0.30, 0.18, 0.38))
                ridge(0.84, 90, 5, 1.5, col(0.15, 0.10, 0.26))
            }
        }
    }

    /// Gönderi görüntüsü: manzara + alt kartta başlık ve değerler (profilde paylaşılan görüntü gibi)
    static func post(_ k: Int, title: String, km: String, time: String, pace: String) -> UIImage {
        let size = CGSize(width: 1080, height: 1350)
        let base = scene(k, size: size)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            base.draw(at: .zero)
            let c = ctx.cgContext
            let card = CGRect(x: 60, y: 940, width: 960, height: 350)
            c.setFillColor(UIColor(white: 0, alpha: 0.38).cgColor)
            c.addPath(UIBezierPath(roundedRect: card, cornerRadius: 44).cgPath); c.fillPath()
            func text(_ s: String, _ size: CGFloat, _ w: UIFont.Weight, _ at: CGPoint, _ a: CGFloat = 1) {
                (s as NSString).draw(at: at, withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: w), .foregroundColor: UIColor(white: 1, alpha: a)])
            }
            text(title, 46, .semibold, CGPoint(x: 100, y: 975), 0.9)
            text(km, 150, .heavy, CGPoint(x: 96, y: 1030))
            text("km", 52, .semibold, CGPoint(x: 96 + CGFloat(km.count) * 82 + 14, y: 1120), 0.8)
            text(time, 54, .bold, CGPoint(x: 100, y: 1210))
            text(pace, 54, .bold, CGPoint(x: 420, y: 1210))
            // basit rota çizgisi
            c.setStrokeColor(UIColor(red: 1, green: 0.55, blue: 0.2, alpha: 1).cgColor); c.setLineWidth(10); c.setLineCap(.round); c.setLineJoin(.round)
            let o = CGPoint(x: 700, y: 1000)
            c.move(to: CGPoint(x: o.x, y: o.y + 230))
            for i in 0...40 { let t = Double(i) / 40; c.addLine(to: CGPoint(x: o.x + 270 * t + 40 * sin(t * 9), y: o.y + 230 - 200 * t - 60 * sin(t * 5 + Double(k)))) }
            c.strokePath()
        }
    }

    /// Fotoğraf editörü için: kaynak fotoğraf + önceki ayarlar biçiminde "restore"
    static func restore(kind: Int) -> [String: Any]? {
        guard let d = scene(kind, size: CGSize(width: 1200, height: 1600)).jpegData(compressionQuality: 0.85) else { return nil }
        return ["photo": d.base64EncodedString(), "state": ["tpl": "rota", "fmt": "4:5", "mapStyle": "yok"]]
    }
}
