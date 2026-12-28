// Draws Resources/AppIcon.icns. Usage: swift scripts/icon.swift
import AppKit

func draw(_ s: CGFloat) {
    func card(_ rect: CGRect, _ angle: CGFloat, _ color: NSColor) {
        NSGraphicsContext.saveGraphicsState()
        let turn = NSAffineTransform()
        turn.translateX(by: rect.midX * s, yBy: rect.midY * s)
        turn.rotate(byDegrees: angle)
        turn.concat()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 0.03 * s
        shadow.shadowOffset = NSSize(width: 0, height: -0.012 * s)
        shadow.set()
        color.setFill()
        let size = CGSize(width: rect.width * s, height: rect.height * s)
        NSBezierPath(roundedRect: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height), xRadius: 0.06 * s, yRadius: 0.06 * s).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    let tile = NSBezierPath(roundedRect: CGRect(x: 0.1 * s, y: 0.1 * s, width: 0.8 * s, height: 0.8 * s), xRadius: 0.18 * s, yRadius: 0.18 * s)
    NSGradient(starting: NSColor(red: 0.16, green: 0.2, blue: 0.5, alpha: 1), ending: NSColor(red: 0.36, green: 0.52, blue: 0.95, alpha: 1))!.draw(in: tile, angle: 90)
    let rect = CGRect(x: 0.31, y: 0.26, width: 0.38, height: 0.48)
    card(rect.offsetBy(dx: -0.05, dy: -0.01), 14, NSColor(red: 1, green: 0.62, blue: 0.28, alpha: 1))
    card(rect.offsetBy(dx: 0.05, dy: -0.01), -12, NSColor(red: 1, green: 0.4, blue: 0.55, alpha: 1))
    card(rect, 0, .white)
    let ribbon = NSBezierPath()
    for (index, point) in [(0.42, 0.74), (0.58, 0.74), (0.58, 0.42), (0.5, 0.49), (0.42, 0.42)].enumerated() {
        let place = CGPoint(x: point.0 * s, y: point.1 * s)
        index == 0 ? ribbon.move(to: place) : ribbon.line(to: place)
    }
    NSColor(red: 0.27, green: 0.38, blue: 0.85, alpha: 1).setFill()
    ribbon.fill()
}

let iconset = FileManager.default.temporaryDirectory.appending(path: "Roost-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        draw(CGFloat(pixels))
        try bitmap.representation(using: .png, properties: [:])!.write(to: iconset.appending(path: "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
let convert = try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"])
convert.waitUntilExit()
