// Original icon for local builds. No disc data or third-party artwork.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let rgb = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096,
                    space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let colors = [CGColor(red: 0.025, green: 0.09, blue: 0.19, alpha: 1),
              CGColor(red: 0.03, green: 0.31, blue: 0.43, alpha: 1)] as CFArray
let grad = CGGradient(colorsSpace: rgb, colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 40, y: 40), end: CGPoint(x: 984, y: 984),
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
let mint = CGColor(red: 0.38, green: 0.96, blue: 0.86, alpha: 1)
ctx.setStrokeColor(mint)
ctx.setLineCap(.round)
for i in 0...2 {
    let y = CGFloat(i * 82 + 188)
    ctx.move(to: CGPoint(x: 116, y: y + 30))
    ctx.addCurve(to: CGPoint(x: 908, y: y + 84), control1: CGPoint(x: 354, y: y + 224),
                 control2: CGPoint(x: 599, y: y - 127))
    ctx.setLineWidth(36 + 8 * CGFloat(i))
    ctx.strokePath()
}
ctx.setFillColor(CGColor(red: 1, green: 0.97, blue: 0.81, alpha: 1))
ctx.move(to: CGPoint(x: 524, y: 866))
for (c, p) in [(CGPoint(x: 552, y: 678), CGPoint(x: 748, y: 634)),
               (CGPoint(x: 552, y: 590), CGPoint(x: 524, y: 402)),
               (CGPoint(x: 496, y: 590), CGPoint(x: 300, y: 634)),
               (CGPoint(x: 496, y: 678), CGPoint(x: 524, y: 866))] {
    ctx.addQuadCurve(to: p, control: c)
}
ctx.fillPath()
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
if !CGImageDestinationFinalize(dest) { exit(1) }
