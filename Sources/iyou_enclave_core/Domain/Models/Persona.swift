import Foundation

/// Project Zero (`iyou_zero`) persona model.
///
/// Hierarchy:
/// - Level 0 (Index 0 — Root Anchor): Air-gapped master anchor. Never used for routine challenge signing.
/// - Level 1 (Index 1 — Public Persona): Default active signer for `iyouauth://sign` OOB challenges, `iyou_poly`, and `iyou_name`.
/// - Level 2+ (Index 2..N — Contextual Personas): Derived pseudonymous personas for `iyou_wun`, `iyou_chat`, etc.
public struct Persona: Identifiable, Sendable, Equatable, Codable, Hashable {
    public var id: String { didKey }
    public let level: Int
    public let index: UInt32
    public let didKey: String
    public let label: String
    
    public var isRootAnchor: Bool {
        level == 0 || index == 0
    }
    
    public var isPublicPersona: Bool {
        level == 1 && index == 1
    }
    
    public init(level: Int, index: UInt32, didKey: String, label: String) {
        self.level = level
        self.index = index
        self.didKey = didKey
        self.label = label
    }
}
