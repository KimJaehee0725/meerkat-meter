import AppKit

// Pass an output PNG path. Add "mark" for the monochrome menu bar mark.
let mark = CommandLine.arguments.dropFirst(2).first == "mark"
let dimension = mark ? 256 : 1024
let size = NSSize(width: dimension, height: dimension)
let image = NSImage(size: size, flipped: false) { _ in
    let context = NSGraphicsContext.current!.cgContext
    context.saveGState()
    defer { context.restoreGState() }
    context.scaleBy(x: CGFloat(dimension) / 1024, y: CGFloat(dimension) / 1024)
    func color(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    if !mark {
        let tile = NSBezierPath(roundedRect: NSRect(x: 24, y: 24, width: 976, height: 976), xRadius: 218, yRadius: 218)
        tile.addClip()
        NSGradient(colors: [color(0x963A54), color(0xF39C72), color(0xFFD29A)])!.draw(in: tile, angle: -90)
    }

    // The sun touches the distant ridge between the two silhouettes.
    let sun = NSBezierPath(ovalIn: NSRect(x: 385, y: 363, width: 254, height: 254))
    (mark ? NSColor.black : color(0xFFE5A8)).setFill()
    sun.fill()

    if !mark {
        color(0xBB6270).setFill()
        let ridge = NSBezierPath()
        ridge.move(to: NSPoint(x: 24, y: 405))
        ridge.curve(to: NSPoint(x: 1000, y: 391), controlPoint1: NSPoint(x: 285, y: 482), controlPoint2: NSPoint(x: 717, y: 329))
        ridge.line(to: NSPoint(x: 1000, y: 24))
        ridge.line(to: NSPoint(x: 24, y: 24))
        ridge.close()
        ridge.fill()
        color(0x553445).setFill()
        let foreground = NSBezierPath()
        foreground.move(to: NSPoint(x: 24, y: 196))
        foreground.curve(to: NSPoint(x: 1000, y: 199), controlPoint1: NSPoint(x: 390, y: 243), controlPoint2: NSPoint(x: 729, y: 222))
        foreground.line(to: NSPoint(x: 1000, y: 24))
        foreground.line(to: NSPoint(x: 24, y: 24))
        foreground.close()
        foreground.fill()
    }

    func meerkat(x: CGFloat, scale: CGFloat, tailOutward: CGFloat) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: x, y: 195)
        context.scaleBy(x: scale, y: scale)
        let coat = mark ? NSColor.black : color(0x422739)
        coat.setFill()

        let tail = NSBezierPath()
        tail.move(to: NSPoint(x: tailOutward * 52, y: 84))
        tail.curve(to: NSPoint(x: tailOutward * 181, y: 17), controlPoint1: NSPoint(x: tailOutward * 92, y: 56), controlPoint2: NSPoint(x: tailOutward * 149, y: 20))
        tail.curve(to: NSPoint(x: tailOutward * 56, y: 28), controlPoint1: NSPoint(x: tailOutward * 178, y: 1), controlPoint2: NSPoint(x: tailOutward * 102, y: 4))
        tail.close()
        tail.fill()

        let body = NSBezierPath()
        body.move(to: NSPoint(x: -68, y: 0))
        body.curve(to: NSPoint(x: -43, y: 357), controlPoint1: NSPoint(x: -101, y: 153), controlPoint2: NSPoint(x: -64, y: 307))
        body.curve(to: NSPoint(x: -72, y: 450), controlPoint1: NSPoint(x: -42, y: 392), controlPoint2: NSPoint(x: -70, y: 407))
        body.curve(to: NSPoint(x: 72, y: 450), controlPoint1: NSPoint(x: -89, y: 557), controlPoint2: NSPoint(x: 89, y: 557))
        body.curve(to: NSPoint(x: 43, y: 357), controlPoint1: NSPoint(x: 70, y: 407), controlPoint2: NSPoint(x: 42, y: 392))
        body.curve(to: NSPoint(x: 68, y: 0), controlPoint1: NSPoint(x: 61, y: 307), controlPoint2: NSPoint(x: 101, y: 153))
        body.close()
        body.fill()
        for earX in [-77, 43] {
            NSBezierPath(ovalIn: NSRect(x: earX, y: 475, width: 34, height: 41)).fill()
        }

        if !mark {
            color(0x80505A).setStroke()
            for (height, width) in [(92, 45), (136, 44), (180, 40)] {
                let stripe = NSBezierPath()
                stripe.move(to: NSPoint(x: -width, y: height + 9))
                stripe.curve(to: NSPoint(x: width, y: height + 7), controlPoint1: NSPoint(x: -width / 3, y: height - 8), controlPoint2: NSPoint(x: width / 3, y: height - 8))
                stripe.lineWidth = 12
                stripe.lineCapStyle = .round
                stripe.stroke()
            }
        }
    }

    meerkat(x: 340, scale: 1.08, tailOutward: -1)
    meerkat(x: 684, scale: 0.94, tailOutward: 1)
    return true
}
var canvas = NSRect(origin: .zero, size: size)
let bitmap = NSBitmapImageRep(cgImage: image.cgImage(forProposedRect: &canvas, context: nil, hints: nil)!)
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
