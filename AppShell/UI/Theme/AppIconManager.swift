import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
import iyou_enclave_core

/// Manages dynamic iOS alternate home screen app icons matched to the user's selected EnclaveAccentColor.
@MainActor
public final class AppIconManager {
    public static let shared = AppIconManager()
    
    private init() {}
    
    /// Resolves the alternate icon name for a given accent color.
    public func iconName(for accent: EnclaveAccentColor) -> String? {
        accent.alternateIconName
    }
    
    /// Updates the application's alternate icon to match the accent color if synchronization is enabled.
    public func updateAppIcon(for accent: EnclaveAccentColor, syncEnabled: Bool) {
        guard syncEnabled else { return }
        
        #if canImport(UIKit) && !os(watchOS) && !os(macOS)
        guard UIApplication.shared.supportsAlternateIcons else { return }
        
        let targetIcon = iconName(for: accent)
        let currentIcon = UIApplication.shared.alternateIconName
        
        if currentIcon != targetIcon {
            UIApplication.shared.setAlternateIconName(targetIcon) { error in
                if let error {
                    print("[iyou] Failed to set alternate app icon to '\(targetIcon ?? "primary")': \(error.localizedDescription)")
                }
            }
        }
        #endif
    }
}
