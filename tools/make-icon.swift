// Renders the 1024x1024 app icon at build time so no binary file lives in the repo.
// Design: vermilion disc (sun) over a route arc on paper background.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
let S = CGFloat(size)
// paper background
ctx.setFillColor(red: 0.980, green: 0.973, blue: 0.957, alpha: 1)
ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))
// route arc
ctx.setStrokeColor(red: 0.110, green: 0.102, blue: 0.090, alpha: 1)
ctx.setLineWidth(S * 0.035)
ctx.setLineCap(.round)
let path = CGMutablePath()
path.move(to: CGPoint(x: S * 0.16, y: S * 0.24))
path.addCurve(to: CGPoint(x: S * 0.84, y: S * 0.72),
              control1: CGPoint(x: S * 0.38, y: S * 0.62),
              control2: CGPoint(x: S * 0.62, y: S * 0.66))
ctx.addPath(path)
ctx.strokePath()
// start point
ctx.setFillColor(red: 0.110, green: 0.102, blue: 0.090, alpha: 1)
ctx.fillEllipse(in: CGRect(x: S * 0.16 - S * 0.035, y: S * 0.24 - S * 0.035,
                           width: S * 0.07, height: S * 0.07))
// vermilion sun at destination
ctx.setFillColor(red: 0.780, green: 0.243, blue: 0.114, alpha: 1)
ctx.fillEllipse(in: CGRect(x: S * 0.84 - S * 0.11, y: S * 0.72 - S * 0.11,
                           width: S * 0.22, height: S * 0.22))

guard let img = ctx.makeImage() else { exit(1) }
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let url = URL(fileURLWithPath: out)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
CGImageDestinationAddImage(dest, img, nil)
guard CGImageDestinationFinalize(dest) else { exit(1) }
print("wrote \(out)")
