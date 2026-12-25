#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct IconVariant {
    let filename: String
    let pixels: Int
}

private let variants: [IconVariant] = [
    IconVariant(filename: "icon_16x16.png", pixels: 16),
    IconVariant(filename: "icon_16x16@2x.png", pixels: 32),
    IconVariant(filename: "icon_32x32.png", pixels: 32),
    IconVariant(filename: "icon_32x32@2x.png", pixels: 64),
    IconVariant(filename: "icon_128x128.png", pixels: 128),
    IconVariant(filename: "icon_128x128@2x.png", pixels: 256),
    IconVariant(filename: "icon_256x256.png", pixels: 256),
    IconVariant(filename: "icon_256x256@2x.png", pixels: 512),
    IconVariant(filename: "icon_512x512.png", pixels: 512),
    IconVariant(filename: "icon_512x512@2x.png", pixels: 1024),
]

private func makeSquirclePath(in rect: CGRect, exponent: CGFloat = 5.0, segments: Int = 360) -> CGPath {
    let path = CGMutablePath()
    let centerX = rect.midX
    let centerY = rect.midY
    let radiusX = rect.width * 0.5
    let radiusY = rect.height * 0.5
    let power = 2.0 / exponent

    for i in 0..<segments {
        let theta = (CGFloat(i) / CGFloat(segments)) * (2.0 * .pi)
        let cosT = cos(theta)
        let sinT = sin(theta)
        let x = centerX + radiusX * (cosT >= 0 ? 1 : -1) * pow(abs(cosT), power)
        let y = centerY + radiusY * (sinT >= 0 ? 1 : -1) * pow(abs(sinT), power)
        if i == 0 {
            path.move(to: CGPoint(x: x, y: y))
        } else {
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
    path.closeSubpath()
    return path
}

private func renderIcon(pixels: Int) -> CGImage? {
    let size = CGFloat(pixels)
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: nil,
              width: pixels,
              height: pixels,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          )
    else {
        return nil
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

    let margin = size * 0.09765625
    let squircleRect = CGRect(
        x: margin,
        y: margin,
        width: size - 2.0 * margin,
        height: size - 2.0 * margin
    )
    let squirclePath = makeSquirclePath(in: squircleRect)

    // Subtle grounding shadow matching macOS icon grid
    if pixels >= 32 {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -size * 0.012),
            blur: size * 0.028,
            color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.34])
        )
        ctx.addPath(squirclePath)
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.024, 0.024, 0.031, 1.0])!)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Deep pitch-black squircle body (#060608 bottom -> #111114 top)
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    let bodyColors = [
        CGColor(colorSpace: colorSpace, components: [0x11 / 255.0, 0x11 / 255.0, 0x14 / 255.0, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0x06 / 255.0, 0x06 / 255.0, 0x08 / 255.0, 1.0])!,
    ] as CFArray
    if let bodyGradient = CGGradient(colorsSpace: colorSpace, colors: bodyColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bodyGradient,
            start: CGPoint(x: squircleRect.midX, y: squircleRect.maxY),
            end: CGPoint(x: squircleRect.midX, y: squircleRect.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Delicate top specular arc sheen (white 0.08 -> transparent)
    ctx.saveGState()
    let arcCenter = CGPoint(x: squircleRect.midX, y: squircleRect.maxY + squircleRect.height * 0.24)
    let arcRect = CGRect(
        x: squircleRect.minX - squircleRect.width * 0.28,
        y: squircleRect.maxY - squircleRect.height * 0.40,
        width: squircleRect.width * 1.56,
        height: squircleRect.height * 1.28
    )
    ctx.addEllipse(in: arcRect)
    ctx.clip()

    let sheenColors = [
        CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.08])!,
        CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.025])!,
        CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.0])!,
    ] as CFArray
    if let sheenGradient = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 0.48, 1.0]) {
        ctx.drawLinearGradient(
            sheenGradient,
            start: CGPoint(x: squircleRect.midX, y: squircleRect.maxY),
            end: CGPoint(x: squircleRect.midX, y: arcCenter.y - arcRect.height * 0.5),
            options: [.drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    // Faint 0.8% inner hairline border
    let hairlineWidth = max(0.75, size * 0.008)
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.setLineWidth(hairlineWidth)
    ctx.replacePathWithStrokedPath()
    ctx.clip()

    let borderColors = [
        CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.14])!,
        CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.05])!,
        CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.03])!,
    ] as CFArray
    if let borderGradient = CGGradient(colorsSpace: colorSpace, colors: borderColors, locations: [0.0, 0.45, 1.0]) {
        ctx.drawLinearGradient(
            borderGradient,
            start: CGPoint(x: squircleRect.midX, y: squircleRect.maxY),
            end: CGPoint(x: squircleRect.midX, y: squircleRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // Centered 5-bar pure white liquid harmonic waveform emblem
    let barHeights: [CGFloat] = [0.19, 0.37, 0.53, 0.37, 0.19]
    let barWidth = squircleRect.width * 0.082
    let barGap = squircleRect.width * 0.058
    let totalWidth = CGFloat(barHeights.count) * barWidth + CGFloat(barHeights.count - 1) * barGap
    let startX = squircleRect.midX - totalWidth * 0.5
    let centerY = squircleRect.midY
    let white = CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 1.0])!

    if pixels >= 64 {
        ctx.setShadow(
            offset: .zero,
            blur: size * 0.022,
            color: CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.16])
        )
    }
    ctx.setFillColor(white)

    for (index, ratio) in barHeights.enumerated() {
        let height = max(barWidth, squircleRect.height * ratio)
        let x = startX + CGFloat(index) * (barWidth + barGap)
        let y = centerY - height * 0.5
        let barRect = CGRect(x: x, y: y, width: barWidth, height: height)
        let radius = barWidth * 0.5
        let barPath = CGPath(roundedRect: barRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.addPath(barPath)
        ctx.fillPath()
    }

    ctx.restoreGState()
    return ctx.makeImage()
}

private func writePNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(
        url as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        throw NSError(
            domain: "GenerateIcon",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination at \(url.path)"]
        )
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(
            domain: "GenerateIcon",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "Failed to write PNG at \(url.path)"]
        )
    }
}

guard CommandLine.arguments.count >= 2 else {
    FileHandle.standardError.write(Data("Usage: swift scripts/generate-icon.swift <output.iconset>\n".utf8))
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let fileManager = FileManager.default

do {
    try fileManager.createDirectory(at: outputURL, withIntermediateDirectories: true)
    for variant in variants {
        guard let image = renderIcon(pixels: variant.pixels) else {
            throw NSError(
                domain: "GenerateIcon",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Failed to render \(variant.filename)"]
            )
        }
        try writePNG(image, to: outputURL.appendingPathComponent(variant.filename))
    }
} catch {
    FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
