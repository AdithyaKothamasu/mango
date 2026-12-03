import AppKit

// Renders Mango's app icon and menu bar fallback from MangoArt, so the icon
// and the live menu bar mango share one drawing. Run scripts/render-icons.sh.

_ = NSApplication.shared
let assets = URL(fileURLWithPath: CommandLine.arguments[1])

func png(size: Int, draw: (CGContext, CGFloat) -> Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
    draw(ctx, CGFloat(size))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func write(_ data: Data, _ path: String) {
    try! data.write(to: assets.appendingPathComponent(path))
}

write(png(size: 1024) { MangoArt.drawAppIcon(in: $0, size: $1) }, "mango_1024.png")

let iconset = [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"),
               (128, "128x128"), (256, "128x128@2x"), (256, "256x256"),
               (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")]
for (px, name) in iconset {
    write(png(size: px) { MangoArt.drawAppIcon(in: $0, size: $1) }, "Mango.iconset/icon_\(name).png")
}

// Template fallback for the menu bar, used when the mood icon is off.
for (px, name) in [(18, "menubar.png"), (36, "menubar@2x.png")] {
    write(png(size: px) { _, side in
        MangoArt.menuBarImage(mood: nil).draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    }, name)
}
print("rendered icons into \(assets.path)")
