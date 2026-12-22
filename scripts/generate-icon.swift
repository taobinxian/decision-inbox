import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputICNSPath = CommandLine.arguments[1]
let fm = FileManager.default
let tempIconset = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("DecisionInbox-\(UUID().uuidString).iconset", isDirectory: true)

try fm.createDirectory(at: tempIconset, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tempIconset) }

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        NSGraphicsContext.restoreGraphicsState()
        return nil
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Subtle drop shadow for larger sizes
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.04, color: NSColor.black.withAlphaComponent(0.25).cgColor)
    ctx.addPath(path)
    ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.18, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient background
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let colors = [
        NSColor(calibratedRed: 0.13, green: 0.17, blue: 0.28, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.14, alpha: 1.0).cgColor
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
    }

    // Soft top glow
    let glowColors = [
        NSColor(calibratedRed: 0.35, green: 0.52, blue: 0.96, alpha: 0.28).cgColor,
        NSColor(calibratedRed: 0.35, green: 0.52, blue: 0.96, alpha: 0.0).cgColor
    ] as CFArray
    if let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0.0, 1.0]) {
        let center = CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.15)
        ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: rect.width * 0.65, options: [])
    }
    ctx.restoreGState()

    // Thin inner border
    ctx.addPath(path)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.strokePath()

    // Inbox tray shape
    let trayW = s * 0.54
    let trayH = s * 0.34
    let trayX = (s - trayW) / 2
    let trayY = s * 0.25
    let trayPath = CGMutablePath()
    let r = s * 0.06
    let notchW = s * 0.18
    let notchDepth = s * 0.075
    trayPath.move(to: CGPoint(x: trayX, y: trayY + trayH * 0.52))
    trayPath.addLine(to: CGPoint(x: s / 2 - notchW / 2, y: trayY + trayH * 0.52))
    trayPath.addCurve(
        to: CGPoint(x: s / 2 + notchW / 2, y: trayY + trayH * 0.52),
        control1: CGPoint(x: s / 2 - notchW * 0.22, y: trayY + trayH * 0.52 - notchDepth * 1.4),
        control2: CGPoint(x: s / 2 + notchW * 0.22, y: trayY + trayH * 0.52 - notchDepth * 1.4)
    )
    trayPath.addLine(to: CGPoint(x: trayX + trayW, y: trayY + trayH * 0.52))
    trayPath.addLine(to: CGPoint(x: trayX + trayW, y: trayY + r))
    trayPath.addArc(tangent1End: CGPoint(x: trayX + trayW, y: trayY), tangent2End: CGPoint(x: trayX + trayW - r, y: trayY), radius: r)
    trayPath.addLine(to: CGPoint(x: trayX + r, y: trayY))
    trayPath.addArc(tangent1End: CGPoint(x: trayX, y: trayY), tangent2End: CGPoint(x: trayX, y: trayY + r), radius: r)
    trayPath.closeSubpath()

    ctx.addPath(trayPath)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.94).cgColor)
    ctx.fillPath()

    // Checkmark card rising into inbox
    let cardW = s * 0.42
    let cardH = s * 0.26
    let cardRect = CGRect(x: (s - cardW) / 2, y: trayY + trayH * 0.45, width: cardW, height: cardH)
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: s * 0.045, cornerHeight: s * 0.045, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: s * 0.01), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.20).cgColor)
    ctx.addPath(cardPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.27, green: 0.48, blue: 0.98, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Crisp check glyph on card
    let checkPath = CGMutablePath()
    let cx = cardRect.midX
    let cy = cardRect.midY + s * 0.015
    checkPath.move(to: CGPoint(x: cx - s * 0.085, y: cy))
    checkPath.addLine(to: CGPoint(x: cx - s * 0.02, y: cy - s * 0.06))
    checkPath.addLine(to: CGPoint(x: cx + s * 0.095, y: cy + s * 0.06))
    ctx.addPath(checkPath)
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(max(2.0, s * 0.036))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    // Urgent coral notification dot (top-right corner)
    let dotSize = s * 0.17
    let dotRect = CGRect(x: rect.maxX - dotSize * 0.95, y: rect.maxY - dotSize * 0.95, width: dotSize, height: dotSize)
    ctx.setFillColor(NSColor(calibratedRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0).cgColor)
    ctx.fillEllipse(in: dotRect)
    ctx.setStrokeColor(NSColor(calibratedRed: 0.09, green: 0.12, blue: 0.20, alpha: 1.0).cgColor)
    ctx.setLineWidth(max(1.5, s * 0.022))
    ctx.strokeEllipse(in: dotRect)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in sizes {
    guard let png = renderIcon(size: px) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try png.write(to: tempIconset.appendingPathComponent(filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tempIconset.path, "-o", outputICNSPath]
try proc.run()
proc.waitUntilExit()
if proc.terminationStatus != 0 {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}
print("Generated icon: \(outputICNSPath)")
