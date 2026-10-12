// MacAsistan uygulama simgesi üreticisi: swift design/ikon.swift <çıktı.png>
import AppKit

let N: CGFloat = 1024
// Retina'dan bağımsız, tam 1024×1024 piksel çiz
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(N), pixelsHigh: Int(N), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func renk(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

/// Dört köşeli parıltı yıldızı (kenarları içe kavisli)
func parilti(_ c: CGPoint, _ r: CGFloat, incelik: CGFloat = 0.28) -> NSBezierPath {
    let p = NSBezierPath()
    let k = r * incelik
    p.move(to: CGPoint(x: c.x, y: c.y + r))
    p.curve(to: CGPoint(x: c.x + r, y: c.y), controlPoint1: CGPoint(x: c.x + k * 0.35, y: c.y + k), controlPoint2: CGPoint(x: c.x + k, y: c.y + k * 0.35))
    p.curve(to: CGPoint(x: c.x, y: c.y - r), controlPoint1: CGPoint(x: c.x + k, y: c.y - k * 0.35), controlPoint2: CGPoint(x: c.x + k * 0.35, y: c.y - k))
    p.curve(to: CGPoint(x: c.x - r, y: c.y), controlPoint1: CGPoint(x: c.x - k * 0.35, y: c.y - k), controlPoint2: CGPoint(x: c.x - k, y: c.y - k * 0.35))
    p.curve(to: CGPoint(x: c.x, y: c.y + r), controlPoint1: CGPoint(x: c.x - k, y: c.y + k * 0.35), controlPoint2: CGPoint(x: c.x - k * 0.35, y: c.y + k))
    p.close()
    return p
}

// 1) Gövde: Apple ızgarası — 824 pt kare, 100 pt kenar boşluğu, gölge
let govdeRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let govde = NSBezierPath(roundedRect: govdeRect, xRadius: 185, yRadius: 185)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
renk(0x2A2370).setFill(); govde.fill()
ctx.restoreGState()

ctx.saveGState()
govde.addClip()
NSGradient(colors: [renk(0x7B61FF), renk(0x4B3BD6), renk(0x1D1F6B)], atLocations: [0, 0.5, 1], colorSpace: .sRGB)!
    .draw(in: govdeRect, angle: -60)
// Üstten yumuşak ışık
NSGradient(colors: [renk(0xFFFFFF, 0.28), renk(0xFFFFFF, 0)])!
    .draw(fromCenter: CGPoint(x: 380, y: 860), radius: 0, toCenter: CGPoint(x: 380, y: 860), radius: 620, options: [])
// Alt köşede pembe parıltı
NSGradient(colors: [renk(0xFF4FA3, 0.30), renk(0xFF4FA3, 0)])!
    .draw(fromCenter: CGPoint(x: 860, y: 140), radius: 0, toCenter: CGPoint(x: 860, y: 140), radius: 520, options: [])
ctx.restoreGState()

// 2) Konuşma balonu (beyaz, hafif gölgeli), kuyruğu sol altta
let balonRect = CGRect(x: 232, y: 330, width: 560, height: 430)
let balon = NSBezierPath(roundedRect: balonRect, xRadius: 150, yRadius: 150)
let kuyruk = NSBezierPath()
kuyruk.move(to: CGPoint(x: 330, y: 372))
kuyruk.curve(to: CGPoint(x: 268, y: 236), controlPoint1: CGPoint(x: 322, y: 300), controlPoint2: CGPoint(x: 300, y: 262))
kuyruk.curve(to: CGPoint(x: 452, y: 336), controlPoint1: CGPoint(x: 352, y: 246), controlPoint2: CGPoint(x: 420, y: 290))
kuyruk.close()
balon.append(kuyruk)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: renk(0x0B0A3A, 0.45).cgColor)
renk(0xFFFFFF).setFill(); balon.fill()
ctx.restoreGState()
ctx.saveGState()
balon.addClip()
NSGradient(colors: [renk(0xFFFFFF), renk(0xE9E6FF)])!.draw(in: CGRect(x: 232, y: 230, width: 560, height: 530), angle: -90)
ctx.restoreGState()

// 3) Balonun içinde büyük parıltı (turuncu → pembe → mor)
let buyuk = parilti(CGPoint(x: 512, y: 545), 150)
ctx.saveGState()
buyuk.addClip()
NSGradient(colors: [renk(0xFFA62B), renk(0xFF3D7F), renk(0x7A4DFF)], atLocations: [0, 0.5, 1], colorSpace: .sRGB)!
    .draw(in: CGRect(x: 362, y: 395, width: 300, height: 300), angle: -50)
ctx.restoreGState()

// 4) Küçük parıltılar: biri balonda, biri balonun dışında sağ üstte (beyaz)
let kucuk = parilti(CGPoint(x: 668, y: 655), 46)
ctx.saveGState(); kucuk.addClip()
NSGradient(colors: [renk(0xFFA62B), renk(0xFF3D7F)])!.draw(in: CGRect(x: 622, y: 609, width: 92, height: 92), angle: -50)
ctx.restoreGState()

ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 24, color: renk(0xFFFFFF, 0.9).cgColor)
renk(0xFFFFFF).setFill()
parilti(CGPoint(x: 800, y: 812), 52).fill()
renk(0xFFFFFF, 0.85).setFill()
parilti(CGPoint(x: 205, y: 805), 26).fill()
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
