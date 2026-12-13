import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(pixels) / 128)
        transform.concat()
        let tile = NSBezierPath(roundedRect: NSRect(x: 8, y: 8, width: 112, height: 112), xRadius: 25, yRadius: 25)
        NSGradient(starting: NSColor(srgbRed: 0.06, green: 0.22, blue: 0.24, alpha: 1),
                   ending: NSColor(srgbRed: 0.07, green: 0.38, blue: 0.38, alpha: 1))!.draw(in: tile, angle: 65)
        for (row, color) in [(0, NSColor.white), (1, NSColor(srgbRed: 0.56, green: 0.91, blue: 0.78, alpha: 1))] {
            let y = CGFloat(48 + row * 20)
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 32, y: y + 11))
            line.line(to: NSPoint(x: 64, y: y - 6))
            line.line(to: NSPoint(x: 96, y: y + 11))
            line.lineWidth = 8
            line.lineJoinStyle = .round
            line.lineCapStyle = .round
            color.setStroke()
            line.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 1 ? "" : "@2x"
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
