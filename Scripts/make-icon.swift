// Renders Resources/AppIcon.icns and Resources/icon.png. Run: swift Scripts/make-icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px), inset = s * 0.1, rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let accent = NSColor(calibratedRed: 0.98, green: 0.42, blue: 0.27, alpha: 1)
    accent.setFill() // flat fills keep the icon tiny
    NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225).fill()

    // Everything below is drawn by hand, in units of the icon's width.
    let w = rect.width
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.minX + x * w, y: rect.minY + y * w) }
    func box(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, radius: CGFloat = 0) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(origin: point(x0, y0), size: NSSize(width: (x1 - x0) * w, height: (y1 - y0) * w)),
                     xRadius: radius * w, yRadius: radius * w)
    }

    // A printer: paper waiting on top, the body, and the slot the page comes out of.
    NSColor.white.withAlphaComponent(0.75).setFill()
    box(0.31, 0.60, 0.69, 0.83, radius: 0.02).fill()
    NSColor.white.setFill()
    box(0.15, 0.37, 0.85, 0.66, radius: 0.08).fill()
    accent.setFill()
    box(0.25, 0.425, 0.75, 0.465, radius: 0.02).fill()
    NSBezierPath(ovalIn: NSRect(origin: point(0.71, 0.555), size: NSSize(width: 0.05 * w, height: 0.05 * w))).fill()

    // The page coming out, with a "print again" arrow on it.
    NSColor.white.setFill()
    box(0.30, 0.10, 0.70, 0.445, radius: 0.025).fill()
    let center = point(0.5, 0.265), radius = 0.095 * w
    let start: CGFloat = 70, end: CGFloat = 340
    let arc = NSBezierPath()
    arc.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
    arc.lineWidth = 0.04 * w
    arc.lineCapStyle = .butt
    accent.setStroke()
    arc.stroke()
    // Arrow head at the end of the arc, pointing along it.
    let theta = end * .pi / 180
    let tip = NSPoint(x: center.x + radius * cos(theta), y: center.y + radius * sin(theta))
    let along = NSPoint(x: -sin(theta), y: cos(theta)), out = NSPoint(x: cos(theta), y: sin(theta))
    let length = 0.075 * w, half = 0.055 * w
    let head = NSBezierPath()
    head.move(to: NSPoint(x: tip.x + along.x * length, y: tip.y + along.y * length))
    head.line(to: NSPoint(x: tip.x + out.x * half, y: tip.y + out.y * half))
    head.line(to: NSPoint(x: tip.x - out.x * half, y: tip.y - out.y * half))
    head.close()
    accent.setFill()
    head.fill()

    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
// Two sizes are enough; macOS scales the rest.
for (name, px) in [("icon_32x32", 32), ("icon_256x256@2x", 512)] {
    try render(px).write(to: set.appendingPathComponent("\(name).png"))
}
try render(256).write(to: URL(fileURLWithPath: "Resources/icon.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try p.run(); p.waitUntilExit()
