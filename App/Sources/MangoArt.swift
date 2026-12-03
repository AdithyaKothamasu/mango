import AppKit

/// What the menu bar mango is feeling.
struct MangoMood: Equatable {
    /// 0 = unripe green, 1 = fully ripe golden-coral. Driven by display brightness.
    var ripeness: Double
    /// 0...1, driven by output volume: higher = leaf perkier.
    var liveliness: Double
    /// Output muted: the leaf droops and the fruit dulls.
    var muted: Bool
    /// Low Blue Light is on: a rosy blush on the fruit's cheek.
    var blush: Bool
}

/// The mango, drawn in code so the menu bar icon can change with the app's
/// state and the app icon is rendered from the same shape.
///
/// Geometry lives in a 100x100 unit square, y up, and is scaled to fit.
enum MangoArt {

    // MARK: Menu bar

    /// 18x18pt menu bar image. `nil` gives the classic template silhouette.
    static func menuBarImage(mood: MangoMood?) -> NSImage {
        let key = mood.map(cacheKey) ?? "template"
        if let cached = cache[key] { return cached }

        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            // Leave a hair of room so the outline and leaf tip are not clipped.
            let frame = rect.insetBy(dx: 0.5, dy: 0.5)
            if let mood {
                drawMood(mood, in: frame, ctx: ctx)
            } else {
                drawSilhouette(in: frame, ctx: ctx)
            }
            return true
        }
        image.isTemplate = mood == nil
        image.accessibilityDescription = "Mango"
        if cache.count > 64 { cache.removeAll() }
        cache[key] = image
        return image
    }

    /// Moods are quantised so a slider drag reuses a handful of images
    /// instead of drawing hundreds.
    private static func cacheKey(_ mood: MangoMood) -> String {
        let r = Int((mood.ripeness * 12).rounded())
        let l = Int((mood.liveliness * 6).rounded())
        return "m\(r)-\(l)-\(mood.muted)-\(mood.blush)"
    }

    nonisolated(unsafe) private static var cache: [String: NSImage] = [:]

    /// Snaps a mood to the same steps the cache uses, so callers can skip
    /// redundant redraws.
    static func quantised(_ mood: MangoMood) -> MangoMood {
        MangoMood(ripeness: (mood.ripeness * 12).rounded() / 12,
                  liveliness: (mood.liveliness * 6).rounded() / 6,
                  muted: mood.muted, blush: mood.blush)
    }

    private static func drawSilhouette(in rect: CGRect, ctx: CGContext) {
        let t = transform(for: rect)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.addPath(bodyPath().copy(using: [t])!)
        ctx.fillPath()
        ctx.addPath(leafPath(angle: 18).copy(using: [t])!)
        ctx.fillPath()
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineWidth(1.4)
        ctx.addPath(stemPath().copy(using: [t])!)
        ctx.strokePath()
    }

    private static func drawMood(_ mood: MangoMood, in rect: CGRect, ctx: CGContext) {
        let t = transform(for: rect)
        let ripe = max(0, min(1, mood.ripeness))
        let body = bodyPath().copy(using: [t])!
        let dull = mood.muted ? 0.35 : 0

        // Leaf: lies flat when quiet, perks up with volume, wilts over the
        // shoulder when muted (drawn in front of the fruit so it shows).
        let leafAngle = mood.muted ? -38 : (-4 + 36 * max(0, min(1, mood.liveliness)))
        let leaf = leafPath(angle: leafAngle).copy(using: [t])!
        let leafFill = desaturate(leafColor(muted: mood.muted), by: dull).cgColor
        if !mood.muted {
            ctx.addPath(leaf)
            ctx.setFillColor(leafFill)
            ctx.fillPath()
        }

        // Fruit: two-tone gradient from the beak (lower left) to the shoulder.
        ctx.saveGState()
        ctx.addPath(body)
        ctx.clip()
        let (low, high) = fruitColors(ripeness: ripe)
        drawLinear(ctx, from: desaturate(low, by: dull), to: desaturate(high, by: dull),
                   start: CGPoint(x: 20, y: 18).applying(t), end: CGPoint(x: 84, y: 78).applying(t))
        if mood.blush {
            drawRadial(ctx, color: NSColor(red: 1.0, green: 0.36, blue: 0.48, alpha: 0.85),
                       center: CGPoint(x: 66, y: 34).applying(t), radius: 20 * t.a)
        }
        // Soft highlight so it reads as round, not flat.
        drawRadial(ctx, color: NSColor.white.withAlphaComponent(0.45),
                   center: CGPoint(x: 56, y: 58).applying(t), radius: 18 * t.a)
        ctx.restoreGState()

        // Edge: keeps pale states visible on a light menu bar.
        ctx.addPath(body)
        ctx.setStrokeColor(edgeColor(ripeness: ripe).withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokePath()

        ctx.setStrokeColor(NSColor(red: 0.42, green: 0.28, blue: 0.16, alpha: 1).cgColor)
        ctx.setLineCap(.round)
        ctx.setLineWidth(1.3)
        ctx.addPath(stemPath().copy(using: [t])!)
        ctx.strokePath()

        if mood.muted {
            ctx.addPath(leaf)
            ctx.setFillColor(leafFill)
            ctx.fillPath()
            ctx.addPath(leaf)
            ctx.setStrokeColor(NSColor(red: 0.22, green: 0.30, blue: 0.18, alpha: 0.7).cgColor)
            ctx.setLineWidth(0.5)
            ctx.strokePath()
        }
    }

    // MARK: App icon

    /// Draws the full app icon into a square of side `size`, on the macOS
    /// icon grid (an ~80% rounded body with a transparent margin).
    /// Fine detail is dropped below 64px where it would only blur.
    static func drawAppIcon(in ctx: CGContext, size: CGFloat) {
        let detailed = size >= 64
        let inset = size * 100 / 1024
        let tile = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
        let radius = tile.width * 0.225
        let tilePath = CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // Drop shadow under the tile.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.012), blur: size * 0.03,
                      color: NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.addPath(tilePath)
        ctx.setFillColor(NSColor(red: 0.12, green: 0.14, blue: 0.27, alpha: 1).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Tile: deep navy to indigo, with a faint warm glow behind the fruit.
        ctx.saveGState()
        ctx.addPath(tilePath)
        ctx.clip()
        drawLinear(ctx,
                   from: NSColor(red: 0.10, green: 0.12, blue: 0.24, alpha: 1),
                   to: NSColor(red: 0.27, green: 0.31, blue: 0.56, alpha: 1),
                   start: CGPoint(x: tile.midX, y: tile.minY), end: CGPoint(x: tile.midX, y: tile.maxY))
        drawRadial(ctx, color: NSColor(red: 1.0, green: 0.62, blue: 0.30, alpha: 0.22),
                   center: CGPoint(x: tile.midX, y: tile.midY - tile.height * 0.04),
                   radius: tile.width * 0.48)
        if detailed {
            // Glassy sheen across the top third.
            let sheen = CGRect(x: tile.minX, y: tile.midY + tile.height * 0.12,
                               width: tile.width, height: tile.height * 0.38)
            drawLinear(ctx, from: NSColor.white.withAlphaComponent(0.0),
                       to: NSColor.white.withAlphaComponent(0.10),
                       start: CGPoint(x: sheen.midX, y: sheen.minY),
                       end: CGPoint(x: sheen.midX, y: sheen.maxY))
        }
        ctx.restoreGState()

        // Hairline edge.
        ctx.addPath(tilePath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(detailed ? 0.16 : 0.10).cgColor)
        ctx.setLineWidth(max(1, size / 512))
        ctx.strokePath()

        // Fruit, centered on the tile.
        let fruitRect = tile.insetBy(dx: tile.width * 0.11, dy: tile.height * 0.11)
            .offsetBy(dx: tile.width * 0.01, dy: -tile.height * 0.01)
        let t = transform(for: fruitRect)
        let body = bodyPath().copy(using: [t])!

        // Leaf, with a gradient and midrib.
        let leaf = leafPath(angle: 22).copy(using: [t])!
        ctx.saveGState()
        ctx.addPath(leaf)
        ctx.clip()
        drawLinear(ctx, from: NSColor(red: 0.22, green: 0.55, blue: 0.30, alpha: 1),
                   to: NSColor(red: 0.50, green: 0.80, blue: 0.40, alpha: 1),
                   start: CGPoint(x: 64, y: 84).applying(t), end: CGPoint(x: 92, y: 96).applying(t))
        ctx.restoreGState()
        if detailed {
            ctx.addPath(leafMidrib(angle: 22).copy(using: [t])!)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(size * 0.006)
            ctx.setLineCap(.round)
            ctx.strokePath()
        }

        // Fruit shadow on the tile.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.014), blur: size * 0.04,
                      color: NSColor.black.withAlphaComponent(0.40).cgColor)
        ctx.addPath(body)
        ctx.setFillColor(NSColor(red: 0.98, green: 0.70, blue: 0.25, alpha: 1).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Fruit body: green-gold beak through golden belly to a coral shoulder.
        ctx.saveGState()
        ctx.addPath(body)
        ctx.clip()
        drawLinearStops(ctx, colors: [
            NSColor(red: 0.66, green: 0.80, blue: 0.30, alpha: 1),
            NSColor(red: 0.99, green: 0.83, blue: 0.29, alpha: 1),
            NSColor(red: 0.99, green: 0.62, blue: 0.22, alpha: 1),
            NSColor(red: 0.95, green: 0.36, blue: 0.30, alpha: 1),
        ], locations: [0, 0.38, 0.72, 1],
        start: CGPoint(x: 16, y: 14).applying(t), end: CGPoint(x: 86, y: 80).applying(t))
        // Rounded form: darker lower edge, bright upper highlight.
        drawRadial(ctx, color: NSColor(red: 0.55, green: 0.20, blue: 0.08, alpha: 0.28),
                   center: CGPoint(x: 62, y: -6).applying(t), radius: 46 * t.a)
        drawRadial(ctx, color: NSColor.white.withAlphaComponent(detailed ? 0.55 : 0.35),
                   center: CGPoint(x: 50, y: 62).applying(t), radius: 24 * t.a)
        if detailed {
            // Small specular glint.
            drawRadial(ctx, color: NSColor.white.withAlphaComponent(0.85),
                       center: CGPoint(x: 44, y: 66).applying(t), radius: 5 * t.a)
        }
        ctx.restoreGState()

        // Stem.
        ctx.addPath(stemPath().copy(using: [t])!)
        ctx.setStrokeColor(NSColor(red: 0.40, green: 0.26, blue: 0.15, alpha: 1).cgColor)
        ctx.setLineWidth(max(1, size * 0.022))
        ctx.setLineCap(.round)
        ctx.strokePath()
    }

    // MARK: Geometry (100x100 units, y up)

    /// Maps the unit square into `rect`, preserving aspect.
    private static func transform(for rect: CGRect) -> CGAffineTransform {
        let s = min(rect.width, rect.height) / 100
        return CGAffineTransform(translationX: rect.midX - 50 * s, y: rect.midY - 50 * s)
            .scaledBy(x: s, y: s)
    }

    /// Kidney-shaped mango leaning right, with a soft beak at the lower left.
    private static func bodyPath() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 62, y: 76))
        // Full right shoulder.
        p.addCurve(to: CGPoint(x: 90, y: 50),
                   control1: CGPoint(x: 80, y: 78), control2: CGPoint(x: 92, y: 66))
        // Round belly sweeping down to the bottom.
        p.addCurve(to: CGPoint(x: 56, y: 8),
                   control1: CGPoint(x: 88, y: 30), control2: CGPoint(x: 76, y: 8))
        // Into the beak at the lower left.
        p.addCurve(to: CGPoint(x: 10, y: 14),
                   control1: CGPoint(x: 38, y: 8), control2: CGPoint(x: 18, y: 4))
        // Flatter back rising to the top.
        p.addCurve(to: CGPoint(x: 30, y: 54),
                   control1: CGPoint(x: 4.4, y: 21), control2: CGPoint(x: 16, y: 44))
        p.addCurve(to: CGPoint(x: 62, y: 76),
                   control1: CGPoint(x: 42, y: 64), control2: CGPoint(x: 50, y: 74))
        p.closeSubpath()
        return p
    }

    private static let stemBase = CGPoint(x: 61, y: 75)
    private static let stemTip = CGPoint(x: 64, y: 87)

    private static func stemPath() -> CGPath {
        let p = CGMutablePath()
        p.move(to: stemBase)
        p.addQuadCurve(to: stemTip, control: CGPoint(x: 60, y: 83))
        return p
    }

    /// A leaf growing from the stem, rotated `angle` degrees above horizontal.
    private static func leafPath(angle: Double) -> CGPath {
        let p = CGMutablePath()
        p.move(to: .zero)
        p.addCurve(to: CGPoint(x: 29, y: 0),
                   control1: CGPoint(x: 8, y: 10), control2: CGPoint(x: 22, y: 10))
        p.addCurve(to: .zero,
                   control1: CGPoint(x: 21, y: -7), control2: CGPoint(x: 8, y: -7))
        p.closeSubpath()
        return p.copy(using: [leafTransform(angle: angle)])!
    }

    private static func leafMidrib(angle: Double) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 3, y: 0))
        p.addQuadCurve(to: CGPoint(x: 25, y: 1), control: CGPoint(x: 14, y: 2.5))
        return p.copy(using: [leafTransform(angle: angle)])!
    }

    private static func leafTransform(angle: Double) -> CGAffineTransform {
        CGAffineTransform(translationX: stemTip.x - 1, y: stemTip.y - 2)
            .rotated(by: angle * .pi / 180)
    }

    // MARK: Color

    private static func fruitColors(ripeness r: Double) -> (low: NSColor, high: NSColor) {
        let green  = NSColor(red: 0.42, green: 0.70, blue: 0.26, alpha: 1)
        let lime   = NSColor(red: 0.72, green: 0.82, blue: 0.28, alpha: 1)
        let yellow = NSColor(red: 0.99, green: 0.82, blue: 0.28, alpha: 1)
        let gold   = NSColor(red: 0.99, green: 0.62, blue: 0.20, alpha: 1)
        let coral  = NSColor(red: 0.96, green: 0.38, blue: 0.30, alpha: 1)
        let low  = ramp([green, lime, yellow, yellow], at: r)
        let high = ramp([lime, yellow, gold, coral], at: r)
        return (low, high)
    }

    private static func edgeColor(ripeness r: Double) -> NSColor {
        ramp([NSColor(red: 0.18, green: 0.36, blue: 0.12, alpha: 1),
              NSColor(red: 0.50, green: 0.38, blue: 0.08, alpha: 1),
              NSColor(red: 0.55, green: 0.22, blue: 0.10, alpha: 1)], at: r)
    }

    private static func leafColor(muted: Bool) -> NSColor {
        muted ? NSColor(red: 0.40, green: 0.52, blue: 0.32, alpha: 1)
              : NSColor(red: 0.30, green: 0.66, blue: 0.32, alpha: 1)
    }

    /// Piecewise-linear interpolation through evenly spaced colors.
    private static func ramp(_ colors: [NSColor], at t: Double) -> NSColor {
        let x = max(0, min(1, t)) * Double(colors.count - 1)
        let i = min(Int(x), colors.count - 2)
        return mix(colors[i], colors[i + 1], x - Double(i))
    }

    private static func mix(_ a: NSColor, _ b: NSColor, _ t: Double) -> NSColor {
        let a = a.usingColorSpace(.sRGB)!, b = b.usingColorSpace(.sRGB)!
        let f = CGFloat(t)
        return NSColor(srgbRed: a.redComponent + (b.redComponent - a.redComponent) * f,
                       green: a.greenComponent + (b.greenComponent - a.greenComponent) * f,
                       blue: a.blueComponent + (b.blueComponent - a.blueComponent) * f,
                       alpha: a.alphaComponent + (b.alphaComponent - a.alphaComponent) * f)
    }

    private static func desaturate(_ c: NSColor, by amount: Double) -> NSColor {
        guard amount > 0, let s = c.usingColorSpace(.sRGB) else { return c }
        let grey = 0.3 * s.redComponent + 0.59 * s.greenComponent + 0.11 * s.blueComponent
        let g = NSColor(srgbRed: grey, green: grey, blue: grey, alpha: s.alphaComponent)
        return mix(s, g, amount)
    }

    // MARK: Gradients

    private static func drawLinear(_ ctx: CGContext, from: NSColor, to: NSColor,
                                   start: CGPoint, end: CGPoint) {
        drawLinearStops(ctx, colors: [from, to], locations: [0, 1], start: start, end: end)
    }

    private static func drawLinearStops(_ ctx: CGContext, colors: [NSColor], locations: [CGFloat],
                                        start: CGPoint, end: CGPoint) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: colors.map(\.cgColor) as CFArray, locations: locations) else { return }
        ctx.drawLinearGradient(gradient, start: start, end: end,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// A soft spot of `color` fading to transparent at `radius`.
    private static func drawRadial(_ ctx: CGContext, color: NSColor, center: CGPoint, radius: CGFloat) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray,
            locations: [0, 1]) else { return }
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: radius, options: [])
    }
}
