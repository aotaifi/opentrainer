// Draws the app icon: swift scripts/make-icon.swift <output.png>
import AppKit
let size = 1024.0
let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(CGColor(srgbRed: 0.067, green: 0.09, blue: 0.098, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: size, height: size))
func bar(_ x: Double, _ height: Double, _ alpha: Double) {
    let path = CGMutablePath(), lean = height * 0.25, y = (size - height) / 2
    path.addLines(between: [CGPoint(x: x, y: y), CGPoint(x: x + 170, y: y), CGPoint(x: x + 170 + lean, y: y + height), CGPoint(x: x + lean, y: y + height)])
    path.closeSubpath()
    context.setLineJoin(.round); context.setLineWidth(44)
    context.setFillColor(CGColor(srgbRed: 0.859, green: 0.98, blue: 0.522, alpha: alpha))
    context.setStrokeColor(CGColor(srgbRed: 0.859, green: 0.98, blue: 0.522, alpha: alpha))
    context.addPath(path); context.drawPath(using: .fillStroke)
}
bar(357, 560, 1)
let image = NSBitmapImageRep(cgImage: context.makeImage()!)
try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
