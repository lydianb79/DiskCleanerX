// Renders the DiskCleanerX app icon as vector graphics at every size macOS needs.
// Usage: swift Scripts/make_icon.swift <output.iconset> [preview-1024.png]
//
// Design: a brushed-metal disk platter on a deep, softly lit tile. A glowing "clean" swoosh
// wipes across the platter and ends in a bright sparkle. Small sizes get a simplified rendering.
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 2 else { print("usage: make_icon.swift <out.iconset> [preview.png]"); exit(1) }
let iconset = URL(fileURLWithPath: args[1])
try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let space = CGColorSpace(name: CGColorSpace.displayP3)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255,
                                            CGFloat(hex & 0xFF) / 255, a])!
}

func gradient(_ stops: [(UInt32, CGFloat, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { rgb($0.0, $0.1) } as CFArray, locations: stops.map(\.2))!
}

let extend: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]

/// Apple-style continuous-corner tile (superellipse).
func squircle(in r: CGRect, n: CGFloat = 5.2) -> CGPath {
    let path = CGMutablePath()
    let a = r.width / 2, b = r.height / 2
    let steps = 1440
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let p = CGPoint(x: r.midX + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n),
                        y: r.midY + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n))
        i == 0 ? path.move(to: p) : path.addLine(to: p)
    }
    path.closeSubpath()
    return path
}

/// Four-pointed sparkle with concave sides.
func sparkle(_ c: CGPoint, _ r: CGFloat, pinch: CGFloat = 0.13, rotation: CGFloat = 0) -> CGPath {
    let p = CGMutablePath()
    let k = r * pinch
    var t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: rotation)
    p.move(to: CGPoint(x: 0, y: r), transform: t)
    p.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: k, y: k), transform: t)
    p.addQuadCurve(to: CGPoint(x: 0, y: -r), control: CGPoint(x: k, y: -k), transform: t)
    p.addQuadCurve(to: CGPoint(x: -r, y: 0), control: CGPoint(x: -k, y: -k), transform: t)
    p.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: -k, y: k), transform: t)
    p.closeSubpath()
    _ = withUnsafeMutablePointer(to: &t) { $0 }
    return p
}


/// Conic (angular) gradient drawn as thin interpolated wedges – used for brushed metal.
func drawConic(_ ctx: CGContext, _ stops: [(UInt32, CGFloat, CGFloat)], center: CGPoint, radius: CGFloat, angle: CGFloat) {
    func color(at t: CGFloat) -> CGColor {
        var lower = stops[0], upper = stops[stops.count - 1]
        for i in 0..<(stops.count - 1) where t >= stops[i].2 && t <= stops[i + 1].2 {
            lower = stops[i]; upper = stops[i + 1]; break
        }
        let span = max(upper.2 - lower.2, 0.0001)
        let f = (t - lower.2) / span
        func ch(_ hex: UInt32, _ shift: UInt32) -> CGFloat { CGFloat((hex >> shift) & 0xFF) / 255 }
        let comps = [16, 8, 0].map { (sh: UInt32) -> CGFloat in ch(lower.0, sh) + (ch(upper.0, sh) - ch(lower.0, sh)) * f }
        return CGColor(colorSpace: space, components: comps + [lower.1 + (upper.1 - lower.1) * f])!
    }
    let segments = 720
    // Wedges must not be anti-aliased individually, or their soft edges show up as seams.
    ctx.saveGState()
    ctx.setShouldAntialias(false)
    defer { ctx.restoreGState() }
    for i in 0..<segments {
        let t0 = CGFloat(i) / CGFloat(segments), t1 = CGFloat(i + 1) / CGFloat(segments)
        let a0 = angle + t0 * 2 * .pi - 0.004, a1 = angle + t1 * 2 * .pi + 0.004
        let wedge = CGMutablePath()
        wedge.move(to: center)
        wedge.addArc(center: center, radius: radius + 2, startAngle: a0, endAngle: a1, clockwise: false)
        wedge.closeSubpath()
        ctx.addPath(wedge)
        ctx.setFillColor(color(at: (t0 + t1) / 2))
        ctx.fillPath()
    }
}

