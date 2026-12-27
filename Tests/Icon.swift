import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)!
        rep.size = NSSize(width: pixels, height: pixels)
        let c = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = c
        c.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        func card(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ hex: UInt32) {
            NSColor(
                srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
                blue: Double(hex & 255) / 255, alpha: 1
            ).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
        }
        card(86, 86, 852, 852, 200, 0x0D272D)
        card(197, 240, 533, 401, 58, 0x478C83)
        card(267, 307, 563, 427, 70, 0x0D272D)
        card(291, 338, 536, 403, 54, 0xAAEFD0)
        card(326, 627, 465, 33, 13, 0x0D3738)
        card(544, 391, 32, 252, 13, 0x0D3738)
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(
            to: out.appendingPathComponent("icon_\(size)x\(size)\(scale==2 ? "@2x":"").png"))
    }
}
