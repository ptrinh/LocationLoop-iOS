// Renders the app icon from the same geometry as design/logo.svg.
// Usage: swift design/make-icon.swift <output.png> [size]
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.png> [size]\n".utf8))
    exit(2)
}
let size = arguments.count > 2 ? Int(arguments[2]) ?? 1024 : 1024
let scale = CGFloat(size) / 1024

func color(_ hex: UInt32) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
// SVG coordinates: origin at the top left, y down.
context.translateBy(x: 0, y: CGFloat(size))
context.scaleBy(x: scale, y: -scale)

func gradient(_ from: UInt32, _ to: UInt32) -> CGGradient {
    CGGradient(colorsSpace: space, colors: [color(from), color(to)] as CFArray, locations: [0, 1])!
}

// Background
context.drawLinearGradient(gradient(0x12304A, 0x0A1422), start: .zero, end: CGPoint(x: 1024, y: 1024),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

// Loop: an open ring that ends in an arrowhead.
let middle = CGPoint(x: 512, y: 512), loopRadius: CGFloat = 330
// Angles from the +x axis in y-down coordinates, so they grow clockwise on screen.
let startAngle = -50 * CGFloat.pi / 180, endAngle = 244 * CGFloat.pi / 180
let arc = CGMutablePath()
arc.addArc(center: middle, radius: loopRadius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
let end = CGPoint(x: middle.x + loopRadius * cos(endAngle), y: middle.y + loopRadius * sin(endAngle))
let along = CGPoint(x: -sin(endAngle), y: cos(endAngle)), outward = CGPoint(x: cos(endAngle), y: sin(endAngle))
let head = CGMutablePath()
head.move(to: CGPoint(x: end.x + along.x * 112, y: end.y + along.y * 112))
head.addLine(to: CGPoint(x: end.x + outward.x * 78, y: end.y + outward.y * 78))
head.addLine(to: CGPoint(x: end.x - outward.x * 78, y: end.y - outward.y * 78))
head.closeSubpath()

let loop = CGMutablePath()
loop.addPath(arc.copy(strokingWithWidth: 64, lineCap: .round, lineJoin: .round, miterLimit: 10))
loop.addPath(head)
loop.addPath(head.copy(strokingWithWidth: 20, lineCap: .round, lineJoin: .round, miterLimit: 10))
context.saveGState()
context.addPath(loop)
context.clip(using: .winding)
context.drawLinearGradient(gradient(0x2DE2C5, 0x5B8CFF), start: CGPoint(x: 200, y: 824), end: CGPoint(x: 824, y: 200),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
context.restoreGState()

// Pin: a circle and the two tangents from the tip.
let center = CGPoint(x: 512, y: 452), radius: CGFloat = 118, tip = CGPoint(x: 512, y: 652)
let half = acos(radius / (tip.y - center.y))
let pin = CGMutablePath()
pin.move(to: tip)
pin.addArc(center: center, radius: radius, startAngle: .pi / 2 + half, endAngle: .pi / 2 - half, clockwise: false)
pin.closeSubpath()
context.setFillColor(color(0xFFFFFF))
context.addPath(pin)
context.fillPath()
context.setFillColor(color(0x12304A))
context.fillEllipse(in: CGRect(x: center.x - 46, y: center.y - 46, width: 92, height: 92))

let url = URL(fileURLWithPath: arguments[1])
guard let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    exit(1)
}
CGImageDestinationAddImage(destination, image, nil)
exit(CGImageDestinationFinalize(destination) ? 0 : 1)