/// Shadow offset and blur are in device pixels (they ignore the CTM), so scale them with the icon.
var shadowScale: CGFloat = 1
func shadow(_ ctx: CGContext, _ offset: CGSize, _ blur: CGFloat, _ color: CGColor) {
    ctx.setShadow(offset: CGSize(width: offset.width * shadowScale, height: offset.height * shadowScale),
                  blur: blur * shadowScale, color: color)
}

func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }

/// Deterministic pseudo-random numbers for the grain texture.
struct LCG { var s: UInt64; mutating func next() -> CGFloat { s = s &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(s >> 33) / CGFloat(1 << 31) } }

func drawSparkle(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, glow: CGFloat, rotation: CGFloat = 0) {
    let path = sparkle(c, r, rotation: rotation)
    // Soft halo.
    ctx.saveGState()
    ctx.drawRadialGradient(gradient([(0xFFFFFF, 0.55 * glow, 0), (0xA5F3FC, 0.18 * glow, 0.45), (0x67E8F9, 0, 1)]),
                           startCenter: c, startRadius: 0, endCenter: c, endRadius: r * 1.25, options: [])
    ctx.restoreGState()
    ctx.saveGState()
    shadow(ctx, .zero, r * 0.35, rgb(0xFFFFFF, 0.9))
    ctx.addPath(path); ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillPath()
    ctx.restoreGState()
    // Slight cool tint toward the tips for a gem-like finish.
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    ctx.drawRadialGradient(gradient([(0xFFFFFF, 1, 0), (0xFFFFFF, 1, 0.25), (0xCFFAFE, 1, 1)]),
                           startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: extend)
    ctx.restoreGState()
}

