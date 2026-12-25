// Draws the icon of the app: a lamp that is lit, at night.
// Usage: swift make-icon.swift Resources/Assets.xcassets/AppIcon.appiconset/icon.png
import AppKit

let size = 1024
let context = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

let middle = CGPoint(x: 512, y: 512)
context.setFillColor(color(0x0D1B2E))
context.fill(CGRect(x: 0, y: 0, width: size, height: size))

// Two streets crossing behind the lamp.
context.setStrokeColor(color(0x24395A))
context.setLineWidth(58)
context.move(to: CGPoint(x: -40, y: 250))
context.addCurve(to: CGPoint(x: 1064, y: 400), control1: CGPoint(x: 300, y: 360), control2: CGPoint(x: 700, y: 210))
context.move(to: CGPoint(x: 300, y: -40))
context.addCurve(to: CGPoint(x: 760, y: 1064), control1: CGPoint(x: 330, y: 360), control2: CGPoint(x: 720, y: 640))
context.strokePath()

let glow = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    colors: [color(0xFFC02E, 0.75), color(0xFFB300, 0.28), color(0xFFB300, 0)] as CFArray, locations: [0.3, 0.62, 1]
)!
context.drawRadialGradient(glow, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: 470, options: [])

context.setFillColor(color(0xFFFFFF))
context.fillEllipse(in: CGRect(x: 512 - 218, y: 512 - 218, width: 436, height: 436))
context.setFillColor(color(0xFFC02E))
context.fillEllipse(in: CGRect(x: 512 - 186, y: 512 - 186, width: 372, height: 372))

let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
try png.write(to: URL(filePath: CommandLine.arguments[1]))
