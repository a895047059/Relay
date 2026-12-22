import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Relay iOS App Icon (1024x1024 opaque sRGB PNG, no alpha channel).
// Faithfully reproduces Scripts/Icon.swift stacked glass terminals on full-bleed iOS canvas.
let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Apps/iOS/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((rgb >> 16) & 255) / 255,
        green: CGFloat((rgb >> 8) & 255) / 255,
        blue: CGFloat(rgb & 255) / 255,
        alpha: alpha
    )
}

func isolated(_ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

func glass(_ path: NSBezierPath, _ colors: [NSColor], _ angle: CGFloat) {
    NSGradient(colors: colors)!.draw(in: path, angle: angle)
}

func rim(_ path: NSBezierPath, width: CGFloat, strength: CGFloat) {
    isolated {
        path.addClip()
        let c = NSGraphicsContext.current!.cgContext
        c.addPath(path.cgPath)
        c.setLineWidth(width * 2)
        c.replacePathWithStrokedPath()
        c.clip()
        glass(path, [color(0xffffff, 0.18), color(0xffffff, 0.04), color(0xffffff, strength)], 72)
    }
}

let size = 1024
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
guard let cg = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: size * 4,
    space: colorSpace,
    bitmapInfo: bitmapInfo.rawValue
) else {
    fatalError("Failed to create CGContext")
}

let nsCtx = NSGraphicsContext(cgContext: cg, flipped: false)
NSGraphicsContext.current = nsCtx

func shade(_ path: NSBezierPath, _ tint: NSColor, _ dy: CGFloat, _ radius: CGFloat) {
    isolated {
        cg.setShadow(offset: CGSize(width: 0, height: -dy), blur: radius, color: tint.cgColor)
        tint.setFill()
        path.fill()
    }
}

// Full-bleed iOS backdrop matching Relay macOS base gradient
let full = NSBezierPath(rect: CGRect(x: 0, y: 0, width: 1024, height: 1024))
glass(full, [color(0xd2d6ea), color(0xedeff8), color(0xffffff)], 83)
isolated {
    full.addClip()
    glass(full, [color(0xffffff, 0.35), color(0xffffff, 0), color(0xb4bddc, 0.28)], -28)
    let foot = NSGradient(colors: [color(0x6a739b, 0.22), color(0x939bb9, 0)])!
    foot.draw(from: CGPoint(x: 512, y: 0), to: CGPoint(x: 512, y: 90), options: [])
}

// Scale up slightly to fill iOS icon optically well (macOS icon had 98pt outer margin)
cg.translateBy(x: 512, y: 512)
cg.scaleBy(x: 1.14, y: 1.14)
cg.translateBy(x: -512, y: -512)

let back = NSBezierPath(roundedRect: CGRect(x: 174, y: 340, width: 580, height: 429), xRadius: 63, yRadius: 63)
shade(back, color(0x4254bd, 0.39), 15, 32)
glass(back, [color(0xa9d1ff), color(0x699bff), color(0x5371ed)], -17)
glass(back, [color(0xb3baff, 0.06), color(0x4251e4, 0.17), color(0xd6ecff, 0.46)], 90)
rim(back, width: 6, strength: 0.92)

let pane = NSBezierPath(roundedRect: CGRect(x: 264, y: 254, width: 584, height: 431), xRadius: 64, yRadius: 64)
shade(pane, color(0x5232dc, 0.53), 29, 58)
shade(pane, color(0x3826ca, 0.44), 9, 17)
glass(pane, [color(0x534efb), color(0x4231e6), color(0x7239ff)], 9)
isolated {
    pane.addClip()
    glass(back, [color(0x382ade, 0.1), color(0x291cc4, 0.25)], -14)
    let glow = NSGradient(colors: [color(0xbda5ff, 0.54), color(0x9473ff, 0.18), color(0x997eff, 0)])!
    glow.draw(from: CGPoint(x: 512, y: 254), to: CGPoint(x: 512, y: 410), options: [])
    glass(pane, [color(0xf6f6ff, 0.18), color(0xbcabff, 0), color(0xebe2ff, 0.10)], -50)
}
rim(pane, width: 6, strength: 0.83)

let prompt = NSBezierPath()
prompt.move(to: CGPoint(x: 369, y: 548))
prompt.line(to: CGPoint(x: 473, y: 478))
prompt.line(to: CGPoint(x: 369, y: 408))
prompt.lineWidth = 30
prompt.lineJoinStyle = .round
prompt.lineCapStyle = .square
let cursor = CGRect(x: 522, y: 396, width: 120, height: 30)
isolated {
    cg.setShadow(offset: .zero, blur: 12, color: color(0xffffff, 0.34).cgColor)
    NSColor.white.set()
    prompt.stroke()
    NSBezierPath(roundedRect: cursor, xRadius: 4, yRadius: 4).fill()
}

guard let image = cg.makeImage() else { fatalError("Failed to create CGImage") }
let outURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("Failed to create destination")
}
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else {
    fatalError("Failed to write PNG")
}
print("Generated opaque icon at \(outputPath)")
