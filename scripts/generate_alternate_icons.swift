#!/usr/bin/env swift

import Foundation
import CoreGraphics
import ImageIO

struct IconVariant {
    let name: String
    let sourceFileName: String
    let hexColor: String
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat
}

let variants: [IconVariant] = [
    IconVariant(name: "Indigo", sourceFileName: "royal_indigo.png", hexColor: "#4F46E5", r: 79/255.0, g: 70/255.0, b: 229/255.0),
    IconVariant(name: "Emerald", sourceFileName: "emerald_green.png", hexColor: "#059669", r: 5/255.0, g: 150/255.0, b: 105/255.0),
    IconVariant(name: "Teal", sourceFileName: "oceanic_teal.png", hexColor: "#0D9488", r: 13/255.0, g: 148/255.0, b: 136/255.0),
    IconVariant(name: "Amber", sourceFileName: "golden_amber.png", hexColor: "#D97706", r: 217/255.0, g: 119/255.0, b: 6/255.0),
    IconVariant(name: "Rose", sourceFileName: "ruby_rose.png", hexColor: "#E11D48", r: 225/255.0, g: 29/255.0, b: 72/255.0)
]

let fileManager = FileManager.default
let currentDir = fileManager.currentDirectoryPath

let primaryAssetDir = "\(currentDir)/AppShell/Assets.xcassets"
let fallbackAssetDir = "\(currentDir)/AppShell/Resources/Assets.xcassets"

let targetAssetDir: String
if fileManager.fileExists(atPath: primaryAssetDir) {
    targetAssetDir = primaryAssetDir
} else if fileManager.fileExists(atPath: fallbackAssetDir) {
    targetAssetDir = fallbackAssetDir
} else {
    fatalError("Could not locate Assets.xcassets in AppShell or AppShell/Resources")
}

let primaryIconPath = "\(targetAssetDir)/AppIcon.appiconset/AppIcon-1024.png"
let externalIconsDir = "\(currentDir)/../iyou_icons"

print("[generate_alternate_icons] Target Assets catalog: \(targetAssetDir)")
print("[generate_alternate_icons] Primary icon: \(primaryIconPath)")
print("[generate_alternate_icons] External icons candidate dir: \(externalIconsDir)")

func writeContentsJson(to appiconsetDir: String, iconFileName: String) throws {
    let jsonContent = """
    {
      "images": [
        {
          "filename": "\(iconFileName)",
          "idiom": "universal",
          "platform": "ios",
          "size": "1024x1024"
        }
      ],
      "info": {
        "author": "xcode",
        "version": 1
      }
    }
    """
    let contentsPath = "\(appiconsetDir)/Contents.json"
    try jsonContent.write(toFile: contentsPath, atomically: true, encoding: .utf8)
}

func loadCGImage(from path: String) -> CGImage? {
    guard let dataProvider = CGDataProvider(filename: path) else { return nil }
    return CGImage(pngDataProviderSource: dataProvider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}

func saveCGImage(_ image: CGImage, to path: String) -> Bool {
    let url = URL(fileURLWithPath: path) as CFURL
    guard let destination = CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil) else { return false }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination)
}

// Fallback tint generator if external master icons are missing
func generateTintedIcon(base: CGImage, r: CGFloat, g: CGFloat, b: CGFloat) -> CGImage? {
    let width = base.width
    let height = base.height
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else { return nil }
    
    let rect = CGRect(x: 0, y: 0, width: width, height: height)
    context.draw(base, in: rect)
    
    // Tint highlights
    context.setBlendMode(.color)
    context.setFillColor(red: r, green: g, blue: b, alpha: 0.85)
    context.fill(rect)
    
    return context.makeImage()
}

for variant in variants {
    let iconsetName = "AppIcon-\(variant.name).appiconset"
    let iconFileName = "AppIcon-\(variant.name)-1024.png"
    let iconsetDir = "\(targetAssetDir)/\(iconsetName)"
    let targetIconPath = "\(iconsetDir)/\(iconFileName)"
    
    try? fileManager.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)
    
    let externalPath = "\(externalIconsDir)/\(variant.sourceFileName)"
    if fileManager.fileExists(atPath: externalPath) {
        print("[generate_alternate_icons] Using master icon for \(variant.name) from \(externalPath)")
        if let image = loadCGImage(from: externalPath) {
            _ = saveCGImage(image, to: targetIconPath)
        } else {
            try? fileManager.removeItem(atPath: targetIconPath)
            try? fileManager.copyItem(atPath: externalPath, toPath: targetIconPath)
        }
    } else {
        print("[generate_alternate_icons] Tinting base icon for \(variant.name)")
        guard let base = loadCGImage(from: primaryIconPath),
              let tinted = generateTintedIcon(base: base, r: variant.r, g: variant.g, b: variant.b) else {
            fatalError("Failed to generate tinted icon for \(variant.name)")
        }
        _ = saveCGImage(tinted, to: targetIconPath)
    }
    
    try writeContentsJson(to: iconsetDir, iconFileName: iconFileName)
    print("[generate_alternate_icons] Generated \(iconsetName)")
}

print("[generate_alternate_icons] All 5 alternate app icons generated successfully.")
