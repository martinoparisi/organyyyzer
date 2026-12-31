// Icona 1024×1024: una settimana a blocchi colorati su un foglio bianco, fondo verde acqua sfumato.
// `swift tools/make-icon.swift App/Assets.xcassets/AppIcon.appiconset/icon.png` dalla radice del progetto.
import AppKit

let size = 1024
let out = CommandLine.arguments[1]
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
// fondo verde acqua sfumato, dall'alto in basso
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [rgb(0.20, 0.78, 0.80), rgb(0.04, 0.42, 0.50)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 1024), end: CGPoint(x: 0, y: 0), options: [])
func round(_ r: CGRect, _ radius: CGFloat, _ color: CGColor) {
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.setFillColor(color)
    ctx.fillPath()
}
// ombra morbida sotto il foglio
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: rgb(0, 0, 0, 0.25))
let card = CGRect(x: 150, y: 190, width: 724, height: 660)
round(card, 120, rgb(1, 1, 1))
ctx.restoreGState()
// intestazione del foglio
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: card, cornerWidth: 120, cornerHeight: 120, transform: nil))
ctx.clip()
ctx.setFillColor(rgb(0.05, 0.45, 0.52))
ctx.fill(CGRect(x: card.minX, y: card.maxY - 140, width: card.width, height: 140))
ctx.restoreGState()
// sette colonne con i blocchi del giorno
let body = CGRect(x: card.minX + 46, y: card.minY + 50, width: card.width - 92, height: card.height - 140 - 90)
let colW = body.width / 7
let teal = rgb(0.13, 0.66, 0.71), orange = rgb(1.0, 0.60, 0.22), pink = rgb(0.97, 0.38, 0.54),
    purple = rgb(0.52, 0.44, 0.95), yellow = rgb(1.0, 0.78, 0.20)
let blocks: [[(Double, Double, CGColor)]] = [
    [(0.0, 0.36, teal), (0.52, 0.82, orange)],
    [(0.14, 0.58, pink)],
    [(0.0, 0.26, orange), (0.38, 0.80, teal)],
    [(0.22, 0.46, purple), (0.60, 1.0, teal)],
    [(0.04, 0.50, teal)],
    [(0.30, 0.72, yellow)],
    [(0.56, 0.88, pink)],
]
for (c, list) in blocks.enumerated() {
    for (a, b, color) in list {
        let x = body.minX + CGFloat(c) * colW + 7
        let top = body.maxY - CGFloat(a) * body.height
        let bottom = body.maxY - CGFloat(b) * body.height
        round(CGRect(x: x, y: bottom, width: colW - 14, height: top - bottom), 18, color)
    }
}
try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
