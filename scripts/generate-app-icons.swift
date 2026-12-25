import AppKit
import Darwin
import Foundation

private struct Palette {
    let name: String
    let top, bottom, night, accent: UInt32
    var outline: UInt32? = nil
    var replyTop: UInt32? = nil
}

private let palettes = [
    Palette(name: "Aurora", top: 0x087BA2, bottom: 0x073566, night: 0x061932, accent: 0x51E8CA),
    Palette(name: "Obsidian", top: 0x535A62, bottom: 0x24282E, night: 0x14171B, accent: 0xFFD38B),
    Palette(name: "Emerald", top: 0x13815D, bottom: 0x07463E, night: 0x072A26, accent: 0xC5F88C),
    Palette(name: "Sunset", top: 0xE5553C, bottom: 0x8B2038, night: 0x421725, accent: 0xFFDC88),
    Palette(name: "Pearl", top: 0xFFFFFF, bottom: 0xF5F6F8, night: 0xE0E3E9, accent: 0x191D27, outline: 0x394050, replyTop: 0x434C60),
    Palette(name: "Orbit", top: 0xFFFFFF, bottom: 0xF5FAFF, night: 0xDAE9F4, accent: 0x1564DB, outline: 0x197CA9, replyTop: 0x2ACEC0)
]

private enum IconGenerationError: LocalizedError {
    case usage
    case unsupportedOption
    case outputDirectoryMissing
    case bitmapUnavailable
    case pngEncodingFailed
    case iconutilFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .usage:
            "Usage: swift scripts/generate-app-icons.swift <existing-resources-directory> (or --help)"
        case .unsupportedOption:
            "This script accepts a resources directory, not an option. Use --help for usage."
        case .outputDirectoryMissing:
            "The output directory does not exist. Create the folder and pass its path."
        case .bitmapUnavailable:
            "Could not allocate the icon bitmap. Check available memory and retry."
        case .pngEncodingFailed:
            "Could not encode the rendered icon as PNG."
        case let .iconutilFailed(status):
            "iconutil failed with exit code \(status). Verify the iconset files and retry."
        }
    }
}

private func color(_ hex: UInt32) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: 1
    )
}

