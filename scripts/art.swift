// Draws the app icon and the disk image's background. Run through release.sh:
//   swiftc scripts/art.swift -o art && ./art <output folder>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hue: CGFloat, _ saturation: CGFloat, _ brightness: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    NSColor(hue: hue.truncatingRemainder(dividingBy: 1), saturation: saturation, brightness: brightness, alpha: alpha).cgColor
}

func png(_ width: Int, _ height: Int, _ name: String, _ draw: (CGContext) -> Void) {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(context)
    let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    try! data.write(to: out.appendingPathComponent(name))
}

/// The fan: wedges of a dusk gradient around a hub.
func fan(_ context: CGContext, hub: CGPoint, radius: CGFloat, count: Int, alpha: CGFloat, edge: CGFloat) {
    for index in 0..<count {
        let step = 2 * CGFloat.pi / CGFloat(count), from = CGFloat(index) * step + 0.12
        let path = CGMutablePath()
        path.move(to: hub)
        path.addArc(center: hub, radius: radius, startAngle: from, endAngle: from + step, clockwise: false)
        path.closeSubpath()
        let part = CGFloat(index) / CGFloat(count)
        // Round the wheel: indigo, through rose and amber, and back.
        let warmth = (1 - cos(part * 2 * .pi)) / 2
        context.addPath(path)
        context.setFillColor(color(0.66 + warmth * 0.42, 0.55 + (index % 2 == 0 ? 0 : 0.1),
                                   (index % 2 == 0 ? 0.72 : 0.5) + warmth * 0.26, alpha))
        context.fillPath()
        context.addPath(path)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.45 * alpha))
        context.setLineWidth(edge)
        context.strokePath()
    }
}

func disc(_ context: CGContext, _ center: CGPoint, _ radius: CGFloat) {
    let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -radius * 0.12), blur: radius * 0.5,
                      color: CGColor(gray: 0, alpha: 0.5))
    context.setFillColor(CGColor(gray: 1, alpha: 0.28))
    context.fillEllipse(in: circle)
    context.restoreGState()
    context.saveGState()
    context.addEllipse(in: circle)
    context.clip()
    let shine = CGGradient(colorsSpace: space, colors: [CGColor(gray: 1, alpha: 0.75), CGColor(gray: 1, alpha: 0.12)] as CFArray,
                           locations: [0, 1])!
    context.drawLinearGradient(shine, start: CGPoint(x: circle.minX, y: circle.maxY),
                               end: CGPoint(x: circle.maxX, y: circle.minY), options: [])
    context.restoreGState()
    context.setStrokeColor(CGColor(gray: 1, alpha: 0.85))
    context.setLineWidth(radius * 0.045)
    context.strokeEllipse(in: circle)
}

let iconset = out.appendingPathComponent("AppIcon.iconset")
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        png(pixels, pixels, "AppIcon.iconset/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png") { context in
            let s = CGFloat(pixels) / 1024
            context.scaleBy(x: s, y: s)
            // Apple's icon grid: an 824 point rounded square in a 1024 canvas.
            let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                              cornerWidth: 186, cornerHeight: 186, transform: nil)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -12 * s), blur: 28 * s, color: CGColor(gray: 0, alpha: 0.35))
            context.addPath(body)
            context.setFillColor(color(0.68, 0.6, 0.18))
            context.fillPath()
            context.restoreGState()
            context.addPath(body)
            context.clip()
            fan(context, hub: CGPoint(x: 650, y: 512), radius: 900, count: 14, alpha: 1, edge: 5)
            disc(context, CGPoint(x: 650, y: 512), 138)
        }
    }
}

