// Renders the app icon: a teal sine-shaped wave on a white rounded square, following the macOS icon grid.
// Usage: swift scripts/make-app-icon.swift <output.png>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let canvas = 1024
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
let teal = CGColor(srgbRed: 78 / 255, green: 193 / 255, blue: 175 / 255, alpha: 1)

guard let context = CGContext(
    data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { fatalError("Cannot create bitmap context") }
context.setAllowsAntialiasing(true)
context.interpolationQuality = .high

// Icon body: 824 pt square inside the 1024 pt canvas, with a soft shadow.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185.4, cornerHeight: 185.4, transform: nil)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.28))
context.setFillColor(CGColor(gray: 1, alpha: 1))
context.addPath(bodyPath)
context.fillPath()
context.restoreGState()
context.setStrokeColor(CGColor(gray: 0, alpha: 0.06))
context.setLineWidth(2)
context.addPath(bodyPath)
context.strokePath()

// Wave: a slice of a sine curve from phase -pi/3 to 2*pi + pi/3. Both ends stop short of the extremes,
// the left end low and the right end high, with the same horizontal scale per radian as before.
let width = 516.0
let amplitude = 100.0
let startPhase = -Double.pi / 3
let phaseSpan = 8 * Double.pi / 3
let left = 512 - width / 2
let wave = CGMutablePath()
let steps = 240
for step in 0 ... steps {
    let progress = Double(step) / Double(steps)
    let point = CGPoint(x: left + progress * width, y: 512 + amplitude * sin(startPhase + progress * phaseSpan))
    if step == 0 { wave.move(to: point) } else { wave.addLine(to: point) }
}

context.setStrokeColor(teal)
context.setLineWidth(56)
context.setLineCap(.round)
context.setLineJoin(.round)
context.addPath(wave)
context.strokePath()

guard let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(
          URL(fileURLWithPath: output) as CFURL, UTType.png.identifier as CFString, 1, nil
      )
else { fatalError("Cannot write \(output)") }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Cannot finalize \(output)") }
