import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
import iyou_enclave_core

/// Canonical design tokens and paired adaptive palette for iyou pocket enclave.
public enum EcosystemTheme {
    #if canImport(UIKit)
    public static var background: Color { canvasBackground }
    
    public static var canvasBackground: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .light ?
                UIColor(red: 248/255, green: 250/255, blue: 252/255, alpha: 1) : // #F8FAFC
                UIColor(red: 11/255, green: 15/255, blue: 25/255, alpha: 1)      // #0B0F19
        })
    }
    
    public static var cardBackground: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .light ?
                UIColor(red: 255/255, green: 255/255, blue: 255/255, alpha: 1) : // #FFFFFF
                UIColor(red: 17/255, green: 24/255, blue: 39/255, alpha: 1)      // #111827
        })
    }
    
    public static var cardBorder: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .light ?
                UIColor(red: 203/255, green: 213/255, blue: 225/255, alpha: 1) : // #CBD5E1
                UIColor(red: 51/255, green: 65/255, blue: 85/255, alpha: 1)      // #334155
        })
    }
    
    public static var textPrimary: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .light ?
                UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 1) : // #0F172A
                UIColor(red: 248/255, green: 250/255, blue: 252/255, alpha: 1) // #F8FAFC
        })
    }
    
    public static var textSecondary: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .light ?
                UIColor(red: 71/255, green: 85/255, blue: 105/255, alpha: 1) : // #475569
                UIColor(red: 203/255, green: 213/255, blue: 225/255, alpha: 1) // #CBD5E1
        })
    }
    
    public static var subtleWell: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .light ?
                UIColor(red: 241/255, green: 245/255, blue: 249/255, alpha: 1) : // #F1F5F9
                UIColor(red: 30/255, green: 41/255, blue: 59/255, alpha: 1)      // #1E293B
        })
    }
    #else
    public static let background = canvasBackground
    public static let canvasBackground = Color(red: 11/255, green: 15/255, blue: 25/255)
    public static let cardBackground = Color(red: 17/255, green: 24/255, blue: 39/255)
    public static let cardBorder = Color(red: 51/255, green: 65/255, blue: 85/255)
    public static let textPrimary = Color(red: 248/255, green: 250/255, blue: 252/255)
    public static let textSecondary = Color(red: 203/255, green: 213/255, blue: 225/255)
    public static let subtleWell = Color(red: 30/255, green: 41/255, blue: 59/255)
    #endif
    
    public static let textMuted = Color(red: 100/255, green: 116/255, blue: 139/255)
    
    public static let slate100 = Color(red: 241/255, green: 245/255, blue: 249/255)
    public static let slate200 = Color(red: 226/255, green: 232/255, blue: 240/255)
    public static let slate300 = Color(red: 203/255, green: 213/255, blue: 225/255)
    public static let slate700 = Color(red: 51/255, green: 65/255, blue: 85/255)
    public static let slate900 = Color(red: 15/255, green: 23/255, blue: 42/255)
    
    public static let enclaveAccentBlue = Color(red: 59/255, green: 130/255, blue: 246/255)
    public static let enclaveAccentViolet = Color(red: 124/255, green: 58/255, blue: 237/255) // #7C3AED
    public static let enclaveIndigo = Color(red: 79/255, green: 70/255, blue: 229/255)        // #4F46E5
    public static let enclaveEmerald = Color(red: 5/255, green: 150/255, blue: 105/255)       // #059669
    public static let enclaveTeal = Color(red: 13/255, green: 148/255, blue: 136/255)         // #0D9488
    public static let enclaveAmber = Color(red: 217/255, green: 119/255, blue: 6/255)         // #D97706
    public static let enclaveRose = Color(red: 225/255, green: 29/255, blue: 72/255)          // #E11D48
    
    // Explicit Theme Resolvers
    public static func canvasBackground(for mode: EnclaveThemeMode) -> Color {
        switch mode {
        case .obsidianDark:
            return Color(red: 11/255, green: 15/255, blue: 25/255) // #0B0F19
        case .auditorDaylight:
            return Color(red: 248/255, green: 250/255, blue: 252/255) // #F8FAFC
        }
    }
    
    public static func cardBackground(for mode: EnclaveThemeMode, hasWallpaper: Bool = false) -> Color {
        switch mode {
        case .obsidianDark:
            let base = Color(red: 17/255, green: 24/255, blue: 39/255) // #111827
            return hasWallpaper ? base.opacity(0.75) : base
        case .auditorDaylight:
            let base = Color(red: 255/255, green: 255/255, blue: 255/255) // #FFFFFF
            return hasWallpaper ? base.opacity(0.85) : base
        }
    }
    
    public static func subtleWell(for mode: EnclaveThemeMode) -> Color {
        switch mode {
        case .obsidianDark:
            return Color(red: 30/255, green: 41/255, blue: 59/255) // #1E293B
        case .auditorDaylight:
            return Color(red: 241/255, green: 245/255, blue: 249/255) // #F1F5F9
        }
    }
    
    public static func cardBorder(for mode: EnclaveThemeMode) -> Color {
        switch mode {
        case .obsidianDark:
            return Color(red: 51/255, green: 65/255, blue: 85/255) // #334155
        case .auditorDaylight:
            return Color(red: 203/255, green: 213/255, blue: 225/255) // #CBD5E1
        }
    }
    
    public static func textPrimary(for mode: EnclaveThemeMode) -> Color {
        switch mode {
        case .obsidianDark:
            return Color(red: 248/255, green: 250/255, blue: 252/255) // #F8FAFC
        case .auditorDaylight:
            return Color(red: 15/255, green: 23/255, blue: 42/255) // #0F172A
        }
    }
    
    public static func textSecondary(for mode: EnclaveThemeMode) -> Color {
        switch mode {
        case .obsidianDark:
            return Color(red: 203/255, green: 213/255, blue: 225/255) // #CBD5E1
        case .auditorDaylight:
            return Color(red: 71/255, green: 85/255, blue: 105/255) // #475569
        }
    }
    
    /// High-contrast paired tokens for the top-right Settings gear pill.
    /// Dark: #F8FAFC icon / #1E293B surface / #334155 border.
    /// Light: #0F172A icon / #FFFFFF surface / #CBD5E1 border (never washes out over a light canvas).
    public static func settingsGearIcon(for mode: EnclaveThemeMode) -> Color {
        switch mode {
        case .obsidianDark:
            return Color(red: 248/255, green: 250/255, blue: 252/255) // #F8FAFC
        case .auditorDaylight:
            return Color(red: 15/255, green: 23/255, blue: 42/255)    // #0F172A
        }
    }
    
    public static func settingsGearSurface(for mode: EnclaveThemeMode) -> Color {
        switch mode {
        case .obsidianDark:
            return Color(red: 30/255, green: 41/255, blue: 59/255)    // #1E293B
        case .auditorDaylight:
            return Color(red: 255/255, green: 255/255, blue: 255/255) // #FFFFFF
        }
    }
    
    public static func settingsGearBorder(for mode: EnclaveThemeMode) -> Color {
        switch mode {
        case .obsidianDark:
            return Color(red: 51/255, green: 65/255, blue: 85/255)    // #334155
        case .auditorDaylight:
            return Color(red: 203/255, green: 213/255, blue: 225/255) // #CBD5E1
        }
    }
    
    public static func accent(for accent: EnclaveAccentColor) -> Color {
        let rgb = accent.rgb
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

/// Reusable sovereign canvas background with optional frosted wallpaper and adaptive contrast scrim.
public struct EnclaveCanvasBackground: View {
    public let themeMode: EnclaveThemeMode
    public let wallpaperURL: URL?
    
    public init(themeMode: EnclaveThemeMode = .obsidianDark, wallpaperURL: URL? = nil) {
        self.themeMode = themeMode
        self.wallpaperURL = wallpaperURL
    }
    
    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                // Base theme canvas
                EcosystemTheme.canvasBackground(for: themeMode)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                
                // Frosted wallpaper if set
                if let wallpaperURL, let image = loadUIImage(from: wallpaperURL) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                    
                    // Adaptive contrast scrim:
                    // #0B0F19 @ 0.68 opacity in Obsidian Dark; #F8FAFC @ 0.74 opacity in Auditor Daylight
                    scrimColor
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private var scrimColor: Color {
        switch themeMode {
        case .obsidianDark:
            return Color(red: 11/255, green: 15/255, blue: 25/255).opacity(0.68)
        case .auditorDaylight:
            return Color(red: 248/255, green: 250/255, blue: 252/255).opacity(0.74)
        }
    }
    
    private func loadUIImage(from url: URL) -> UIImage? {
        #if canImport(UIKit)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
        #else
        return nil
        #endif
    }
}

public struct EnclaveCanvasBackgroundModifier: ViewModifier {
    public let themeMode: EnclaveThemeMode
    public let wallpaperURL: URL?
    
    public func body(content: Content) -> some View {
        ZStack {
            EnclaveCanvasBackground(themeMode: themeMode, wallpaperURL: wallpaperURL)
            content
        }
    }
}

public extension View {
    func enclaveCanvasBackground(themeMode: EnclaveThemeMode, wallpaperURL: URL? = nil) -> some View {
        modifier(EnclaveCanvasBackgroundModifier(themeMode: themeMode, wallpaperURL: wallpaperURL))
    }
}

public struct EnclaveCardModifier: ViewModifier {
    public let themeMode: EnclaveThemeMode
    public let hasWallpaper: Bool
    public let cornerRadius: CGFloat
    
    public func body(content: Content) -> some View {
        content
            .background {
                if hasWallpaper {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius)
                                .fill(EcosystemTheme.cardBackground(for: themeMode, hasWallpaper: true))
                        )
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(EcosystemTheme.cardBackground(for: themeMode, hasWallpaper: false))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(EcosystemTheme.cardBorder(for: themeMode), lineWidth: 1)
            )
    }
}

public extension View {
    func enclaveCardStyle(themeMode: EnclaveThemeMode, hasWallpaper: Bool = false, cornerRadius: CGFloat = 14) -> some View {
        modifier(EnclaveCardModifier(themeMode: themeMode, hasWallpaper: hasWallpaper, cornerRadius: cornerRadius))
    }
}