func drawIcon(_ ctx: CGContext, pixels: Int) {
    let scale = CGFloat(pixels) / 1024
    ctx.scaleBy(x: scale, y: scale)
    shadowScale = scale
    let tiny = pixels <= 32
    let small = pixels <= 64

    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tile = squircle(in: body)

    // MARK: Tile shadows (ambient + contact)
    ctx.saveGState()
    shadow(ctx, CGSize(width: 0, height: -14), 36, rgb(0x000000, 0.32))
    ctx.addPath(tile); ctx.setFillColor(rgb(0x2A1B7A)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    shadow(ctx, CGSize(width: 0, height: -3), 6, rgb(0x000000, 0.25))
    ctx.addPath(tile); ctx.setFillColor(rgb(0x2A1B7A)); ctx.fillPath()
    ctx.restoreGState()

    // MARK: Tile background
    ctx.saveGState()
    ctx.addPath(tile); ctx.clip()
    ctx.drawLinearGradient(gradient([(0x3D8BFF, 1, 0), (0x4F5BEF, 1, 0.45), (0x4A2BC9, 1, 0.78), (0x2E1587, 1, 1)]),
                           start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: extend)
    // Backlight behind the platter.
    ctx.drawRadialGradient(gradient([(0x5EEAD4, 0.55, 0), (0x38BDF8, 0.28, 0.45), (0x38BDF8, 0, 1)]),
                           startCenter: CGPoint(x: 512, y: 540), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 540), endRadius: 470, options: [])
    // Sky light from the top left.
    ctx.drawRadialGradient(gradient([(0xFFFFFF, 0.30, 0), (0xFFFFFF, 0, 1)]),
                           startCenter: CGPoint(x: 260, y: 930), startRadius: 0,
                           endCenter: CGPoint(x: 260, y: 930), endRadius: 560, options: [])
    // Fine grain for a premium, non-plastic surface.
    if !small {
        var rng = LCG(s: 42)
        for _ in 0..<26_000 {
            let x = 100 + rng.next() * 824, y = 100 + rng.next() * 824
            let light = rng.next() > 0.5
            ctx.setFillColor(rgb(light ? 0xFFFFFF : 0x000000, 0.035))
            ctx.fill(CGRect(x: x, y: y, width: 1.6, height: 1.6))
        }
    }
    ctx.restoreGState()

    // MARK: Platter
    let center = CGPoint(x: 512, y: 528)
    let R: CGFloat = small ? 318 : 296
    // Cast shadow on the tile.
    ctx.saveGState()
    shadow(ctx, CGSize(width: 0, height: -26), 50, rgb(0x12053F, 0.65))
    ctx.addEllipse(in: circle(center, R)); ctx.setFillColor(rgb(0x6B7A99)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: circle(center, R)); ctx.clip()
    // Brushed metal: alternating light/dark bands around the centre.
    drawConic(ctx, [
        (0xF4F7FB, 1, 0.00), (0x9FAAC0, 1, 0.09), (0xE9EEF5, 1, 0.19), (0x7E8BA5, 1, 0.31),
        (0xFFFFFF, 1, 0.43), (0xA9B4C8, 1, 0.55), (0xEEF2F8, 1, 0.66), (0x828FA8, 1, 0.79),
        (0xF8FAFD, 1, 0.90), (0xF4F7FB, 1, 1.00),
    ], center: center, radius: R, angle: .pi / 5)
    // Cool tint and darker edge for curvature.
    ctx.drawRadialGradient(gradient([(0x93C5FD, 0.0, 0), (0x93C5FD, 0.10, 0.6), (0x1E1B4B, 0.30, 1)]),
                           startCenter: center, startRadius: 0, endCenter: center, endRadius: R, options: [])
    // Concentric grooves.
    if !small {
        var r: CGFloat = 126
        var i = 0
        while r < R - 10 {
            ctx.addEllipse(in: circle(center, r))
            ctx.setLineWidth(1.0)
            ctx.setStrokeColor(rgb(i % 2 == 0 ? 0x1E293B : 0xFFFFFF, i % 2 == 0 ? 0.045 : 0.07))
            ctx.strokePath()
            r += 8
            i += 1
        }
    }
    ctx.restoreGState()

    // Rim: bright on top, darker below.
    ctx.saveGState()
    ctx.addEllipse(in: circle(center, R - 3))
    ctx.setLineWidth(small ? 10 : 7)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(gradient([(0xFFFFFF, 0.95, 0), (0xC7D2FE, 0.55, 0.5), (0x312E81, 0.6, 1)]),
                           start: CGPoint(x: 512, y: center.y + R), end: CGPoint(x: 512, y: center.y - R), options: extend)
    ctx.restoreGState()

    // Hub.
    let hubR: CGFloat = small ? 80 : 104
    ctx.saveGState()
    shadow(ctx, CGSize(width: 0, height: -4), 10, rgb(0x0F172A, 0.35))
    ctx.addEllipse(in: circle(center, hubR)); ctx.setFillColor(rgb(0xCBD5E1)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addEllipse(in: circle(center, hubR)); ctx.clip()
    drawConic(ctx, [
        (0xE2E8F0, 1, 0), (0x94A3B8, 1, 0.25), (0xF8FAFC, 1, 0.5), (0x8796AD, 1, 0.75), (0xE2E8F0, 1, 1),
    ], center: center, radius: hubR, angle: -.pi / 4)
    ctx.restoreGState()
    ctx.addEllipse(in: circle(center, hubR))
    ctx.setLineWidth(3); ctx.setStrokeColor(rgb(0xFFFFFF, 0.7)); ctx.strokePath()
    // Spindle.
    let spindleR: CGFloat = small ? 30 : 34
    ctx.saveGState()
    ctx.addEllipse(in: circle(center, spindleR)); ctx.clip()
    ctx.drawLinearGradient(gradient([(0x1E1B4B, 1, 0), (0x475569, 1, 1)]),
                           start: CGPoint(x: 512, y: center.y + spindleR), end: CGPoint(x: 512, y: center.y - spindleR),
                           options: extend)
    ctx.restoreGState()
    ctx.addEllipse(in: circle(center, spindleR))
    ctx.setLineWidth(2.5); ctx.setStrokeColor(rgb(0xFFFFFF, 0.55)); ctx.strokePath()

    // MARK: Clean swoosh – a comet that sweeps clockwise around the platter, thin and faint at its
    // tail, wide and bright at its head.
    let sweepR: CGFloat = small ? 214 : 206
    let maxWidth: CGFloat = small ? 78 : 62
    let headAngle = CGFloat.pi * 0.22          // upper right
    let sweep = CGFloat.pi * 1.05               // how far the tail trails behind (counter-clockwise)
    let steps = 240
    var outer: [CGPoint] = [], inner: [CGPoint] = []
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps)            // 0 = head, 1 = tail
        let a = headAngle + t * sweep
        let w = maxWidth * pow(1 - t, 0.75) * 0.5 + 0.5
        outer.append(CGPoint(x: center.x + (sweepR + w) * cos(a), y: center.y + (sweepR + w) * sin(a)))
        inner.append(CGPoint(x: center.x + (sweepR - w) * cos(a), y: center.y + (sweepR - w) * sin(a)))
    }
    let comet = CGMutablePath()
    comet.addLines(between: outer)
    comet.addLines(between: inner.reversed())
    comet.closeSubpath()
    let head = CGPoint(x: center.x + sweepR * cos(headAngle), y: center.y + sweepR * sin(headAngle))
    comet.addEllipse(in: circle(head, maxWidth / 2))   // rounded head
    let tFrac = sweep / (2 * .pi)                       // conic span covered by the comet
    let cometStops: [(UInt32, CGFloat, CGFloat)] = [
        (0xFFFFFF, 1, 0), (0xC8FFF2, 1, tFrac * 0.10), (0x34E7C4, 1, tFrac * 0.32),
        (0x22D3EE, 0.9, tFrac * 0.62), (0x38BDF8, 0.0, tFrac), (0x38BDF8, 0, 1),
    ]

    // Glow.
    ctx.saveGState()
    shadow(ctx, .zero, 30, rgb(0x22D3EE, 0.85))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.addPath(comet); ctx.clip()
    drawConic(ctx, cometStops, center: center, radius: sweepR + maxWidth, angle: headAngle - 0.02)
    ctx.endTransparencyLayer()
    ctx.restoreGState()
    // Glossy highlight along the outer edge.
    ctx.saveGState()
    ctx.addPath(comet); ctx.clip()
    ctx.drawRadialGradient(gradient([(0xFFFFFF, 0, 0), (0xFFFFFF, 0, 0.93), (0xFFFFFF, 0.5, 1)]),
                           startCenter: center, startRadius: 0, endCenter: center, endRadius: sweepR + maxWidth / 2,
                           options: [])
    ctx.restoreGState()

    // MARK: Sparkles
    drawSparkle(ctx, head, small ? 112 : 98, glow: 1)
    if !tiny {
        drawSparkle(ctx, CGPoint(x: 300, y: 790), small ? 46 : 40, glow: 0.8)
    }
    if !small {
        drawSparkle(ctx, CGPoint(x: 790, y: 300), 26, glow: 0.7)
        drawSparkle(ctx, CGPoint(x: 250, y: 300), 16, glow: 0.5)
    }

    // MARK: Tile finish – glass sheen and rim light
    ctx.saveGState()
    ctx.addPath(tile); ctx.clip()
    let sheen = CGMutablePath()
    sheen.addEllipse(in: CGRect(x: -80, y: 560, width: 1184, height: 700))
    ctx.addPath(sheen); ctx.clip()
    ctx.drawLinearGradient(gradient([(0xFFFFFF, 0.14, 0), (0xFFFFFF, 0.0, 1)]),
                           start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 600), options: [])
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tile); ctx.clip()
    ctx.addPath(tile)
    ctx.setLineWidth(small ? 10 : 6)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(gradient([(0xFFFFFF, 0.55, 0), (0xFFFFFF, 0.08, 0.5), (0x000000, 0.25, 1)]),
                           start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: extend)
    ctx.restoreGState()
}

func render(_ pixels: Int, to url: URL) {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setShouldAntialias(true)
    ctx.setAllowsAntialiasing(true)
    ctx.interpolationQuality = .high
    drawIcon(ctx, pixels: pixels)
    let image = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

for base in [16, 32, 128, 256, 512] {
    render(base, to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    render(base * 2, to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
if args.count >= 3 { render(1024, to: URL(fileURLWithPath: args[2])) }
print("Icon rendered to \(iconset.path)")
