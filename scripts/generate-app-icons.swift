import AppKit
import Darwin
import Foundation

private struct Palette {
    let name: String
    let top, bottom, night, accent: UInt32
}

private let palettes = [
    Palette(name: "Aurora", top: 0x119FB3, bottom: 0x10488E, night: 0x0B243F, accent: 0x61F1D8),
    Palette(name: "Obsidian", top: 0x545A65, bottom: 0x20222D, night: 0x14171B, accent: 0xFFD38B),
    Palette(name: "Emerald", top: 0x11976B, bottom: 0x075348, night: 0x072A26, accent: 0xC5F88C),
    Palette(name: "Sunset", top: 0xF96D47, bottom: 0xA01D45, night: 0x421725, accent: 0xFFDC88)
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

    // 两条相向的对话折角合成 S，ICNS 和侧栏 PNG 都保留透明外缘。
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 186, cornerHeight: 186, transform: nil)
    paint(tile, from: dark ? theme.bottom : theme.top, to: dark ? theme.night : theme.bottom, shadow: 12)
    let stroke = CGMutablePath()
    stroke.move(to: CGPoint(x: 752, y: 768))
    stroke.addLine(to: CGPoint(x: 432, y: 768))
    stroke.addCurve(to: CGPoint(x: 432, y: 456), control1: CGPoint(x: 205, y: 768), control2: CGPoint(x: 205, y: 456))
    stroke.addLine(to: CGPoint(x: 592, y: 456))
    stroke.addLine(to: CGPoint(x: 480, y: 568))
    stroke.addLine(to: CGPoint(x: 432, y: 568))
    stroke.addCurve(to: CGPoint(x: 432, y: 656), control1: CGPoint(x: 362, y: 568), control2: CGPoint(x: 362, y: 656))
    stroke.addLine(to: CGPoint(x: 640, y: 656))
    stroke.closeSubpath()
    var turn = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 1024, ty: 1024)
    if let response = stroke.copy(using: &turn) {
        paint(response, from: theme.top, to: theme.accent, shadow: 10)
    }
    paint(stroke, from: 0xFFFFFF, to: 0xE8F4FA, shadow: 8)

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
    print("Generated four icon themes in \(arguments[0])")
} catch {
    let message = "error: \(error.localizedDescription)\n"
    FileHandle.standardError.write(Data(message.utf8))
    exit(EXIT_FAILURE)
}
