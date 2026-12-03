#!/usr/bin/env swift
//
// make-icon.swift
// Renders the final macOS AppIcon into the asset catalog: a dark rounded square,
// a white viewfinder with a centre lens, and blue accent crop marks. Writes all
// ten slots (16–1024 px). Run with `make icon`.
//

import AppKit
import CoreGraphics
import Foundation

// MARK: - Paths

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
var root = scriptURL.deletingLastPathComponent()
if root.lastPathComponent == "scripts" {
    root.deleteLastPathComponent()
} else {
    root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
}
let appIconDir = root
    .appendingPathComponent("Sources/Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true)

// MARK: - Geometry

/// The AppIcon slots. Each filename is rendered at its pixel size.
let slots: [(filename: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

let accent = CGColor(srgbRed: 0.039, green: 0.518, blue: 1.0, alpha: 1.0) // #0A84FF
let tileTop = CGColor(srgbRed: 0.173, green: 0.184, blue: 0.212, alpha: 1.0) // #2C2F36
let tileBottom = CGColor(srgbRed: 0.078, green: 0.086, blue: 0.102, alpha: 1.0) // #14161A
let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

func drawIcon(pixels: Int) -> CGImage {
    let size = CGFloat(pixels)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Could not create a \(pixels) px icon context")
    }

    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)
    context.interpolationQuality = .high

    // macOS app icons sit inside a margin and use a rounded square tile.
    let margin = size * 0.08
    let tileRect = CGRect(x: margin, y: margin, width: size - margin * 2, height: size - margin * 2)
    let tilePath = CGPath(
        roundedRect: tileRect,
        cornerWidth: tileRect.width * 0.2237,
        cornerHeight: tileRect.height * 0.2237,
        transform: nil
    )

    // Tile fill with a subtle vertical gradient.
    context.saveGState()
    context.addPath(tilePath)
    context.clip()
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: [tileTop, tileBottom] as CFArray, locations: [0, 1]) {
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: tileRect.maxY),
            end: CGPoint(x: 0, y: tileRect.minY),
            options: []
        )
    }
    context.restoreGState()

    // Hairline outline keeps the tile readable on dark wallpapers.
    context.saveGState()
    context.addPath(tilePath)
    context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08))
    context.setLineWidth(max(size * 0.004, 0.5))
    context.strokePath()
    context.restoreGState()

    // White viewfinder: four corner brackets.
    let bracketInset = size * 0.28
    let bracketLength = size * 0.115
    let lineWidth = max(size * 0.045, 1)
    context.setStrokeColor(white)
    context.setLineWidth(lineWidth)
    context.setLineCap(.round)
    context.setLineJoin(.round)

    let minX = bracketInset
    let maxX = size - bracketInset
    let minY = bracketInset
    let maxY = size - bracketInset

    func bracketPath(corner: CGPoint, horizontal: CGFloat, vertical: CGFloat) {
        context.move(to: CGPoint(x: corner.x + horizontal, y: corner.y))
        context.addLine(to: corner)
        context.addLine(to: CGPoint(x: corner.x, y: corner.y + vertical))
    }

    context.beginPath()
    bracketPath(corner: CGPoint(x: minX, y: maxY), horizontal: bracketLength, vertical: -bracketLength)
    bracketPath(corner: CGPoint(x: maxX, y: maxY), horizontal: -bracketLength, vertical: -bracketLength)
    bracketPath(corner: CGPoint(x: minX, y: minY), horizontal: bracketLength, vertical: bracketLength)
    bracketPath(corner: CGPoint(x: maxX, y: minY), horizontal: -bracketLength, vertical: bracketLength)
    context.strokePath()

    // Center lens.
    let lensRadius = size * 0.085
    let lensRect = CGRect(
        x: size / 2 - lensRadius,
        y: size / 2 - lensRadius,
        width: lensRadius * 2,
        height: lensRadius * 2
    )
    context.setLineWidth(max(size * 0.028, 1))
    context.strokeEllipse(in: lensRect)

    // Accent crop marks just outside the tile corners.
    let tickLength = size * 0.075
    let tickGap = size * 0.045
    let tickWidth = max(size * 0.022, 1)
    context.setStrokeColor(accent)
    context.setLineWidth(tickWidth)
    context.setLineCap(.round)

    let corners: [CGPoint] = [
        CGPoint(x: 0, y: 0),
        CGPoint(x: size, y: 0),
        CGPoint(x: 0, y: size),
        CGPoint(x: size, y: size),
    ]
    context.beginPath()
    for corner in corners {
        let sx: CGFloat = corner.x == 0 ? 1 : -1
        let sy: CGFloat = corner.y == 0 ? 1 : -1
        // Horizontal tick.
        context.move(to: CGPoint(x: corner.x + sx * tickGap, y: corner.y + sy * tickGap))
        context.addLine(to: CGPoint(x: corner.x + sx * (tickGap + tickLength), y: corner.y + sy * tickGap))
        // Vertical tick.
        context.move(to: CGPoint(x: corner.x + sx * tickGap, y: corner.y + sy * tickGap))
        context.addLine(to: CGPoint(x: corner.x + sx * tickGap, y: corner.y + sy * (tickGap + tickLength)))
    }
    context.strokePath()

    guard let image = context.makeImage() else {
        fatalError("Could not snapshot the \(pixels) px icon")
    }
    return image
}

// MARK: - Write

try! FileManager.default.createDirectory(at: appIconDir, withIntermediateDirectories: true)
for slot in slots {
    let image = drawIcon(pixels: slot.pixels)
    let representation = NSBitmapImageRep(cgImage: image)
    guard let png = representation.representation(using: .png, properties: [:]) else {
        fatalError("Could not encode \(slot.filename)")
    }
    try! png.write(to: appIconDir.appendingPathComponent(slot.filename))
    print("wrote \(slot.filename) (\(slot.pixels) px)")
}
