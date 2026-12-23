import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS Sequoia icon safe inset (~10% padding)
    let inset = s * 0.098
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225

    // Subtle drop shadow
    ctx.saveGState()
    let shadowPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.04, color: CGColor(red: 0.02, green: 0.06, blue: 0.16, alpha: 0.36))
    ctx.addPath(shadowPath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.18, blue: 0.42, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle
    ctx.saveGState()
    ctx.addPath(shadowPath)
    ctx.clip()

    // Deep indigo -> electric cobalt -> crisp teal gradient
    let gradColors = [
        CGColor(red: 0.07, green: 0.11, blue: 0.24, alpha: 1.0),
        CGColor(red: 0.10, green: 0.30, blue: 0.72, alpha: 1.0),
        CGColor(red: 0.07, green: 0.67, blue: 0.74, alpha: 1.0)
    ] as CFArray
    let gradLocations: [CGFloat] = [0.0, 0.56, 1.0]
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: gradLocations) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: cardRect.minX, y: cardRect.minY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.maxY),
            options: []
        )
    }

    // Soft radial glow top-right
    let glowColors = [
        CGColor(red: 0.45, green: 0.96, blue: 0.95, alpha: 0.38),
        CGColor(red: 0.45, green: 0.96, blue: 0.95, alpha: 0.0)
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        let center = CGPoint(x: cardRect.maxX * 0.78, y: cardRect.maxY * 0.80)
        ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: cardRect.width * 0.58, options: [])
    }

    // Subtle glass rim border
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1, s * 0.012))
    ctx.addPath(shadowPath)
    ctx.strokePath()

    // Draw minimalist SSHFS glyph: a sleek mounted drive with connected network link dots
    let cx = s * 0.5
    let driveW = cardRect.width * 0.60
    let driveH = cardRect.height * 0.26
    let driveRect = CGRect(x: cx - driveW / 2, y: cardRect.minY + cardRect.height * 0.24, width: driveW, height: driveH)
    let drivePath = CGPath(roundedRect: driveRect, cornerWidth: driveH * 0.32, cornerHeight: driveH * 0.32, transform: nil)

    // Upper cloud/node arch (remote server nodes)
    let nodeY = cardRect.minY + cardRect.height * 0.66
    let span = driveW * 0.40
    let sideRadius = s * 0.052
    let lineW = max(1.5, s * 0.036)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.90))
    ctx.setLineWidth(lineW)
    ctx.setLineCap(.butt)
    ctx.setLineJoin(.round)

    // Vertical stem from drive to central node
    ctx.move(to: CGPoint(x: cx, y: driveRect.maxY - s * 0.01))
    ctx.addLine(to: CGPoint(x: cx, y: nodeY - s * 0.05))
    ctx.strokePath()

    // Horizontal link bar connecting remote nodes (stop at circle centers, drawn cleanly underneath solid circles)
    ctx.move(to: CGPoint(x: cx - span, y: nodeY))
    ctx.addLine(to: CGPoint(x: cx + span, y: nodeY))
    ctx.strokePath()

    // Remote nodes (two side nodes + central active node)
    func drawCircle(x: CGFloat, y: CGFloat, radius: CGFloat, fill: CGColor, stroke: CGColor? = nil) {
        let r = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
        ctx.setFillColor(fill)
        ctx.fillEllipse(in: r)
        if let stroke {
            ctx.setStrokeColor(stroke)
            ctx.setLineWidth(max(1, s * 0.014))
            ctx.strokeEllipse(in: r)
        }
    }

    drawCircle(x: cx - span, y: nodeY, radius: sideRadius, fill: CGColor(red: 1, green: 1, blue: 1, alpha: 1.0))
    drawCircle(x: cx + span, y: nodeY, radius: sideRadius, fill: CGColor(red: 1, green: 1, blue: 1, alpha: 1.0))
    drawCircle(x: cx, y: nodeY, radius: s * 0.070, fill: CGColor(red: 0.25, green: 0.90, blue: 0.56, alpha: 1.0), stroke: CGColor(red: 1, green: 1, blue: 1, alpha: 1.0))

    // Drive body (solid crisp white pill)
    ctx.addPath(drivePath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1.0))
    ctx.fillPath()

    // Drive slot & status LED inside pill
    let slotW = driveW * 0.46
    let slotH = max(2, driveH * 0.14)
    let slotRect = CGRect(x: driveRect.minX + driveW * 0.13, y: driveRect.midY - slotH / 2, width: slotW, height: slotH)
    let slotPath = CGPath(roundedRect: slotRect, cornerWidth: slotH / 2, cornerHeight: slotH / 2, transform: nil)
    ctx.addPath(slotPath)
    ctx.setFillColor(CGColor(red: 0.11, green: 0.24, blue: 0.56, alpha: 0.32))
    ctx.fillPath()

    drawCircle(
        x: driveRect.maxX - driveW * 0.16,
        y: driveRect.midY,
        radius: driveH * 0.17,
        fill: CGColor(red: 0.16, green: 0.78, blue: 0.40, alpha: 1.0)
    )

    ctx.restoreGState()

    guard let image = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: image)
    return rep.representation(using: .png, properties: [:])
}

// Write Apple ICNS container directly using PNG chunks (supported on macOS 10.7+)
let icnsEntries: [(String, Int)] = [
    ("icp4", 16),   // 16x16
    ("ic11", 32),   // 16x16@2x
    ("icp5", 32),   // 32x32
    ("ic12", 64),   // 32x32@2x
    ("ic07", 128),  // 128x128
    ("ic13", 256),  // 128x128@2x
    ("ic08", 256),  // 256x256
    ("ic14", 512),  // 256x256@2x
    ("ic09", 512),  // 512x512
    ("ic10", 1024)  // 512x512@2x
]

var renderedCache: [Int: Data] = [:]
var body = Data()

func appendBE32(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

for (osType, px) in icnsEntries {
    let pngData: Data
    if let cached = renderedCache[px] {
        pngData = cached
    } else {
        guard let rendered = renderIcon(size: px) else {
            fputs("Failed to render \(px)x\(px)\n", stderr)
            exit(1)
        }
        renderedCache[px] = rendered
        pngData = rendered
    }
    body.append(contentsOf: osType.utf8)
    appendBE32(UInt32(8 + pngData.count), to: &body)
    body.append(pngData)
}

var icnsData = Data()
icnsData.append(contentsOf: "icns".utf8)
appendBE32(UInt32(8 + body.count), to: &icnsData)
icnsData.append(body)
try icnsData.write(to: outputURL)

print("Generated ICNS (\(icnsData.count) bytes) at \(outputURL.path)")
