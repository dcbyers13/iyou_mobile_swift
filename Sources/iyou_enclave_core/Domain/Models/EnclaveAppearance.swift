import Foundation

/// Appearance theme mode for iyou pocket enclave.
public enum EnclaveThemeMode: String, Codable, Sendable, CaseIterable, Equatable {
    case obsidianDark = "obsidian_dark"
    case auditorDaylight = "auditor_daylight"
    
    public var displayName: String {
        switch self {
        case .obsidianDark:
            return "Obsidian Dark"
        case .auditorDaylight:
            return "Auditor Daylight"
        }
    }
}

/// Ecosystem signature accent colors.
public enum EnclaveAccentColor: String, Codable, Sendable, CaseIterable, Equatable {
    case violet = "violet"       // #7C3AED (Default)
    case indigo = "indigo"       // #4F46E5
    case emerald = "emerald"     // #059669
    case teal = "teal"           // #0D9488
    case amber = "amber"         // #D97706
    case rose = "rose"           // #E11D48
    
    public var displayName: String {
        switch self {
        case .violet: return "Violet"
        case .indigo: return "Indigo"
        case .emerald: return "Emerald"
        case .teal: return "Teal"
        case .amber: return "Amber"
        case .rose: return "Rose"
        }
    }
    
    public var hex: String {
        switch self {
        case .violet: return "#7C3AED"
        case .indigo: return "#4F46E5"
        case .emerald: return "#059669"
        case .teal: return "#0D9488"
        case .amber: return "#D97706"
        case .rose: return "#E11D48"
        }
    }
    
    public var rgb: (r: Double, g: Double, b: Double) {
        switch self {
        case .violet: return (124/255.0, 58/255.0, 237/255.0)
        case .indigo: return (79/255.0, 70/255.0, 229/255.0)
        case .emerald: return (5/255.0, 150/255.0, 105/255.0)
        case .teal: return (13/255.0, 148/255.0, 136/255.0)
        case .amber: return (217/255.0, 119/255.0, 6/255.0)
        case .rose: return (225/255.0, 29/255.0, 72/255.0)
        }
    }
    
    public var alternateIconName: String? {
        switch self {
        case .violet: return "AppIcon-Violet"
        case .indigo: return "AppIcon-Indigo"
        case .emerald: return "AppIcon-Emerald"
        case .teal: return "AppIcon-Teal"
        case .amber: return "AppIcon-Amber"
        case .rose: return "AppIcon-Rose"
        }
    }
}