// The disk image window is 660 x 400 points; Finder puts the icons' centers at
// (180, 195) and (480, 195) from the top left, and draws their names in black.
for scale in [1, 2] {
    png(660 * scale, 400 * scale, scale == 1 ? "background.png" : "background@2x.png") { context in
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        let sky = CGGradient(colorsSpace: space, colors: [color(0.68, 0.7, 0.16), color(0.74, 0.62, 0.3),
                                                          color(0.92, 0.55, 0.62)] as CFArray, locations: [0, 0.55, 1])!
        context.drawLinearGradient(sky, start: CGPoint(x: 0, y: 400), end: CGPoint(x: 660, y: 0),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        // The fan, opening up from below the window.
        let hub = CGPoint(x: 330, y: -34)
        fan(context, hub: hub, radius: 800, count: 22, alpha: 0.55, edge: 1.5)
        // Darker toward the top, for the headline.
        let shade = CGGradient(colorsSpace: space, colors: [CGColor(gray: 0, alpha: 0.55), CGColor(gray: 0, alpha: 0)] as CFArray,
                               locations: [0, 1])!
        context.drawLinearGradient(shade, start: CGPoint(x: 0, y: 400), end: CGPoint(x: 0, y: 250), options: [])
        disc(context, hub, 78)

        // A pane of frosted glass under each icon and its name.
        for x in [CGFloat(180), 480] {
            let pane = CGRect(x: x - 92, y: 104, width: 184, height: 180)
            let shape = CGPath(roundedRect: pane, cornerWidth: 34, cornerHeight: 34, transform: nil)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.4))
            context.addPath(shape)
            context.setFillColor(CGColor(gray: 1, alpha: 0.8))
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.addPath(shape)
            context.clip()
            let shine = CGGradient(colorsSpace: space, colors: [CGColor(gray: 1, alpha: 0.7), CGColor(gray: 1, alpha: 0)] as CFArray,
                                   locations: [0, 1])!
            context.drawLinearGradient(shine, start: CGPoint(x: pane.minX, y: pane.maxY),
                                       end: CGPoint(x: pane.midX, y: pane.midY), options: [])
            context.restoreGState()
            context.addPath(shape)
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
            context.setLineWidth(1.5)
            context.strokePath()
        }

        // The way across: beads that grow as they arc from the app to the folder.
        let from = CGPoint(x: 282, y: 214), over = CGPoint(x: 330, y: 270), to = CGPoint(x: 370, y: 222)
        for step in 0..<6 {
            let t = CGFloat(step) / 6.4, u = 1 - t
            let p = CGPoint(x: u * u * from.x + 2 * u * t * over.x + t * t * to.x,
                            y: u * u * from.y + 2 * u * t * over.y + t * t * to.y)
            let r = 2 + CGFloat(step) * 0.55
            context.setFillColor(CGColor(gray: 1, alpha: 0.45 + 0.09 * CGFloat(step)))
            context.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(5)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // A chevron on the curve's end, facing the way the beads travel.
        let tip = CGPoint(x: 375, y: 217), heading = atan2(to.y - over.y, to.x - over.x)
        context.move(to: CGPoint(x: tip.x - 13 * cos(heading - 0.7), y: tip.y - 13 * sin(heading - 0.7)))
        context.addLine(to: tip)
        context.addLine(to: CGPoint(x: tip.x - 13 * cos(heading + 0.7), y: tip.y - 13 * sin(heading + 0.7)))
        context.strokePath()

        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        func line(_ text: String, size: CGFloat, weight: NSFont.Weight, y: CGFloat, alpha: CGFloat) {
            let font = NSFont.systemFont(ofSize: size, weight: weight)
            let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(white: 0, alpha: 0.6)
            shadow.shadowBlurRadius = 6
            let string = NSAttributedString(string: text, attributes: [.font: rounded, .shadow: shadow,
                .foregroundColor: NSColor(white: 1, alpha: alpha)])
            string.draw(at: CGPoint(x: (660 - string.size().width) / 2, y: y))
        }
        line("Drag Élégante into Applications", size: 24, weight: .bold, y: 340, alpha: 1)
        line("then open it from there", size: 13, weight: .medium, y: 318, alpha: 0.85)
        if CommandLine.arguments.contains("unsigned") {
            line("Blocked? System Settings ▸ Privacy & Security ▸ Open Anyway", size: 11.5,
                 weight: .semibold, y: 74, alpha: 0.95)
        }
    }
}

// How the window should look, for checking the layout without opening it.
if CommandLine.arguments.contains("preview") {
    png(1320, 800, "preview.png") { context in
        let back = NSImage(contentsOf: out.appendingPathComponent("background@2x.png"))!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        back.draw(in: CGRect(x: 0, y: 0, width: 1320, height: 800))
        context.scaleBy(x: 2, y: 2)
        let app = NSImage(contentsOf: out.appendingPathComponent("AppIcon.iconset/icon_256x256.png"))!
        for (image, name, x) in [(app, "Elegante", CGFloat(180)),
                                 (NSWorkspace.shared.icon(forFile: "/Applications"), "Applications", 480)] {
            image.draw(in: CGRect(x: x - 56, y: 205 - 56, width: 112, height: 112))
            let string = NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 13),
                                                                       .foregroundColor: NSColor.black])
            string.draw(at: CGPoint(x: x - string.size().width / 2, y: 205 - 56 - 22))
        }
    }
}