private func renderIcon(theme: Palette, dark: Bool, pixels: Int, destination: URL) throws {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw IconGenerationError.bitmapUnavailable
    }

    let context = graphics.cgContext
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    func paint(_ path: CGPath, from top: UInt32, to bottom: UInt32, shadow: CGFloat) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -shadow * scale), blur: 2 * shadow * scale,
                          color: CGColor(gray: 0, alpha: 0.22))
        context.addPath(path)
        context.setFillColor(color(bottom))
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(path)
        context.clip()
        let bounds = path.boundingBoxOfPath
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                     colors: [color(top), color(bottom)] as CFArray, locations: nil) {
            context.drawLinearGradient(gradient, start: CGPoint(x: bounds.midX, y: bounds.maxY),
                                       end: CGPoint(x: bounds.midX, y: bounds.minY), options: [])
        }
        context.restoreGState()
    }

    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 186, cornerHeight: 186, transform: nil)
    paint(tile, from: dark ? theme.bottom : theme.top, to: dark ? theme.night : theme.bottom, shadow: 12)

    // Two offset speech bubbles. The lower bubble covers the end of the second line.
    let prompt = CGMutablePath()
    prompt.move(to: CGPoint(x: 226, y: 350))
    prompt.addLine(to: CGPoint(x: 226, y: 661))
    prompt.addArc(tangent1End: CGPoint(x: 226, y: 783), tangent2End: CGPoint(x: 348, y: 783), radius: 122)
    prompt.addLine(to: CGPoint(x: 554, y: 783))
    prompt.addArc(tangent1End: CGPoint(x: 676, y: 783), tangent2End: CGPoint(x: 676, y: 661), radius: 122)
    prompt.addLine(to: CGPoint(x: 676, y: 566))
    prompt.addArc(tangent1End: CGPoint(x: 676, y: 444), tangent2End: CGPoint(x: 554, y: 444), radius: 122)
    prompt.addLine(to: CGPoint(x: 340, y: 444))
    prompt.closeSubpath()
    if let outline = theme.outline {
        context.setStrokeColor(color(outline))
        context.setLineWidth(46)
        context.setLineJoin(.round)
        context.addPath(prompt)
        context.strokePath()
    } else {
        paint(prompt, from: 0xFFFFFF, to: 0xDFEFF7, shadow: 14)
    }
    context.setFillColor(color(theme.outline ?? theme.bottom))
    for (y, width) in [(650.0, 250.0), (555.0, 106.0)] {
        context.addPath(CGPath(roundedRect: CGRect(x: 320, y: y, width: width, height: 50),
                               cornerWidth: 25, cornerHeight: 25, transform: nil))
        context.fillPath()
    }

    let reply = CGMutablePath()
    reply.move(to: CGPoint(x: 800, y: 204))
    reply.addLine(to: CGPoint(x: 800, y: 436))
    reply.addCurve(to: CGPoint(x: 622, y: 614), control1: CGPoint(x: 800, y: 535), control2: CGPoint(x: 721, y: 614))
    reply.addCurve(to: CGPoint(x: 444, y: 436), control1: CGPoint(x: 523, y: 614), control2: CGPoint(x: 444, y: 535))
    reply.addCurve(to: CGPoint(x: 622, y: 258), control1: CGPoint(x: 444, y: 337), control2: CGPoint(x: 523, y: 258))
    reply.addLine(to: CGPoint(x: 710, y: 258))
    reply.closeSubpath()
    if theme.outline != nil {
        context.addPath(reply)
        context.setStrokeColor(color(theme.top))
        context.setLineWidth(46)
        context.strokePath()
    }
    paint(reply, from: theme.replyTop ?? theme.accent, to: theme.accent, shadow: theme.outline == nil ? 18 : 6)

    let glint = CGMutablePath()
    glint.move(to: CGPoint(x: 622, y: 553))
    glint.addQuadCurve(to: CGPoint(x: 739, y: 436), control: CGPoint(x: 645, y: 459))
    glint.addQuadCurve(to: CGPoint(x: 622, y: 319), control: CGPoint(x: 645, y: 413))
    glint.addQuadCurve(to: CGPoint(x: 505, y: 436), control: CGPoint(x: 599, y: 413))
    glint.addQuadCurve(to: CGPoint(x: 622, y: 553), control: CGPoint(x: 599, y: 459))
    glint.closeSubpath()
    context.addPath(glint)
    context.setFillColor(color(theme.outline != nil ? theme.top : (dark ? theme.night : theme.bottom)))
    context.fillPath()

    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw IconGenerationError.pngEncodingFailed
    }
    try png.write(to: destination, options: .atomic)
}

private func buildIcns(theme: Palette, dark: Bool, destination: URL) throws {
    let iconset = FileManager.default.temporaryDirectory
        .appendingPathComponent("snapai-\(UUID().uuidString).iconset", isDirectory: true)
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: iconset) }

    for size in [16, 32, 128, 256, 512] {
        try renderIcon(theme: theme, dark: dark, pixels: size,
                       destination: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
        try renderIcon(theme: theme, dark: dark, pixels: size * 2,
                       destination: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", iconset.path, "-o", destination.path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw IconGenerationError.iconutilFailed(process.terminationStatus)
    }
}

private func generateIcons(in directory: URL) throws {
    for theme in palettes {
        for dark in [false, true] {
            let appearance = dark ? "Dark" : "Light"
            let name = "AppIcon-\(theme.name)-\(appearance)"
            try renderIcon(theme: theme, dark: dark, pixels: 1024,
                           destination: directory.appendingPathComponent("\(name).png"))

            guard theme.name == "Aurora" else { continue }
            try renderIcon(theme: theme, dark: dark, pixels: 1024,
                           destination: directory.appendingPathComponent("AppIcon\(appearance).png"))
            try buildIcns(theme: theme, dark: dark,
                          destination: directory.appendingPathComponent("AppIcon\(appearance).icns"))
        }
    }
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments == ["--help"] || arguments == ["-h"] {
        print("Usage: swift scripts/generate-app-icons.swift <existing-resources-directory>")
        exit(EXIT_SUCCESS)
    }
    guard arguments.count == 1 else { throw IconGenerationError.usage }
    guard !arguments[0].hasPrefix("-") else { throw IconGenerationError.unsupportedOption }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: arguments[0], isDirectory: &isDirectory),
          isDirectory.boolValue else {
        throw IconGenerationError.outputDirectoryMissing
    }
    try generateIcons(in: URL(fileURLWithPath: arguments[0], isDirectory: true))
    print("Generated six icon themes in \(arguments[0])")
} catch {
    let message = "error: \(error.localizedDescription)\n"
    FileHandle.standardError.write(Data(message.utf8))
    exit(EXIT_FAILURE)
}
